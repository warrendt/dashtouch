"""Paths and launch arguments for the checkout and the relocated helper."""
import html
from pathlib import Path
import plistlib
import sys


def frozen() -> bool:
    return bool(getattr(sys, 'frozen', False))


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
