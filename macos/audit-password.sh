#!/bin/sh
# Called from check.sh before Swift runs. Lexical tripwires, not a data-flow
# proof: review indirect calls, aliases and split expressions at these sites.
set -eu
export LC_ALL=C
if [ "$1" != interim ]; then
    for name in PasswordModel PasswordPane KeychainWriter; do
        file=Sources/DashtouchCore/$name.swift
        [ -f "$file" ] && [ -s "$file" ] && [ ! -L "$file" ] || {
            echo "Missing or invalid source: $file" >&2; exit 1
        }
    done
fi

# Never print a matching line, literal, or captured substring.
find Sources Tests -name '*.swift' -exec awk -v mode="$1" '
function site(kind) { print FILENAME ":" FNR ": " kind }
function reject(kind) { site("BLOCK " kind); failed = 1 }
function checkSecurity(    tokens,n,i) {
    n = split($0, tokens, /[^[:alnum:]_]+/)
    for (i = 1; i <= n; i++) {
        if (tokens[i] !~ /^(SecItem|SecKeychain|kSecReturn|SecurityDriver)/) continue
        if (writer && tokens[i] ~ /^(SecKeychain|SecKeychainCopyDefault|SecItemUpdate|SecItemAdd|SecurityDriver)$/) continue
        reject("Security operation")
        return
    }
}
FNR == 1 {
    test = FILENAME ~ /^Tests\//
    writer = FILENAME == "Sources/DashtouchCore/KeychainWriter.swift"
    root = FILENAME == "Sources/DashtouchCore/AppController.swift"
    status = FILENAME == "Sources/DashtouchCore/StatusClient.swift"
    startup = FILENAME == "Sources/DashtouchCore/AutostartService.swift"
    appLogin = FILENAME == "Sources/DashtouchCore/MainAppLoginService.swift"
    sensitive = writer || FILENAME ~ /\/(PasswordModel|PasswordPane)\.swift$/
}
{
    flow = /SecureField|Password(Model|Pane|Rules)|Binding|KeychainWrit|BoardAccount|revalidate|(^|[^[:alnum:]_])(entry|pending|editor|bytes|writer)([^[:alnum:]_]|$)/
    security = /(^|[^[:alnum:]_])Sec(Item|Keychain)|kSecReturn|SecurityDriver/
    live = /\.[[:space:]]*live([^[:alnum:]_]|$)/
    cli = /(^|[^[:alnum:]_])(Process|NSTask|CommandLine|popen|posix_spawn)([^[:alnum:]_]|$)|(^|[^.[:alnum:]_])system[[:space:]]*\(|\/usr\/bin\/security|dashtouch[[:space:]]+password/
    send = /\.[[:space:]]*(data|upload|download|webSocket)Task/ || /\.(data|bytes|upload|download)[[:space:]]*\([[:space:]]*(for|from|with)[[:space:]]*:/
    network = send || /URL(Session|Request|Connection)|httpBody|NWConnection/
    clipboard = /Pasteboard|pasteboard|clipboard|copyToClipboard/
    fileWrite = /\.[[:space:]]*write[[:space:]]*\(/ && !/\.write\([^,]+,[[:space:]]*for:/
    storage = fileWrite || /UserDefaults|AppStorage|SceneStorage|File(Handle|Manager)|OutputStream|createFile|JSONEncoder|PropertyListEncoder|NSKeyedArchiver/
    diagnostic = /(^|[^[:alnum:]_])(print|debugPrint|dump|NSLog|os_log|OSLog|Logger|logger|log|fatalError|assert|assertionFailure|precondition|preconditionFailure|fputs|printf|stderr|stdout)([^[:alnum:]_]|$)/
    evidence = /XCT(Assert|Fail|Attachment|Context)|#(expect|require)|Offscreen\.capture/
    if (mode == "audit") {
        if (flow || /\.write[[:space:]]*\(/) site("flow")
        if (security || live || /StatusClient|kSecValueData/) site("adapter")
        if (network) site(status ? "review status transport" : "transport")
        if (clipboard) site(root ? "review status clipboard" : "clipboard")
        if (storage) site("persistence")
        if (diagnostic) site("diagnostic")
        if (evidence) site("test output")
        if (cli) site("CLI")
    }
    if (security) checkSecurity()
    # The only process launcher is the fixed, revision-guarded startup bridge.
    allowedProcess = startup && /^[[:space:]]*let [a-zA-Z]+ = Process\(\)[[:space:]]*$/
    if ((cli && !allowedProcess) || (live && !root)) reject("CLI or live selection")
    allowLogin = appLogin && (/^import ServiceManagement$/ || /^[[:space:]]*private var item: SMAppService \{ SMAppService\.mainApp \}$/)
    if ((/SMAppService|import ServiceManagement/ && !allowLogin) || /\/bin\/launchctl/) reject("live service")
    if (test && /MainAppLoginService|HelperTrust\.verifiedHostTeam|HelperTrust\.bundled/) reject("live authority in fixture")
    if (startup && (clipboard || network || diagnostic || /SecureField|Keychain|PasswordModel|\/bin\/(sh|bash|zsh)/)) reject("unsafe startup bridge")
    # StatusTests constructs one suspended redirect task, never resumed.
    inert = FILENAME == "Tests/DashtouchCoreTests/StatusTests.swift" && /^[[:space:]]*let task = session\.dataTask\(with: origin\)[[:space:]]*$/
    shared = /UserDefaults[.[:space:]]+standard|NSStatusBar[.[:space:]]+system|URLSession[.[:space:]]+shared|NSApp[.[:space:]]+activate/
    if (test && (shared || (send && !inert) || /AppController|requestStatus|publishedLink|task[[:space:]]*\.resume/)) reject("live fixture")
    if (sensitive && (network || clipboard || storage || diagnostic || evidence)) reject("password sink")
}
END { if (failed) exit 1 }
' {} +
