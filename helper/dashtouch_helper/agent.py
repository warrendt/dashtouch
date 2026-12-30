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
import time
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


@dataclass(frozen=True)
class Job:
    runtime: str
    identity: tuple[str, ...] = ()


def _job(output: str, target: str) -> Job:
    """Only the named job's top-level state counts, not nested services."""
    lines = output.strip().splitlines()
    if not lines or lines[0].strip() != target + ' = {':
        return Job('unknown')
    depth = 1
    states = []
    fields = {}
    argv = []
    in_argv = False
    ambiguous = False
    for line in lines[1:]:
        if depth == 0:
            return Job('unknown')
        line = line.strip()
        if depth == 1:
            key, sep, value = line.partition(' = ')
            in_argv = line == 'arguments = {'
            if sep and key in ('path', 'program', 'working directory', 'arguments'):
                if key in fields:
                    ambiguous = True
                fields[key] = value
        elif in_argv and depth == 2 and line != '}':
            argv.append(line)
        if line.endswith('{'):
            depth += 1
        elif line == '}':
            depth -= 1
        elif depth == 1 and (match := re.fullmatch(r'state\s*=\s*(.+)', line)):
            states.append(match[1])
    if depth or len(states) != 1:
        return Job('unknown')
    identity = () if ambiguous else (fields.get('path', ''), fields.get('program', ''),
                                     fields.get('working directory', ''), *argv)
    if states[0] == 'running':
        return Job('running', identity)
    if states[0] in {'waiting', 'not running', 'exited', 'spawn scheduled', 'waiting for run'}:
        return Job('loaded', identity)
    return Job('unknown')


@dataclass(frozen=True)
class Inspection:
    runtime: str
    plist: FileState | None
    retained: FileState | None
    port: str | None
    safe: bool = True
    owner: str = 'none'
    identity: tuple[str, ...] = ()

    def public(self) -> dict:
        return {**({'owner': self.owner} if layout.frozen() else {}),
                "runtime": self.runtime,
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

    def _runtime(self) -> Job:
        try:
            result = self._call("print", self.target)
            # A lookup failure by itself is never permission to remove a file.
            label = self.target.rsplit('/', 1)[1]
            if result.returncode == 113 and f'Could not find service "{label}"' in result.stderr:
                return Job('unloaded')
            if result.returncode == 0:
                return _job(result.stdout, self.target)
        except (OSError, ValueError, subprocess.SubprocessError):
            pass
        return Job('unknown')

    def _definition(self, data: bytes, job: Job) -> tuple[str, str | None]:
        doc = plistlib.loads(data)
        if not isinstance(doc, dict) or not isinstance(doc.get('EnvironmentVariables'), dict):
            raise AgentError("Not a managed job.")
        port = _port(doc['EnvironmentVariables'].get(self.port_key))
        expected = plistlib.loads(self.render(port))
        # The venv may expose python, python3 and python3.x aliases.
        argv = doc.get('ProgramArguments')
        owner = 'bundled' if layout.frozen() else 'checkout'
        if layout.frozen() and argv != expected['ProgramArguments']:
            # Compare lexical paths only. Never resolve or open the checkout interpreter.
            root = doc.get('WorkingDirectory')
            if (not isinstance(root, str) or not root.isprintable() or not root.startswith('/')
                    or root.startswith('//') or '..' in Path(root).parts or str(Path(root)) != root
                    or not isinstance(argv, list) or not argv or not isinstance(argv[0], str)):
                raise AgentError('Not a managed checkout.')
            name = Path(argv[0]).name
            if not re.fullmatch(r'python(?:3(?:\.[0-9]+)?)?', name):
                raise AgentError('Not a managed checkout.')
            expected['WorkingDirectory'] = root
            expected['ProgramArguments'] = [str(Path(root) / '.venv/bin' / name), '-m', 'dashtouch_helper.daemon']
            owner = 'checkout'
        if not layout.frozen() and isinstance(argv, list) and argv and isinstance(argv[0], str):
            python = Path(argv[0])
            executable = Path(expected['ProgramArguments'][0])
            if python.parent == executable.parent and re.fullmatch(r'python(?:3(?:\.\d+)?)?', python.name):
                expected['ProgramArguments'][0] = argv[0]
        if doc != expected or doc.get('RunAtLoad') is not True or doc.get('KeepAlive') is not True:
            raise AgentError("Not a managed job.")
        if layout.frozen() and job.runtime in ('running', 'loaded'):
            if job.identity != (str(self.plist), argv[0], doc['WorkingDirectory'], *argv):
                raise AgentError('Loaded job does not match the login file.')
        return owner, port

    def inspect(self) -> Inspection:
        job = self._runtime()
        runtime = job.runtime
        plist = retained = None
        try:
            plist = _read(self.plist)
            if layout.frozen() and not plist and runtime != 'unloaded':
                raise AgentError("Can't verify ownership without a login file.")
            retained = _read(self.retained)
            if retained and self.retained.lstat().st_mode & 0o077:
                raise AgentError("Unsafe retained pin permissions.")
            saved = _port(retained.data.decode()) if retained else None
            owner, port = self._definition(plist.data, job) if plist else ('none', saved)
            return Inspection(runtime, plist, retained, port, True, owner, job.identity)
        except (AgentError, OSError, ValueError, TypeError, RecursionError, plistlib.InvalidFileException, ExpatError):
            return Inspection(runtime, plist, retained, None, False, 'foreign', job.identity)

    def _unload(self, before: Inspection) -> None:
        if before.runtime != 'unloaded':
            result = self._call('bootout', self.target)
            # bootout may return while the process is still terminating. Only
            # an explicit missing-service response permits removing the file.
            if result.returncode == 0:
                deadline = time.monotonic() + 4
                while True:
                    job = self._runtime()
                    if job.runtime == 'unloaded':
                        return
                    if (time.monotonic() >= deadline or
                            (job.identity and before.identity and job.identity != before.identity)):
                        break
                    time.sleep(0.1)
            raise AgentError("Couldn't verify helper unload. The login file was kept.")

    def _remove(self, before: Inspection) -> Inspection:
        self._unload(before)
        if before.plist:
            if _read(self.plist) != before.plist:
                raise AgentError('The login file changed. It was not removed.')
            pin = before.port
            _publish(self.retained, before.retained, pin.encode() if pin else None)
            _publish(self.plist, before.plist, None)
        after = self.inspect()
        if not after.safe or after.plist or after.port != before.port or after.runtime != 'unloaded':
            raise AgentError('Startup only partially changed. Check status again.')
        return after

    def change(self, enable: bool, expected: str | None, port: str | None = None,
               *, switch: bool = False) -> None:
        # Serialise callers from this installation without creating a lockfile.
        with open(layout.executable() if layout.frozen() else __file__, 'rb') as lock:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
            before = self.inspect()
            if switch:
                if (not layout.frozen() or not enable or port is not None or not expected
                        or before.owner != 'checkout'):
                    raise AgentError('Only a reviewed checkout can be switched.')
            elif layout.frozen() and before.owner == 'checkout':
                raise AgentError('Use the confirmed switch for a checkout helper.')
            if not before.safe or before.runtime == 'unknown':
                raise AgentError("Can't verify the job or its configuration. No change made.")
            if expected is not None and expected != before.public()['revision']:
                raise AgentError("Startup settings changed. Check status again.")
            if not enable:
                self._remove(before)
                return
            pin = _port(port) if port is not None else before.port
            data = self.render(pin)
            owner = 'bundled' if layout.frozen() else 'checkout'
            if self._definition(data, Job('unloaded')) != (owner, pin):
                raise AgentError('Could not preserve the serial port pin.')
            if switch:
                if self.inspect() != before:
                    raise AgentError('Startup settings changed. Check status again.')
                before = self._remove(before)
            self.logs.mkdir(parents=True, exist_ok=True)
            _publish(self.plist, before.plist, data)
            self._unload(before)
            if switch and (self._runtime().runtime != 'unloaded' or _read(self.retained) != before.retained):
                raise AgentError('Startup settings changed before startup.')
            current = _read(self.plist)
            if not current or current.data != data:
                raise AgentError('The login file changed before startup.')
            result = self._call('bootstrap', self.domain, str(self.plist))
            if result.returncode != 0:
                raise AgentError("The login file was saved, but the helper didn't start.")
            # Never repeat a mutation. launchd can briefly report absent or
            # starting before publishing the running process and its arguments.
            deadline = time.monotonic() + 5
            while True:
                after = self.inspect()
                if (not after.safe or after.plist != current or after.owner != owner or after.port != pin
                        or (switch and after.retained != before.retained)):
                    break
                if after.runtime == 'running':
                    return
                if time.monotonic() >= deadline:
                    break
                time.sleep(0.1)
            raise AgentError('Startup only partially changed. Check status again.')
