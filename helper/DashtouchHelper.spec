# A console bootloader preserves the CLI's stdin/stdout. BUNDLE separates
# native code and resources in the standard nested macOS layout.
from importlib.metadata import distribution
from pathlib import Path
import os
import plistlib
import sysconfig

source = Path(SPECPATH)
app = plistlib.loads((source.parent / 'macos/Info.plist').read_bytes())
assets = [(str(source / 'web' / file), 'web') for file in ('index.html', 'style.css', 'app.js')]
assets += [
    (str(source / 'dashtouch_helper/launchd_template.plist'), 'dashtouch_helper'),
    (str(source.parent / 'LICENSE'), 'Notices/Dashtouch'),
    (str(Path(sysconfig.get_path('stdlib')) / 'LICENSE.txt'), 'Notices/Python'),
    (os.environ['SERIAL_NOTICE'], 'Notices/pyserial'),
]
for package in ('cryptography', 'cffi', 'pycparser', 'pyinstaller'):
    dist = distribution(package)
    assets += [(str(dist.locate_file(f)), 'Notices/' + package) for f in dist.files
               if f.name.startswith(('LICENSE', 'COPYING'))]

analysis = Analysis([str(source / 'frozen_main.py')], pathex=[str(source)], datas=assets,
                    hiddenimports=['serial.tools.list_ports_osx', '_cffi_backend'],
                    excludes=['test', 'tests', 'pytest', 'tkinter', 'idlelib', 'ensurepip', 'pip', 'setuptools'],
                    optimize=0)
archive = PYZ(analysis.pure)
exe = EXE(archive, analysis.scripts, [], name='dashtouch', console=True,
          exclude_binaries=True, target_arch='arm64', strip=False, upx=False)
directory = COLLECT(exe, analysis.binaries, analysis.datas, name='cli', strip=False, upx=False)
bundle = BUNDLE(directory, name='DashtouchHelper.app', bundle_identifier='com.dashtouch.helper',
                version=app['CFBundleShortVersionString'],
                info_plist={'LSBackgroundOnly': True, 'LSMinimumSystemVersion': app['LSMinimumSystemVersion'],
                            'CFBundleVersion': app['CFBundleVersion']})
