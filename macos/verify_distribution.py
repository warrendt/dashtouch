"""Fail-closed release checks for the host, embedded console app and its runtime."""
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import subprocess
import sys


def require(condition, message):
    if not condition:
        raise SystemExit('FAIL: ' + message)


def output(*command):
    return subprocess.check_output(command, stderr=subprocess.STDOUT, text=True)


def check_layout(bundle, identifier, executable, background):
    info = plistlib.loads((bundle / 'Contents/Info.plist').read_bytes())
    expected = plistlib.loads(Path('macos/Info.plist').read_bytes())
    require(all(info.get(k) == expected[k] for k in ('CFBundleVersion', 'CFBundleShortVersionString')),
            'wrong release version: ' + identifier)
    require(info['CFBundleIdentifier'] == identifier and info['CFBundleExecutable'] == executable
            and info['LSMinimumSystemVersion'] == '15.0' and info[background] is True,
            'incorrect bundle metadata: ' + identifier)
    main = bundle / 'Contents/MacOS' / executable
    require(main.is_file() and os.access(main, os.X_OK), 'missing executable: ' + identifier)
    print('PASS', identifier, info['CFBundleShortVersionString'], 'build', info['CFBundleVersion'],
          background, 'true, executable:', executable)
    return main


def check_native(path):
    require(output('/usr/bin/lipo', '-archs', path).strip() == 'arm64', 'architecture: ' + path.name)
    commands = output('/usr/bin/otool', '-l', path)
    minimum = re.search(r'\bminos (\d+(?:\.\d+)*)|LC_VERSION_MIN_MACOSX\s+cmdsize \d+\s+version (\d+(?:\.\d+)*)', commands)
    require(minimum, 'no minimum OS: ' + path.name)
    version = next(v for v in minimum.groups() if v)
    require(tuple(map(int, version.split('.'))) <= (15, 0, 0), 'deployment target: ' + path.name)
    for component in re.split(r'Load command \d+', commands):
        if not re.search(r'cmd LC_(?:RPATH|LOAD_\w*DYLIB|REEXPORT_DYLIB)', component):
            continue
        link = re.search(r'(?:name|path) (.+?) \(offset', component)
        require(link and link[1].startswith(('/System/Library/', '/usr/lib/', '@loader_path',
                                            '@executable_path', '@rpath/')), 'external dependency: ' + path.name)
    return version


def inspect(root, mode):
    require(mode in {'staged', 'signed', 'extracted'}, 'unknown mode')
    app = (root / 'extracted' if mode == 'extracted' else root) / 'Dashtouch.app'
    helper = app / 'Contents/Helpers/DashtouchHelper.app'
    require(not app.is_symlink() and not helper.is_symlink() and app.resolve() == app, 'bundle link')
    main = check_layout(app, 'com.dashtouch.menubar', 'Dashtouch', 'LSUIElement')
    icon = (app / 'Contents/Resources/AppIcon.icns').read_bytes()
    require(icon[:4] == b'icns' and icon == Path('macos/AppIcon.icns').read_bytes(), 'app icon')
    cli = check_layout(helper, 'com.dashtouch.helper', 'dashtouch', 'LSBackgroundOnly')
    resources = helper / 'Contents/Resources'
    for name in ['web/index.html', 'web/app.js', 'web/style.css', 'dashtouch_helper/launchd_template.plist']:
        path = resources / name
        require(path.is_file() and path.read_bytes() == (Path('helper') / name).read_bytes(), 'resource: ' + name)
    require((resources / 'Notices/Python/LICENSE.txt').is_file(), 'missing Python notice')
    blocked = {'helperlocator.json', '.git', '.env', 'secrets.h', 'firmware', 'tests', '.venv', 'token',
               'webui-url', 'labels.json', '__pycache__', 'credentials', 'tools'}
    markers = [os.fsencode(Path.cwd()), os.fsencode(root), b'-----BEGIN PRIVATE KEY-----',
               b'-----BEGIN RSA PRIVATE KEY-----', b'-----BEGIN EC PRIVATE KEY-----']
    markers.extend(os.fsencode(os.environ[k]) for k in ('AUDIT_ORIGINAL_HOME', 'AUDIT_PROFILE') if os.environ.get(k))
    native = {}
    for path in sorted(app.rglob('*')):
        relative = str(path.relative_to(app))
        require(path.name.lower() not in blocked and not path.name.startswith('.env.') and
                path.suffix.lower() not in {'.p12', '.p8', '.key', '.keychain-db'}, 'forbidden payload: ' + relative)
        if path.is_symlink():
            require(not os.path.isabs(os.readlink(path)) and path.resolve(strict=True).is_relative_to(helper),
                    'external symbolic link: ' + relative)
            continue
        if path.is_dir():
            continue
        require(path.is_file(), 'non-regular payload: ' + relative)
        data = path.read_bytes()
        require(not any(m in data for m in markers), 'private build reference: ' + relative)
        if data[:4] in (b'\xcf\xfa\xed\xfe', b'\xca\xfe\xba\xbe', b'\xca\xfe\xba\xbf'):
            native[relative] = check_native(path)
        elif path.suffix in {'.dylib', '.so'} or path in (main, cli):
            raise SystemExit('Invalid Mach-O: ' + relative)
    require(any('libpython' in n for n in native) and any('_rust.' in n for n in native), 'missing runtime')
    require(all(str(path.relative_to(app)) in native for path in (main, cli)), 'linked entry point')
    print('PASS', len(native), 'arm64 components compatible with macOS 15; resources, links and payload checked')
    report = root / 'audit' / (mode + '-native.json')
    if mode != 'staged':
        prior = json.loads((root / 'audit/staged-native.json').read_text())
        require(prior == native, 'native inventory changed')
        for target in (helper, app):
            subprocess.run(['/usr/bin/codesign', '--verify', '--deep', '--strict', '--verbose=2', target], check=True)
        digests = {name: hashlib.sha256((app / name).read_bytes()).hexdigest() for name in native}
        if mode == 'extracted':
            require(digests == json.loads((root / 'audit/signed-code.json').read_text()), 'signed binaries changed')
            subprocess.run(['/usr/bin/xcrun', 'stapler', 'validate', app], check=True)
            subprocess.run(['/usr/sbin/spctl', '--assess', '--type', 'execute', '-vv', app], check=True)
        (root / 'audit' / (mode + '-code.json')).write_text(json.dumps(digests, indent=2))
    # Run only after layout and (on the final copy) signature verification.
    usage = subprocess.check_output([cli, '--help'], cwd=root / 'tmp', text=True, timeout=20)
    require('self-check' in usage and 'install-agent' in usage and 'switch-agent' in usage
            and 'pairing' not in usage, 'CLI surface')
    checked = subprocess.check_output([cli, 'self-check'], cwd=root / 'tmp', text=True, timeout=20)
    require(checked.strip() == 'PASS', 'offline self-check')
    report.write_text(json.dumps(native, indent=2))
    print('PASS portable helper --help and offline self-check from unrelated working directory')


if __name__ == '__main__':
    inspect(Path(sys.argv[1]).resolve(), sys.argv[2])
