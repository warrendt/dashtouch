#!/bin/sh
# Keep test state, preferences, caches, build products and evidence together.
set -eu
umask 077
cd "$(dirname "$0")"
repo=$(cd .. && pwd -P)
case ${SCRATCH:-} in /*) ;; *) echo 'Set SCRATCH to a private absolute directory.' >&2; exit 2;; esac
out=$(cd "$SCRATCH" && pwd -P)
case "$out/" in //|"$repo/"*|"${HOME:?}/"*) echo 'SCRATCH must be outside the checkout and home.' >&2; exit 2;; esac
for d in home tmp cache config security build logs renders; do
    [ ! -L "$out/$d" ] || exit 2
    mkdir -p "$out/$d"
done
export HOME="$out/home" CFFIXED_USER_HOME="$out/home" TMPDIR="$out/tmp"
export XDG_CACHE_HOME="$out/cache" CLANG_MODULE_CACHE_PATH="$out/cache/clang"
export SWIFTPM_MODULECACHE_OVERRIDE="$out/cache/swift" DASHTOUCH_EVIDENCE="$out/renders"
command -v swift >/dev/null
swift --version
run_swift() {
    cmd=$1; shift
    swift "$cmd" --disable-keychain --manifest-cache none --scratch-path "$out/build" \
        --config-path "$out/config" --security-path "$out/security" --cache-path "$out/cache/spm" "$@"
}
tests() {
    if grep -En 'StatusClient\.live\(|UserDefaults\.standard|NSStatusBar\.system|URLSession\.shared|NSApp\.activate\(' Tests/*/*.swift; then
        echo 'A test refers to a live adapter.' >&2; exit 1
    fi
    log="$out/logs/$1.txt"
    if [ "$1" = all ]; then set --; else set -- --filter "$1"; fi
    if ! run_swift test --disable-swift-testing "$@" >"$log" 2>&1; then
        tail -80 "$log" >&2; exit 1
    fi
    tail -7 "$log"
    grep -Eq 'Executed [1-9][0-9]* tests?, with 0 failures' "$log" || exit 1
}
case ${1:-all} in
    all|MenuTests|StatusTests|RefreshTests|EvidenceTests) tests "${1:-all}" ;;
    *) echo 'Expected all or an XCTest class name.' >&2; exit 2 ;;
esac
