"""Inspection and guarded changes for the current user's helper job."""
from __future__ import annotations

from dataclasses import dataclass
import fcntl
import hashlib
import os
from pathlib import Path
import plistlib
import re
import stat
import subprocess
import tempfile
from xml.parsers.expat import ExpatError

from . import runtime as layout


class AgentError(Exception):
    """Fixed user-facing messages, never raw command output."""


@dataclass(frozen=True)
class FileState:
    identity: tuple[int, int, int]
    data: bytes


def _safe_directory(directory: Path) -> None:
    for parent in (directory, directory.parent):
        try:
            info = parent.lstat()
        except FileNotFoundError:
            continue
        if not stat.S_ISDIR(info.st_mode) or info.st_uid != os.geteuid() or info.st_mode & 0o022:
            raise AgentError("Unsafe configuration directory.")


def _read(path: Path) -> FileState | None:
    _safe_directory(path.parent)
    try:
        info = path.lstat()
    except FileNotFoundError:
        return None
    if (not stat.S_ISREG(info.st_mode) or info.st_nlink != 1 or info.st_uid != os.geteuid()
            or info.st_mode & 0o022 or not info.st_mode & 0o400 or info.st_size > 65536):
        raise AgentError("Unsafe configuration file.")
    with os.fdopen(os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK), 'rb') as stream:
        data = stream.read(65537)
        opened = os.fstat(stream.fileno())
        if (not os.path.samestat(info, opened) or len(data) != info.st_size
                or opened.st_ctime_ns != info.st_ctime_ns):
            raise AgentError("Configuration changed. Check status again.")
    return FileState((info.st_dev, info.st_ino, info.st_ctime_ns), data)


def _publish(path: Path, original: FileState | None, data: bytes | None) -> None:
    if data is None:
        if original is not None:
            if _read(path) != original:
                raise AgentError("Configuration changed. Nothing was removed.")
            path.unlink()
        return
    _safe_directory(path.parent)
    path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    _safe_directory(path.parent)
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as stream:
        temp = Path(stream.name)
        try:
            stream.write(data)
            stream.flush()
            os.fsync(stream.fileno())
            if _read(path) != original:
                raise AgentError("Configuration changed. Check status again.")
            if original is None:
                os.link(temp, path)  # never overwrite a competing creator
            else:
                os.replace(temp, path)
        finally:
            temp.unlink(missing_ok=True)


def _port(value: object) -> str | None:
    if value is None:
        return None
    if not isinstance(value, str) or not value or not value.isprintable() or value != value.strip():
        raise AgentError("Invalid serial port pin.")
    return value


def _state(output: str, target: str) -> str:
    """Only the named job's top-level state counts, not nested services."""
    lines = output.strip().splitlines()
    if not lines or lines[0].strip() != target + ' = {':
        return 'unknown'
    depth = 1
    states = []
    for line in lines[1:]:
        line = line.strip()
        if line.endswith('{'):
            depth += 1
        elif line == '}':
            depth -= 1
        elif depth == 1 and (match := re.fullmatch(r'state\s*=\s*(.+)', line)):
            states.append(match[1])
    if depth or len(states) != 1:
        return 'unknown'
    if states[0] == 'running':
        return 'running'
    if states[0] in {'waiting', 'not running', 'exited', 'spawn scheduled', 'waiting for run'}:
        return 'loaded'
    return 'unknown'


@dataclass(frozen=True)
class Inspection:
    runtime: str
    plist: FileState | None
    retained: FileState | None
    port: str | None
    safe: bool = True

    def public(self) -> dict:
        return {"runtime": self.runtime,
                "next_login": ("on" if self.plist else "off") if self.safe else "unknown",
                "pinned": self.port is not None,
                "revision": hashlib.sha256(repr(self).encode()).hexdigest()}


class Agent:
    def __init__(self, plist: Path, logs: Path, domain: str, service: str, port_key: str, render, runner):
        self.plist = plist
        self.logs = logs
        self.retained = Path.home() / '.dashtouch' / 'agent-port'
        self.domain = domain
        self.target = f"{domain}/{service}"
        self.port_key = port_key
        self.render = render
        self.runner = runner

    def _call(self, action: str, *args: str):
        return self.runner(["/bin/launchctl", action, *args], check=False,
                           capture_output=True, text=True, timeout=4)

    def _runtime(self) -> str:
        try:
            result = self._call("print", self.target)
            # A lookup failure by itself is never permission to remove a file.
            label = self.target.rsplit('/', 1)[1]
            if result.returncode == 113 and f'Could not find service "{label}"' in result.stderr:
                return "unloaded"
            if result.returncode == 0:
                return _state(result.stdout, self.target)
        except (OSError, ValueError, subprocess.SubprocessError):
            pass
        return "unknown"

    def _managed_pin(self, data: bytes) -> str | None:
        doc = plistlib.loads(data)
        if not isinstance(doc, dict) or not isinstance(doc.get('EnvironmentVariables'), dict):
            raise AgentError("Not a managed job.")
        port = _port(doc['EnvironmentVariables'].get(self.port_key))
        expected = plistlib.loads(self.render(port))
        # The venv may expose python, python3 and python3.x aliases.
        argv = doc.get('ProgramArguments')
        if not layout.frozen() and isinstance(argv, list) and argv and isinstance(argv[0], str):
            python = Path(argv[0])
            executable = Path(expected['ProgramArguments'][0])
            if python.parent == executable.parent and re.fullmatch(r'python(?:3(?:\.\d+)?)?', python.name):
                expected['ProgramArguments'][0] = argv[0]
        if doc != expected or doc.get('RunAtLoad') is not True or doc.get('KeepAlive') is not True:
            raise AgentError("Not a managed job.")
        return port

    def inspect(self) -> Inspection:
        runtime = self._runtime()
        try:
            plist = _read(self.plist)
            if layout.frozen() and not plist and runtime != 'unloaded':
                raise AgentError("Can't verify ownership without a login file.")
            retained = _read(self.retained)
            if retained and self.retained.lstat().st_mode & 0o077:
                raise AgentError("Unsafe retained pin permissions.")
            saved = _port(retained.data.decode()) if retained else None
            port = self._managed_pin(plist.data) if plist else saved
            return Inspection(runtime, plist, retained, port)
        except (AgentError, OSError, ValueError, TypeError, plistlib.InvalidFileException, ExpatError):
            return Inspection(runtime, None, None, None, safe=False)

    def change(self, enable: bool, expected: str | None, port: str | None = None) -> None:
        # Serialise callers from this installation without creating a lockfile.
        with open(layout.executable() if layout.frozen() else __file__, 'rb') as lock:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
            before = self.inspect()
            if not before.safe or before.runtime == 'unknown':
                raise AgentError("Can't verify the job or its configuration. No change made.")
            if expected is not None and expected != before.public()['revision']:
                raise AgentError("Startup settings changed. Check status again.")
            pin = _port(port) if port is not None else before.port
            if enable:
                data = self.render(pin)
                if self._managed_pin(data) != pin:
                    raise AgentError("Could not preserve the serial port pin.")
                self.logs.mkdir(parents=True, exist_ok=True)
                _publish(self.plist, before.plist, data)
            if before.runtime != 'unloaded':
                result = self._call('bootout', self.target)
                if result.returncode != 0 or self._runtime() != 'unloaded':
                    raise AgentError("Couldn't verify helper unload. The login file was kept.")
            if enable:
                current = _read(self.plist)
                if not current or current.data != data:
                    raise AgentError("The login file changed before startup.")
                result = self._call('bootstrap', self.domain, str(self.plist))
                if result.returncode != 0:
                    raise AgentError("The login file was saved, but the helper didn't start.")
            elif before.plist:
                if _read(self.plist) != before.plist:
                    raise AgentError("The login file changed. It was not removed.")
                _publish(self.retained, before.retained, pin.encode() if pin else None)
                _publish(self.plist, before.plist, None)
            after = self.inspect()
            if (not after.safe or bool(after.plist) != enable or after.port != pin or
                    after.runtime != ('running' if enable else 'unloaded')):
                raise AgentError("Startup only partially changed. Check status again.")
