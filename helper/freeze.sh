#!/bin/sh
# Build only. Never include the checkout, environment or user's mutable data.
set -eu
umask 077
unset CDPATH PYTHONPATH PYTHONHOME
case ${SCRATCH:-} in /*) ;; *) echo 'Use an absolute, private scratch directory.' >&2; exit 2;; esac
out=$(cd -P "$SCRATCH" && pwd -P)
source=$(cd -P "$(dirname "$0")" && pwd -P)
case "$out/" in //|"${source%/*}/"*|"${HOME:?}/"*) exit 2;; esac
export HOME="$out/home" CFFIXED_USER_HOME="$out/home" TMPDIR="$out/tmp"
export PYINSTALLER_CONFIG_DIR="$out/cache/pyinstaller" XDG_CACHE_HOME="$out/cache"
export PYTHONDONTWRITEBYTECODE=1
mkdir -p "$HOME" "$TMPDIR" "$PYINSTALLER_CONFIG_DIR"
export SERIAL_NOTICE="$out/audit/pyserial-license.txt"
test -x "${FREEZE_PY:?Set FREEZE_PY to the isolated build interpreter}"
test "$(shasum -a 256 "$SERIAL_NOTICE" | cut -d ' ' -f1)" = f91cb9813de6a5b142b8f7f2dede630b5134160aedaeaf55f4d6a7e2593ca3f3
"$FREEZE_PY" -I -B -c 'import sys,platform,importlib.metadata as m
if sys.version_info[:2] != (3,12) or platform.machine() != "arm64": raise SystemExit("Expected arm64 Python 3.12")
for line in open(sys.argv[1]):
    if "==" in line:
        package, version = line.strip().split("==")
        if m.version(package) != version: raise SystemExit("Unexpected version: " + package)' "$source/freeze-requirements.txt"
work=$(mktemp -d "$out/tmp/freeze.XXXXXXXX")
cd "$work"
"$FREEZE_PY" -I -B -m PyInstaller --noconfirm --workpath "$work/build" --distpath "$work/dist" "$source/DashtouchHelper.spec"
mkdir -p "$out/frozen"
target="$out/frozen/DashtouchHelper.app"
test ! -e "$target" || { echo 'Use a fresh freeze destination.' >&2; exit 1; }
ditto "$work/dist/DashtouchHelper.app" "$target"
exe="$target/Contents/MacOS/dashtouch"
"$exe" --help > "$out/frozen/cli-help.txt"
"$exe" self-check
