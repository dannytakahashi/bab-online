#!/bin/bash
# The macOS UI tests (BABOnlineUI-macOS.xctestplan) with a result bundle and a summary.
#
# macOS XCUITest moves the real cursor and types on the real keyboard, so this refuses to run
# unless the Mac is a virtual machine (`sysctl -n kern.hv_vmm_present` prints 1: a GitHub macOS
# runner, a tart guest) or --i-am-at-the-keyboard is passed (the owner, for one run they chose).
# Never on the owner's Mac otherwise (iOSClient/CLAUDE.md, "macOS app").
#
#   iOSClient/scripts/mac-ui-tests.sh [options] [-- <extra xcodebuild arguments>]
#     --derived-data <dir>   derived data (default ~/dd-bab-mac-ui: local to the machine, never a share)
#     --results <dir>        where the .xcresult goes (default ~/bab-mac-ui-results)
#     --seed-packages <dir>  a SourcePackages folder to copy into the derived data when it has none
#                            (default $BAB_SP_SEED; e.g. "/Volumes/My Shared Files/sp/SourcePackages")
#     --only <Class[/test]>  run only these (repeatable): -only-testing:BABOnlineUITests/<arg>
#     --sign none|adhoc      CODE_SIGNING_ALLOWED=NO (default) or ad-hoc signing (CODE_SIGN_IDENTITY=-)
#     --i-am-at-the-keyboard run on a Mac that is not a VM
#
# In the tart VM (the worktree shared at "/Volumes/My Shared Files/wt"):
#   automationmodetool enable-automationmode-without-authentication
#   "/Volumes/My Shared Files/wt/iOSClient/scripts/mac-ui-tests.sh" \
#       --seed-packages "/Volumes/My Shared Files/sp/SourcePackages" --only AuthScreensUITests
# The Live* classes skip without their TEST_RUNNER_BAB_LIVE_* environment (export it before
# running: xcodebuild hands TEST_RUNNER_* variables to the runner), never port 3000. Their server
# runs on the host (BAB_LIVE_PORT=<38xxx>), and inside the VM the app and
# TEST_RUNNER_BAB_LIVE_SERVER must still say http://localhost:<38xxx>: the Debug app ignores a
# -serverURL that is not localhost / 127.0.0.1 (ServerConfig, the safety rule; it would fall back
# to localhost:3000), the Live* guards skip a non-localhost server, and the agent server listens
# on 127.0.0.1 only. So bridge the port with two TCP forwarders: in the VM 127.0.0.1:<38xxx> ->
# 192.168.64.1:<38xxx>, and on the host 192.168.64.1:<38xxx> (the tart bridge only, never
# 0.0.0.0) -> 127.0.0.1:<38xxx>. Never point the app at http://192.168.64.1:<38xxx> directly.
# Exit status: xcodebuild's (0 = every selected test passed or skipped), 2 = refused or bad usage.
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
repo="$(cd "$here/../.." && pwd)"
project="$repo/iOSClient/BABOnline.xcodeproj"

derived="$HOME/dd-bab-mac-ui"
results="$HOME/bab-mac-ui-results"
seed="${BAB_SP_SEED:-}"
sign="none"
at_keyboard=0
only=()
extra=()

while [ $# -gt 0 ]; do
    case "$1" in
        --derived-data) derived="$2"; shift 2 ;;
        --results) results="$2"; shift 2 ;;
        --seed-packages) seed="$2"; shift 2 ;;
        --only) only+=("-only-testing:BABOnlineUITests/$2"); shift 2 ;;
        --sign) sign="$2"; shift 2 ;;
        --i-am-at-the-keyboard) at_keyboard=1; shift ;;
        --) shift; extra=("$@"); break ;;
        -h|--help) sed -n '2,31p' "$0"; exit 0 ;;
        *) echo "mac-ui-tests: unknown argument: $1" >&2; exit 2 ;;
    esac
done

vmm="$(sysctl -n kern.hv_vmm_present 2>/dev/null || echo 0)"
if [ "$vmm" != "1" ] && [ "$at_keyboard" != "1" ]; then
    echo "mac-ui-tests: refusing: this Mac is not a virtual machine (kern.hv_vmm_present=$vmm)." >&2
    echo "macOS UI tests drive the real cursor and keyboard. Run them in a VM (the tart guest" >&2
    echo "bab-mac-ui, a GitHub macOS runner), or pass --i-am-at-the-keyboard for a run you chose." >&2
    exit 2
fi

case "$derived" in
    /Volumes/*|"$repo"/*)
        echo "mac-ui-tests: refusing: derived data must be local to this machine, not under $repo or /Volumes: $derived" >&2
        exit 2 ;;
esac

case "$sign" in
    none) signing=(CODE_SIGNING_ALLOWED=NO) ;;
    adhoc) signing=(CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO DEVELOPMENT_TEAM=) ;;
    *) echo "mac-ui-tests: --sign none|adhoc" >&2; exit 2 ;;
esac

mkdir -p "$derived" "$results"
derived="$(cd "$derived" && pwd)"
if [ ! -d "$derived/SourcePackages" ] && [ -n "$seed" ]; then
    echo "mac-ui-tests: seeding $derived/SourcePackages from $seed"
    # -X: no extended attributes (a virtiofs share cannot give a symlink's, and cp then fails)
    cp -RX "$seed" "$derived/SourcePackages"
    chmod -R u+w "$derived/SourcePackages"
fi
# a copied SourcePackages names its old place in workspace-state.json (the WebRTC
# xcframework's absolute path): point it here
state="$derived/SourcePackages/workspace-state.json"
if [ -f "$state" ]; then
    sed -i '' -E "s#\"path\"([[:space:]]*):([[:space:]]*)\"[^\"]*/SourcePackages/#\"path\"\1:\2\"$derived/SourcePackages/#g" "$state"
fi
packages=()
if [ -d "$derived/SourcePackages/checkouts" ]; then
    packages=(-disableAutomaticPackageResolution)
fi

stamp="$(date +%Y%m%d-%H%M%S)"
bundle="$results/mac-ui-$stamp.xcresult"
log="$results/mac-ui-$stamp.log"

# xcodebuild hands TEST_RUNNER_<NAME> to the runner as <NAME>: MacUIGuard reads either form, and the
# plan sets TEST_RUNNER_BAB_MAC_UI=1 itself. MacUIGuard also checks kern.hv_vmm_present in the
# test process, so on a Mac that is not a VM only --i-am-at-the-keyboard lets a class run.
export TEST_RUNNER_BAB_MAC_UI=1
if [ "$at_keyboard" = "1" ]; then
    export TEST_RUNNER_BAB_MAC_UI_AT_KEYBOARD=1
else
    unset TEST_RUNNER_BAB_MAC_UI_AT_KEYBOARD BAB_MAC_UI_AT_KEYBOARD
fi

echo "mac-ui-tests: $(sw_vers -productName) $(sw_vers -productVersion), $(xcodebuild -version | head -1), vm=$vmm"
echo "mac-ui-tests: result bundle $bundle"
status=0
xcodebuild test \
    -project "$project" -scheme BABOnline -testPlan BABOnlineUI-macOS \
    -destination 'platform=macOS,arch=arm64' \
    -derivedDataPath "$derived" "${packages[@]+"${packages[@]}"}" \
    -resultBundlePath "$bundle" \
    "${only[@]+"${only[@]}"}" "${signing[@]}" "${extra[@]+"${extra[@]}"}" \
    > "$log" 2>&1 || status=$?

echo "mac-ui-tests: xcodebuild exit $status (log $log)"
grep -E "^(Test Suite|Test Case).*(passed|failed|skipped)|error:|\*\* TEST" "$log" | tail -60 || true
# a part of a test left out on macOS (MacUIGuard.applies / runsTextSize logs it): never silent
awk '/^Test Case .* started/ { t = $3 " " $4; gsub(/\047/, "", t) }
     /^MacUIGuard: part skipped on macOS: / { sub(/^MacUIGuard: part skipped on macOS: /, ""); print "  partial  " t "  (" $0 ")" }' "$log" \
    | sort | uniq -c | sed 's/^ *\([0-9]*\) *\(.*\)/  \2 x\1/' || true

if [ -d "$bundle" ]; then
    summary="$results/mac-ui-$stamp-summary.json"
    if xcrun xcresulttool get test-results summary --path "$bundle" > "$summary" 2>/dev/null; then
        for key in result totalTestCount passedTests failedTests skippedTests expectedFailures; do
            printf 'mac-ui-tests: %-16s %s\n' "$key" "$(plutil -extract "$key" raw -o - "$summary" 2>/dev/null || echo '?')"
        done
        tests="$results/mac-ui-$stamp-tests.json"
        if xcrun xcresulttool get test-results tests --path "$bundle" > "$tests" 2>/dev/null && command -v python3 >/dev/null; then
            # every test case with its result, and a skip's reason
            python3 -I - "$tests" <<'PY' || true
import json, sys
def walk(node, out):
    if node.get("nodeType") == "Test Case":
        reason = ""
        for child in node.get("children", []):
            if child.get("nodeType") in ("Failure Message", "Skip Message"):
                reason = child.get("name", "")
                break
        out.append((node.get("result", "?"), node.get("nodeIdentifier", node.get("name", "?")), reason))
    for child in node.get("children", []):
        walk(child, out)
rows = []
for top in json.load(open(sys.argv[1])).get("testNodes", []):
    walk(top, rows)
for result, name, reason in sorted(rows):
    print(f"  {result:<8} {name}" + (f"  ({reason})" if reason else ""))
PY
        fi
    else
        echo "mac-ui-tests: could not read the result bundle's summary"
    fi
fi
exit "$status"
