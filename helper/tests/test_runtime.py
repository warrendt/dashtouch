"""Only packaged resources, synthetic paths and in-memory CLI probes."""
from pathlib import Path
import plistlib
import sys

import pytest

from dashtouch_helper import cli, runtime


@pytest.fixture(autouse=True)
def offline(monkeypatch):
    def forbidden(*args, **kwargs):
        pytest.fail('unexpected external call')

    monkeypatch.setattr(cli.subprocess, 'run', forbidden)
    monkeypatch.setattr(cli.webbrowser, 'open', forbidden)
    monkeypatch.setattr(cli.urllib.request, 'urlopen', forbidden)
    monkeypatch.setattr(cli, '_login_agent', forbidden)
    monkeypatch.setattr(cli.daemon_mod, 'main', forbidden)
    monkeypatch.setattr(cli.getpass, 'getpass', forbidden)
    monkeypatch.setattr('builtins.input', forbidden)
    monkeypatch.setattr(cli.pysecrets, 'token_bytes', forbidden)
    for name in ('get_password', 'set_password', 'get_pairing_key', 'set_pairing_key',
                 'get_session_token', 'set_session_token'):
        monkeypatch.setattr(cli.keychain, name, forbidden)


@pytest.fixture
def frozen(tmp_path, monkeypatch):
    root = tmp_path / 'relocated & offline' / 'Frameworks'
    for name in ('web/index.html', 'web/app.js', 'web/style.css',
                 'dashtouch_helper/launchd_template.plist'):
        target = root / name
        target.parent.mkdir(exist_ok=True, parents=True)
        target.write_bytes((runtime.resource_root() / name).read_bytes())
    monkeypatch.setattr(sys, 'frozen', True, raising=False)
    monkeypatch.setattr(sys, '_MEIPASS', str(root), raising=False)
    monkeypatch.setattr(sys, 'executable', str(root.parent / 'MacOS' / 'dashtouch'))
    return root


def command(monkeypatch, capsys, *args):
    monkeypatch.setattr(sys, 'argv', ['dashtouch', *args])
    with pytest.raises(SystemExit) as exit_info:
        cli.main()
    out = capsys.readouterr()
    return exit_info.value.code, out.out, out.err


def test_checkout(monkeypatch, capsys):
    assert runtime.resource_root() == Path(cli.__file__).parents[1]
    code, help_text, _ = command(monkeypatch, capsys, '--help')
    assert code == 0 and 'setup' in help_text and 'pairing' in help_text
    assert command(monkeypatch, capsys, 'self-check') == (0, 'PASS\n', '')


def test_relocated_offline(frozen, tmp_path, monkeypatch, capsys):
    monkeypatch.chdir(tmp_path)
    assert runtime.resource_root() == frozen
    before = list(tmp_path.rglob('*'))
    assert command(monkeypatch, capsys, 'self-check') == (0, 'PASS\n', '')
    assert list(tmp_path.rglob('*')) == before


def test_background_job_runs_the_embedded_executable_directly(frozen, tmp_path):
    job = plistlib.loads(runtime.render_job('/legacy/Python.app/Contents/MacOS/Python', '/legacy',
                                          tmp_path, 'DASHTOUCH_SERIAL_PORT', None).encode())
    assert job['ProgramArguments'] == [str(frozen.parent / 'MacOS/dashtouch'), 'run']
    assert job['WorkingDirectory'] == str(frozen.parent / 'MacOS')
    assert job['KeepAlive'] is True and job['RunAtLoad'] is True


@pytest.mark.parametrize('missing', ['web/index.html', 'web/style.css', 'web/app.js',
                                    'dashtouch_helper/launchd_template.plist', 'import', 'label'])
def test_check_fails_closed(frozen, monkeypatch, capsys, missing):
    if missing == 'import':
        monkeypatch.setitem(sys.modules, 'cryptography.hazmat.primitives.ciphers.aead', None)
    elif missing == 'label':
        template = frozen / 'dashtouch_helper/launchd_template.plist'
        template.write_text(template.read_text().replace(cli.AGENT_SERVICE, 'private-fixture'))
    else:
        (frozen / missing).unlink()
    assert command(monkeypatch, capsys, 'self-check') == (1, '', 'FAIL\n')


def test_frozen_no_builder_commands(frozen, monkeypatch, capsys):
    code, help_text, _ = command(monkeypatch, capsys, '--help')
    assert code == 0 and 'password' in help_text and 'self-check' in help_text
    for name in ('setup', 'pairing'):
        assert name not in help_text
        code, out, err = command(monkeypatch, capsys, name, 'private-fixture')
        assert code != 0 and 'private-fixture' not in out + err
        assert getattr(cli, 'cmd_' + name)(None) != 0
    with pytest.raises(RuntimeError):
        cli.write_secrets(b'', frozen / 'never')
    with pytest.raises(RuntimeError):
        cli.find_and_flash()
    assert not (frozen / 'never').exists()
