"""Paths and launch arguments for the checkout and the relocated helper."""
import html
from pathlib import Path
import plistlib
import sys

from . import __version__


def frozen() -> bool:
    return bool(getattr(sys, 'frozen', False))


def require_checkout() -> None:
    if frozen():
        raise RuntimeError('Firmware operations require a development checkout.')


def resource_root() -> Path:
    return Path(sys._MEIPASS) if frozen() else Path(__file__).parents[1]


def executable() -> Path:
    path = Path(sys.executable)
    if not path.is_absolute():
        raise ValueError('Expected an absolute helper path.')
    return path


def render_job(python: str, workdir: str, logs: Path, port_key: str, port: str | None) -> str:
    template = resource_root() / 'dashtouch_helper' / 'launchd_template.plist'
    if frozen():
        exe = executable()
        python, workdir = str(exe), str(exe.parent)
    extra = f'<key>{port_key}</key><string>{html.escape(port)}</string>' if port else ''
    xml = template.read_text(encoding='utf-8').format(
        python=html.escape(python), workdir=html.escape(workdir),
        logdir=html.escape(str(logs)), extra_env=extra)
    if not frozen():
        return xml
    job = plistlib.loads(xml.encode())
    if job['ProgramArguments'] != [python, '-m', 'dashtouch_helper.daemon']:
        raise ValueError('Unexpected helper template.')
    job['ProgramArguments'] = [python, 'run']
    return plistlib.dumps(job).decode()


def check_resources(label: str, port_key: str) -> None:
    """Exercise packaged dependencies without constructing a daemon or agent."""
    from cryptography.hazmat.primitives.ciphers.aead import AESGCM
    from serial import Serial
    from serial.tools.list_ports import comports

    if not __version__ or not all(map(callable, (AESGCM, Serial, comports))):
        raise ValueError('Missing runtime dependency.')
    for name in ('index.html', 'app.js', 'style.css'):
        if not (resource_root() / 'web' / name).read_bytes().strip():
            raise ValueError('Empty web asset.')

    logs = Path('/fixture/logs')
    pin = '/dev/cu.fixture&A<B'
    xml = render_job('/fixture/python', '/fixture', logs, port_key, pin)
    argv = ([str(executable()), 'run'] if frozen() else
            ['/fixture/python', '-m', 'dashtouch_helper.daemon'])
    expected = {
        'Label': label, 'ProgramArguments': argv,
        'WorkingDirectory': str(executable().parent) if frozen() else '/fixture',
        'RunAtLoad': True, 'KeepAlive': True,
        'StandardOutPath': str(logs / 'helper.log'),
        'StandardErrorPath': str(logs / 'helper.err'),
        'EnvironmentVariables': {'PYTHONUNBUFFERED': '1', port_key: pin},
    }
    if plistlib.dumps(plistlib.loads(xml.encode())) != plistlib.dumps(expected):
        raise ValueError('Unexpected job definition.')
