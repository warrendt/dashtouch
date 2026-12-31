#!/bin/sh
# Keep test state, preferences, caches, build products and evidence together.
set -eu
umask 077
unset CDPATH
cd "$(dirname "$0")"
case ${1:-all} in
    audit) exec sh ./audit-password.sh audit ;;
    bundle) sh ./audit-password.sh bundle ;;
    *) sh ./audit-password.sh interim ;;
esac
repo=$(cd .. && pwd -P)
case ${SCRATCH:-} in /*) ;; *) echo 'Set SCRATCH to a private absolute directory.' >&2; exit 2;; esac
out=$(cd -P "$SCRATCH" && pwd -P)
home=$(cd -P "${HOME:?}" && pwd -P)
case "$out/" in //|"$repo/"*|"$home/"*) echo 'SCRATCH must be outside the checkout and home.' >&2; exit 2;; esac
for d in home tmp cache config security build logs renders cache/clang cache/swift cache/spm; do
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
    swift "$cmd" --jobs 2 --disable-keychain --manifest-cache none --scratch-path "$out/build" \
        --config-path "$out/config" --security-path "$out/security" --cache-path "$out/cache/spm" "$@"
}
output_file() {
    if [ -L "$1" ] || { [ -e "$1" ] && [ ! -f "$1" ]; }; then
        echo "Unsafe output: $1" >&2; exit 2
    fi
}
tests() {
    log="$out/logs/$1.txt"
    output_file "$log"
    if [ "$1" = all ]; then set --; else set -- --filter "$1"; fi
    if ! run_swift test --disable-swift-testing "$@" >"$log" 2>&1; then
        tail -80 "$log" >&2; exit 1
    fi
    tail -7 "$log"
    grep -Eq 'Executed [1-9][0-9]* tests?, with 0 failures' "$log" || exit 1
}
metadata() {
    value=$(plutil -extract "$1" raw -expect "${3:-string}" -o - "$plist")
    [ "$value" = "$2" ] || { echo "Unexpected $1: $value" >&2; exit 1; }
}
bundle() {
    app="$out/Dashtouch.app"
    helper="$out/frozen/DashtouchHelper.app"
    [ -x "$helper/Contents/MacOS/dashtouch" ] && [ ! -L "$helper" ] || {
        echo 'Build the portable helper first with helper/freeze.sh.' >&2; exit 1
    }
    [ ! -e "$app" ] || { echo 'Use a fresh destination to avoid stale bundle files.' >&2; exit 1; }
    for d in "$app" "$app/Contents" "$app/Contents/MacOS" "$app/Contents/Resources"; do
        [ ! -L "$d" ] || exit 2
        mkdir -p "$d"
    done
    plist="$app/Contents/Info.plist"
    exe="$app/Contents/MacOS/Dashtouch"
    output_file "$plist"
    output_file "$exe"
    cp -f Info.plist "$plist"
    plutil -lint "$plist"
    metadata CFBundlePackageType APPL
    metadata CFBundleName Dashtouch
    metadata CFBundleExecutable Dashtouch
    metadata CFBundleIconFile AppIcon.icns
    metadata CFBundleIdentifier com.dashtouch.menubar
    metadata CFBundleShortVersionString 0.1.2
    metadata CFBundleVersion 5
    metadata LSMinimumSystemVersion 15.0
    metadata LSUIElement true bool

    mkdir "$app/Contents/Helpers"
    ditto "$helper" "$app/Contents/Helpers/DashtouchHelper.app"
    cp ../LICENSE "$app/Contents/Resources/LICENSE"
    cp AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
    echo 'Embedded the portable helper; no external launcher locator.'

    run_swift build -c release --product Dashtouch -Xlinker -no_adhoc_codesign
    bin=$(run_swift build -c release --show-bin-path)
    bin=$(cd -P "$bin" && pwd -P)
    case "$bin/" in "$out/build/"*) ;; *) exit 2;; esac
    [ ! -L "$bin/Dashtouch" ] && [ -x "$bin/Dashtouch" ] || exit 1
    cp -f "$bin/Dashtouch" "$exe"
    strip -S "$exe"
    # The local Swift driver may add a build-machine Xcode search path even
    # though all Swift libraries used by this target are supplied by macOS.
    otool -l "$exe" | sed -n 's/^[[:space:]]*path \(\/.*\.xctoolchain\/usr\/lib\/swift[^)]*\) (offset .*$/\1/p' |
    while IFS= read -r path; do
        install_name_tool -delete_rpath "$path" "$exe"
    done
    [ -f "$exe" ] && [ -x "$exe" ] || exit 1
    lipo "$exe" -verify_arch arm64
    commands=$(otool -l "$exe")
    case $commands in
        *LC_CODE_SIGNATURE*) echo 'Unexpected code signature.' >&2; exit 1;;
        *LC_MAIN*) echo "Staged arm64 executable before Developer ID signing: $exe";;
        *) echo 'Missing Mach-O entry point.' >&2; exit 1;;
    esac

    # Only this run's offscreen captures count, even after a failed earlier run.
    DASHTOUCH_EVIDENCE=$(mktemp -d "$out/tmp/evidence.XXXXXXXX")
    tests EvidenceTests
    (
        cd "$DASHTOUCH_EVIDENCE"
        set --
        for state in checking fresh refreshing disconnected ambiguous preferred-board unknown fault reboot paused denied legacy unavailable stale unpaired unsupported-focus invalid-response; do
            set -- "$@" "status-$state-light.png" "status-$state-dark.png"
        done
        for pane in general device advanced about; do
            set -- "$@" "settings-$pane-light.png" "settings-$pane-dark.png"
        done
        for state in empty ready identity-blocked saving saved denied error long-board confirmation; do
            set -- "$@" "password-$state-light.png" "password-$state-dark.png"
        done
        for state in empty named unnamed full count place lift second success failure timeout rename delete identify-waiting identify-matched; do
            set -- "$@" "fingers-$state-light.png" "fingers-$state-dark.png"
        done
        for state in on off loaded-only configured-only confirmation partial-failure menu checkout switched; do
            set -- "$@" "startup-$state-light.png" "startup-$state-dark.png"
        done
        for state in unchecked off on approval unavailable missing confirmation; do
            set -- "$@" "app-login-$state-light.png" "app-login-$state-dark.png"
        done
        set -- "$@" ring-light.png ring-dark.png support-light.png support-dark.png
        for state in checkup identify fingers; do
            set -- "$@" "unpaired-$state-light.png" "unpaired-$state-dark.png"
        done
        for image do
            [ -f "$image" ] && [ -s "$image" ] && [ ! -L "$image" ] || { echo "Invalid capture: $image" >&2; exit 1; }
            output_file "$out/renders/$image"
        done
        output_file "$out/renders/SHA256SUMS"
        shasum -a 256 "$@" >SHA256SUMS
        mv -f "$@" SHA256SUMS "$out/renders/"
        echo "$# offscreen captures (not native interaction): $out/renders/SHA256SUMS"
    )
    rmdir "$DASHTOUCH_EVIDENCE"
}
case ${1:-all} in
    all|MenuTests|StatusTests|RefreshTests|SettingsRouteTests|PaneTests|EvidenceTests|KeychainWriterTests|PasswordModelTests|FingerClientTests|FingersTests|PauseTests|FingerLifecycleTests|AutostartTests|AutostartServiceTests) tests "${1:-all}" ;;
    bundle) bundle ;;
    *) echo 'Expected all, audit, bundle or an XCTest class name.' >&2; exit 2 ;;
esac
