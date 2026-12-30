"""Login-agent contract: only temporary files and an in-memory service."""

import argparse
import fcntl
import json
import os
from pathlib import Path
import plistlib
import re
import subprocess
import sys

import pytest

from dashtouch_helper import cli


LABEL = 'com.dashtouch.helper'
DOMAIN = f'gui/{os.getuid()}'
TARGET = f'{DOMAIN}/{LABEL}'
PORT = '/dev/cu.fixture&A<B'
KEY = 'DASHTOUCH_SERIAL_PORT'


class Service:
    def __init__(self, state='absent'):
        self.state = state
        self.calls = []
        self.after_bootout = 'absent'
        self.after_bootstrap = 'running'
        self.failure = None
        self.on_bootout = None
        self.body = None
        self.target = TARGET

    def run(self, cmd, **kw):
        binary, verb, *args = map(str, cmd)
        assert Path(binary).name == 'launchctl' and binary == '/bin/launchctl'
        assert verb in ('print', 'bootout', 'bootstrap')
        assert args == ([DOMAIN, str(cli.PLIST_PATH)] if verb == 'bootstrap' else [TARGET])
        assert kw.get('text') and 0 < kw['timeout'] < float('inf')
        assert kw.get('capture_output') or kw.get('stderr') == subprocess.PIPE
        self.calls.append(verb)
        if verb == self.failure or (verb == 'print' and self.state == 'denied'):
            return subprocess.CompletedProcess(cmd, 1, '', 'Permission denied')
        if verb == 'bootout':
            if self.on_bootout:
                self.on_bootout()
            self.state = self.after_bootout
        elif verb == 'bootstrap':
            assert self.state == 'absent' and cli.PLIST_PATH.is_file()
            self.state = self.after_bootstrap
        elif self.state == 'timeout':
            raise subprocess.TimeoutExpired(cmd, kw['timeout'])
        elif self.state == 'absent':
            return subprocess.CompletedProcess(cmd, 113, '',
                f'Could not find service "{LABEL}" in domain for user gui: {os.getuid()}')
        else:
            body = self.body if self.body is not None else f'\tstate = {self.state}'
            if self.body is None and cli.runtime.frozen() and cli.PLIST_PATH.is_file():
                body += identity()
            return subprocess.CompletedProcess(cmd, 0, f'{self.target} = {{\n{body}\n}}\n', '')
        return subprocess.CompletedProcess(cmd, 0, '', '')


@pytest.fixture
def service(tmp_path, monkeypatch):
    # Advance only the agent's launchd observation clock, never the test runner.
    from types import SimpleNamespace
    ticks = iter(range(1000))
    monkeypatch.setattr(cli.agent, 'time', SimpleNamespace(monotonic=lambda: next(ticks) / 5,
                                                         sleep=lambda _: None))
    monkeypatch.setenv('HOME', str(tmp_path))
    monkeypatch.delenv(KEY, raising=False)
    library = tmp_path / 'Library'
    monkeypatch.setattr(cli, 'PLIST_PATH', library / 'LaunchAgents' / f'{LABEL}.plist')
    monkeypatch.setattr(cli, 'LOG_DIR', library / 'Logs' / 'dashtouch')
    monkeypatch.setattr(cli, 'REPO', tmp_path / 'checkout')
    cli.REPO.mkdir()
    fake = Service()
    monkeypatch.setattr(cli.subprocess, 'run', fake.run)
    return fake


def managed(port=PORT):
    path = cli.PLIST_PATH
    path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    path.write_text(cli.render_plist(sys.executable, str(cli.REPO), port))
    path.chmod(0o600)
    return path


def status(capsys):
    capsys.readouterr()
    assert cli.cmd_agent_status(argparse.Namespace()) == 0
    return decode(capsys)


def decode(capsys):
    captured = capsys.readouterr()
    assert not captured.err
    data = json.loads(captured.out)
    fields = {'runtime', 'next_login', 'pinned', 'revision'}
    if cli.runtime.frozen():
        fields.add('owner')
    assert set(data) == fields
    assert type(data['pinned']) is bool
    assert re.fullmatch('[a-f0-9]{64}', data['revision'])
    return data


def snapshot(root):
    return {p: (p.lstat().st_ino, p.lstat().st_mtime_ns, p.lstat().st_mode)
            for p in [root, *root.rglob('*')]}


def test_status_cli_ignores_nested_running_and_writes_nothing(service, tmp_path, monkeypatch, capsys):
    service.state = 'waiting'
    service.body = '\tother = {\n\t\tstate = running\n\t}\n\tstate = waiting'
    monkeypatch.setattr(sys, 'argv', ['dashtouch', 'agent-status'])
    before = snapshot(tmp_path)
    with pytest.raises(SystemExit) as result:
        cli.main()
    assert result.value.code == 0
    report = decode(capsys)
    assert (report['runtime'], report['next_login'], report['pinned']) == ('loaded', 'off', False)
    assert set(service.calls) == {'print'}
    assert snapshot(tmp_path) == before


@pytest.mark.parametrize('state,expected', [
    ('running', 'running'), ('waiting', 'loaded'), ('not running', 'loaded'),
    ('absent', 'unloaded'), ('timeout', 'unknown'), ('denied', 'unknown'), ('unclear', 'unknown'),
])
def test_status_independent_of_valid_plist(service, tmp_path, capsys, state, expected):
    managed()
    service.state = state
    before = snapshot(tmp_path)
    report = status(capsys)
    assert (report['runtime'], report['next_login'], report['pinned']) == (expected, 'on', True)
    assert snapshot(tmp_path) == before
    assert set(service.calls) == {'print'}


@pytest.mark.parametrize('target,body', [
    (TARGET, '\tpid = 123'), (TARGET, '\tother = {\n\t\tstate = running\n\t}'),
    (TARGET, '\tstate = running\n\tstate = waiting'), (TARGET + '.other', '\tstate = running'),
])
def test_status_requires_unambiguous_root_state(service, capsys, target, body):
    service.state, service.target, service.body = 'running', target, body
    assert status(capsys)['runtime'] == 'unknown'


def test_status_revision_ignores_pid(service, capsys):
    service.state = 'running'
    service.body = '\tstate = running\n\tpid = 123'
    report = status(capsys)
    assert (report['runtime'], report['next_login']) == ('running', 'off')
    service.body = '\tstate = running\n\tpid = 456'
    assert status(capsys) == report


def test_status_unreadable_plist_preserves_runtime(service, capsys):
    service.state = 'running'
    path = managed()
    path.chmod(0)
    try:
        report = status(capsys)
        assert (report['runtime'], report['next_login']) == ('running', 'unknown')
    finally:
        path.chmod(0o600)


def test_lookup_failure_is_not_absence(service, monkeypatch, capsys):
    path = managed()
    def unverified(cmd, **kwargs):
        assert cmd[1] == 'print'
        return subprocess.CompletedProcess(cmd, 113, '', 'Could not find domain')
    monkeypatch.setattr(cli.subprocess, 'run', unverified)
    assert status(capsys)['runtime'] == 'unknown'
    assert change('uninstall') != 0
    assert path.is_file()


def test_guarded_enable_blocks_if_plist_appears_after_review(service, capsys):
    revision = status(capsys)['revision']
    path = managed()
    before = path.read_bytes()
    assert change('install', revision) != 0
    assert path.read_bytes() == before and set(service.calls) == {'print'}


def change(action, revision=None, port=None):
    args = argparse.Namespace(serial=None, port=port, expect_revision=revision)
    command = cli.cmd_install_agent if action == 'install' else cli.cmd_uninstall_agent
    return command(args)


def retained():
    return Path.home() / '.dashtouch' / 'agent-port'


def configured_port():
    return plistlib.loads(cli.PLIST_PATH.read_bytes())['EnvironmentVariables'].get(KEY)


def identity():
    job = plistlib.loads(cli.PLIST_PATH.read_bytes())
    argv = job['ProgramArguments']
    args = '\n'.join('\t\t' + arg for arg in argv)
    return (f'\n\tpath = {cli.PLIST_PATH}\n\tprogram = {argv[0]}'
            f'\n\targuments = {{\n{args}\n\t}}\n\tworking directory = {job["WorkingDirectory"]}')


@pytest.fixture
def checkout(service, request, monkeypatch):
    python = cli.REPO / '.venv/bin/python3.15'
    python.parent.mkdir(parents=True)
    python.symlink_to('python3')
    monkeypatch.setattr(sys, 'executable', str(python))
    managed()
    service.state = 'running'
    return request.getfixturevalue('bundle')


def test_checkout_status(checkout, service, tmp_path, monkeypatch, capsys):
    before = snapshot(tmp_path)
    monkeypatch.setattr(sys, 'argv', ['dashtouch', 'agent-status'])
    with pytest.raises(SystemExit) as result:
        cli.main()
    assert result.value.code == 0
    report = decode(capsys)
    assert report == dict(owner='checkout', runtime='running', next_login='on',
                          pinned=True, revision=report['revision'])
    assert change('install') != 0 and change('uninstall') != 0
    assert snapshot(tmp_path) == before and set(service.calls) == {'print'}


@pytest.mark.parametrize('field', ['path', 'program', 'arguments', 'working directory'])
def test_loaded_mismatch(checkout, service, capsys, field):
    service.body = '\tstate = running' + identity().replace(field + ' =', 'other =')
    report = status(capsys)
    assert (report['owner'], report['runtime'], report['next_login']) == ('foreign', 'running', 'unknown')


def switch(monkeypatch, *args):
    monkeypatch.setattr(sys, 'argv', ['dashtouch', 'switch-agent', *args])
    with pytest.raises(SystemExit) as result:
        cli.main()
    return result.value.code


@pytest.mark.parametrize('state,pin', [('running', PORT), ('waiting', None), ('absent', PORT)])
def test_switch_once(checkout, service, monkeypatch, capsys, state, pin):
    service.state = state
    if not pin:
        job = plistlib.loads(cli.PLIST_PATH.read_bytes())
        del job['EnvironmentVariables'][KEY]
        cli.PLIST_PATH.write_bytes(plistlib.dumps(job))
    revision = status(capsys)['revision']
    assert switch(monkeypatch, '--expect-revision', revision) == 0
    assert PORT not in capsys.readouterr().out
    report = status(capsys)
    assert (report['owner'], report['runtime'], report['next_login']) == ('bundled', 'running', 'on')
    assert configured_port() == pin and retained().exists() == bool(pin)
    assert plistlib.loads(cli.PLIST_PATH.read_bytes())['ProgramArguments'] == [str(checkout), 'run']
    assert switch(monkeypatch, '--expect-revision', report['revision']) == 1
    assert service.calls.count('bootout') == int(state != 'absent')
    assert service.calls.count('bootstrap') == 1


@pytest.mark.parametrize('args', [[], ['--expect-revision', 'bad'],
                                  ['--expect-revision', 'a'*64, '--port', PORT]])
def test_switch_arguments(checkout, service, monkeypatch, capsys, args):
    assert switch(monkeypatch, *args) == 2
    assert PORT not in capsys.readouterr().err and not service.calls


@pytest.mark.parametrize('failure', ['stale', 'unknown', 'foreign', 'extra', 'unsafe',
                                     'bootout', 'still_loaded', 'replacement', 'bootstrap'])
def test_switch_stops(checkout, service, monkeypatch, capsys, failure):
    path = cli.PLIST_PATH
    revision = status(capsys)['revision']
    if failure == 'stale':
        path.write_bytes(path.read_bytes())
    elif failure == 'unknown':
        service.state = 'denied'
    elif failure == 'foreign':
        service.body = '\tstate = running' + identity().replace('-m', '-c')
    elif failure == 'extra':
        path.write_bytes(plistlib.dumps(dict(plistlib.loads(path.read_bytes()), Other=True)))
    elif failure == 'unsafe':
        path.chmod(0o666)
    elif failure == 'still_loaded':
        service.after_bootout = 'running'
    elif failure == 'replacement':
        service.on_bootout = lambda: managed('/dev/cu.other')
    else:
        service.failure = failure
    if failure != 'stale':
        revision = status(capsys)['revision']
    assert switch(monkeypatch, '--expect-revision', revision) == 1
    assert service.calls.count('bootout') == int(failure in ('bootout', 'still_loaded', 'replacement', 'bootstrap'))
    assert service.calls.count('bootstrap') == int(failure == 'bootstrap')
    assert configured_port() == ('/dev/cu.other' if failure == 'replacement' else PORT)
    assert retained().exists() == (failure == 'bootstrap')


def test_switch_waits_without_rebootstrapping(checkout, service, monkeypatch, capsys):
    revision = status(capsys)['revision']
    service.after_bootstrap = 'waiting'
    def delayed(cmd, **kw):
        result = service.run(cmd, **kw)
        if cmd[1] == 'print' and service.state == 'waiting':
            service.state = 'running'
        return result
    monkeypatch.setattr(cli.subprocess, 'run', delayed)
    assert switch(monkeypatch, '--expect-revision', revision) == 0
    assert service.calls.count('bootstrap') == 1


def test_switch_waits_for_both_launchd_transitions(checkout, service, monkeypatch, capsys):
    revision = status(capsys)['revision']
    transitions = []
    def delayed(cmd, **kw):
        if cmd[1] == 'bootout':
            transitions.extend(['terminating', 'running', 'absent'])
        elif cmd[1] == 'bootstrap':
            transitions.extend(['absent', 'starting', 'waiting', 'running'])
        elif transitions:
            service.state = transitions.pop(0)
        return service.run(cmd, **kw)
    monkeypatch.setattr(cli.subprocess, 'run', delayed)
    assert switch(monkeypatch, '--expect-revision', revision) == 0
    assert not transitions and service.calls.count('bootstrap') == service.calls.count('bootout') == 1
    assert configured_port() == PORT


def test_switch_detects_changed_pin_after_bootstrap(checkout, service, monkeypatch, capsys):
    revision = status(capsys)['revision']

    def drift(cmd, **kw):
        result = service.run(cmd, **kw)
        if cmd[1] == 'bootstrap':
            managed('/dev/cu.other')
        return result

    monkeypatch.setattr(cli.subprocess, 'run', drift)
    assert switch(monkeypatch, '--expect-revision', revision) == 1
    assert service.calls.count('bootstrap') == 1 and retained().read_text() == PORT
    assert 'partially changed' in capsys.readouterr().out


@pytest.fixture
def bundle(tmp_path, monkeypatch):
    executable = tmp_path / 'A & B.app' / 'Contents' / 'MacOS' / 'dashtouch'
    executable.parent.mkdir(parents=True)
    executable.touch(mode=0o500)
    monkeypatch.setattr(sys, 'executable', str(executable))
    monkeypatch.setattr(sys, 'frozen', True, raising=False)
    monkeypatch.setattr(sys, '_MEIPASS', str(Path(cli.__file__).parents[1]), raising=False)
    return executable


def test_frozen_migration_requires_old_owner(service, capsys, monkeypatch, request):
    path = managed()
    service.state = 'running'
    old_python = sys.executable
    exe = request.getfixturevalue('bundle')
    before = snapshot(path.parent)
    assert status(capsys)['next_login'] == 'unknown'
    assert change('install') != 0 and change('uninstall') != 0
    assert snapshot(path.parent) == before and set(service.calls) == {'print'}
    with monkeypatch.context() as dev:
        dev.setattr(sys, 'frozen', False)
        dev.setattr(sys, 'executable', old_python)
        assert change('uninstall') == 0
    assert retained().read_text() == PORT and not retained().stat().st_mode & 0o077
    revision = status(capsys)['revision']
    monkeypatch.setattr(sys, 'argv', ['dashtouch', 'install-agent', '--expect-revision', revision])
    with pytest.raises(SystemExit) as result:
        cli.main()
    assert result.value.code == 0
    job = plistlib.loads(path.read_bytes())
    assert job['ProgramArguments'] == [str(exe), 'run']
    assert job['WorkingDirectory'] == str(exe.parent)
    assert job['Label'] == LABEL and configured_port() == PORT
    assert change('uninstall', status(capsys)['revision']) == 0
    assert not path.exists() and retained().read_text() == PORT


@pytest.mark.parametrize('kind', ['python3', 'moved', 'extra', 'running', 'waiting', 'denied'])
def test_frozen_refuses_non_owned_jobs(bundle, service, tmp_path, capsys, kind):
    service.state = 'running'
    if kind in ('running', 'waiting', 'denied'):
        service.state = kind
    else:
        path = managed()
        job = plistlib.loads(path.read_bytes())
        if kind == 'extra':
            job['ProgramArguments'].append('--other')
        else:
            job['ProgramArguments'][0] = str(bundle.with_name(kind))
        path.write_bytes(plistlib.dumps(job))
    before = snapshot(tmp_path)
    assert status(capsys)['next_login'] == 'unknown'
    assert change('install') != 0 and change('uninstall') != 0
    assert set(service.calls) == {'print'} and snapshot(tmp_path) == before


def test_frozen_lock_drift_and_failed_unload(bundle, service, capsys):
    with bundle.open('rb') as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        assert change('install') != 0 and not cli.PLIST_PATH.exists()
    assert change('install', port=PORT) == 0
    revision = status(capsys)['revision']
    managed('/dev/cu.changed')
    assert change('uninstall', revision) != 0 and 'bootout' not in service.calls
    service.failure = 'bootout'
    assert change('uninstall') != 0 and 'bootout' in service.calls
    assert configured_port() == '/dev/cu.changed' and not retained().exists()


@pytest.mark.parametrize('action', ['install', 'uninstall'])
@pytest.mark.parametrize('drift', ['bad_revision', 'runtime', 'identity', 'port', 'retained', 'denied'])
def test_guard_refuses_drift_before_mutating(service, capsys, action, drift):
    path = managed()
    if drift == 'retained':
        assert change('uninstall') == 0
        path = retained()
    service.calls.clear()
    revision = status(capsys)['revision']
    if drift == 'bad_revision':
        revision = 'invalid'
    elif drift == 'runtime':
        service.state = 'running'
    elif drift == 'identity':
        replacement = path.with_suffix('.new')
        replacement.write_bytes(path.read_bytes())
        replacement.chmod(0o600)
        replacement.replace(path)
    elif drift == 'port':
        managed('/dev/cu.other')
    elif drift == 'retained':
        path.write_text('/dev/cu.other')
    else:
        service.state = 'denied'
        revision = status(capsys)['revision']
    before = (path.stat().st_ino, path.stat().st_mtime_ns, path.read_bytes())
    assert change(action, revision) != 0
    assert (path.stat().st_ino, path.stat().st_mtime_ns, path.read_bytes()) == before
    assert cli.PLIST_PATH.exists() == (drift != 'retained')
    assert set(service.calls) == {'print'}


@pytest.mark.parametrize('action', ['install', 'uninstall'])
@pytest.mark.parametrize('unsafe', [
    'symlink', 'hardlink', 'writable', 'parent', 'malformed', 'Label', 'ProgramArguments',
    'WorkingDirectory', 'RunAtLoad', 'KeepAlive', 'StandardOutPath', 'StandardErrorPath',
    'EnvironmentVariables',
])
def test_unsafe_plist_is_never_replaced_or_removed(service, capsys, action, unsafe):
    path = managed()
    service.state = 'running'
    other = path.with_suffix('.original')
    if unsafe == 'symlink':
        path.rename(other)
        path.symlink_to(other)
    elif unsafe == 'hardlink':
        os.link(path, other)
    elif unsafe == 'writable':
        path.chmod(0o666)
    elif unsafe == 'parent':
        path.parent.chmod(0o777)
    elif unsafe == 'malformed':
        path.write_bytes(b'not a plist')
    else:
        data = plistlib.loads(path.read_bytes())
        if unsafe == 'EnvironmentVariables':
            data[unsafe]['UNEXPECTED'] = 'foreign'
        elif unsafe == 'ProgramArguments':
            data[unsafe][-1] = 'foreign.daemon'
        elif unsafe in ('KeepAlive', 'RunAtLoad'):
            data[unsafe] = False
        else:
            data[unsafe] += '.foreign'
        path.write_bytes(plistlib.dumps(data))
    before = snapshot(path.parent)
    assert status(capsys)['next_login'] == 'unknown'
    assert change(action) != 0
    assert snapshot(path.parent) == before
    assert set(service.calls) == {'print'}


@pytest.mark.parametrize('action', ['install', 'uninstall'])
@pytest.mark.parametrize('failure', ['bootout', 'running', 'denied', 'timeout'])
def test_uncertain_unload_blocks_next_step(service, action, failure):
    service.state = 'waiting'
    path = managed()
    if failure == 'bootout':
        service.failure = failure
    else:
        service.after_bootout = failure
    assert change(action) != 0
    assert 'bootout' in service.calls and 'bootstrap' not in service.calls
    assert path.is_file() and configured_port() == PORT


@pytest.mark.parametrize('swap', ['same_bytes', 'changed_bytes'])
def test_uninstall_rechecks_original_after_bootout(service, swap):
    path = managed()
    service.state = 'running'
    replacement = path.with_suffix('.new')
    replacement.write_bytes(path.read_bytes())
    replacement.chmod(0o600)

    def replace():
        if swap == 'same_bytes':
            replacement.replace(path)
        else:
            managed('/dev/cu.changed')

    service.on_bootout = replace
    assert change('uninstall') != 0
    assert 'bootout' in service.calls
    assert configured_port() == (PORT if swap == 'same_bytes' else '/dev/cu.changed')


@pytest.mark.parametrize('failure,runtime', [
    ('bootstrap', 'unloaded'), ('waiting', 'loaded'), ('absent', 'unloaded'), ('timeout', 'unknown'),
])
def test_install_partial_result_is_visible(service, capsys, failure, runtime):
    if failure == 'bootstrap':
        service.failure = failure
    else:
        service.after_bootstrap = failure
    assert change('install', port=PORT) != 0
    assert 'bootstrap' in service.calls
    report = status(capsys)
    assert (report['runtime'], report['next_login'], report['pinned']) == (runtime, 'on', True)
    assert configured_port() == PORT


def test_install_repeats_and_explicit_port_wins(service, capsys, monkeypatch):
    managed()
    assert change('install', status(capsys)['revision']) == 0
    assert configured_port() == PORT
    revision = status(capsys)['revision']
    monkeypatch.setattr(sys, 'argv', ['dashtouch', 'install-agent', '--expect-revision', revision,
                                      '--port', '/dev/cu.override'])
    with pytest.raises(SystemExit) as result:
        cli.main()
    assert result.value.code == 0
    assert configured_port() == '/dev/cu.override'


def login(monkeypatch):
    # Reconstruct the service solely from disk, never execute ProgramArguments.
    fake = Service()
    if cli.PLIST_PATH.exists():
        job = plistlib.loads(cli.PLIST_PATH.read_bytes())
        if job['RunAtLoad'] and job['Label'] == LABEL:
            fake.state = 'running'
    monkeypatch.setattr(cli.subprocess, 'run', fake.run)
    return fake


def test_disable_login_reenable_restores_full_private_pin(service, monkeypatch, capsys):
    managed()
    service.state = 'running'
    revision = status(capsys)['revision']
    monkeypatch.setattr(sys, 'argv', ['dashtouch', 'uninstall-agent', '--expect-revision', revision])
    with pytest.raises(SystemExit) as result:
        cli.main()
    assert result.value.code == 0
    assert not cli.PLIST_PATH.exists()
    pin = retained()
    assert pin.read_text().rstrip('\n') == PORT
    assert pin.stat().st_uid == os.getuid() and pin.stat().st_mode & 0o077 == 0
    fresh = login(monkeypatch)
    report = status(capsys)
    assert (report['runtime'], report['next_login'], report['pinned']) == ('unloaded', 'off', True)
    assert change('uninstall', report['revision']) == 0
    assert pin.read_text().rstrip('\n') == PORT
    assert set(fresh.calls) == {'print'}
    assert change('install', status(capsys)['revision']) == 0
    login(monkeypatch)
    report = status(capsys)
    assert (report['runtime'], report['next_login'], report['pinned']) == ('running', 'on', True)
    assert configured_port() == PORT


def test_unpinned_definition_clears_stale_retention(service, capsys):
    managed()
    assert change('uninstall') == 0
    managed(None)
    assert status(capsys)['pinned'] is False
    assert change('uninstall') == 0
    assert not retained().exists()
    assert change('install') == 0
    assert configured_port() is None


def test_unsafe_retention_preserves_managed_file(service, tmp_path):
    path = managed()
    pin = retained()
    pin.parent.mkdir(mode=0o700, exist_ok=True)
    other = tmp_path / 'other'
    other.write_text('/dev/cu.other')
    other.chmod(0o600)
    pin.symlink_to(other)
    assert change('uninstall') != 0
    assert path.exists() and configured_port() == PORT
    assert pin.is_symlink() and other.read_text() == '/dev/cu.other'


@pytest.mark.parametrize('action', ['install', 'uninstall'])
def test_file_operation_failure_is_not_success(service, action):
    path = managed()
    path.parent.chmod(0o500)
    try:
        assert change(action, port='/dev/cu.different' if action == 'install' else None) != 0
        assert configured_port() == PORT
        assert 'bootstrap' not in service.calls
    finally:
        path.parent.chmod(0o700)
