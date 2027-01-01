#!/bin/zsh
# Sets up a clone of Netzli to build and test it (CONTRIBUTING.md, 02 › Issues and contributions): checks Xcode, the
# simulator CI uses, XcodeGen, uv and jq; writes App/Config/Local.xcconfig, or adds a team to it; and generates the
# Xcode project. It asks for nothing else: no router, no password, no account.
#
#   tools/setup.sh                # to build for the simulator, without a signing team
#   tools/setup.sh ABCDE12345     # with your team, to run Netzli on your iPhone too, under a bundle ID of yours
#
# Then: open Netzli.xcodeproj, run the Netzli scheme, and tap *Try the demo* (docs/development.md › Building).
set -euo pipefail
cd "${0:A:h}/.."

team=${1:-}
if [[ -n $team && ! $team =~ '^[A-Z0-9]{10}$' ]]; then
    print -u2 "A team ID is 10 letters and digits, e.g. ABCDE12345: Xcode › Settings › Accounts, or developer.apple.com › Membership."
    exit 2
fi

workflow=.github/workflows/ci.yml
failed=0
want=$(sed -n 's/.*Xcode_\([0-9.]*\)\.app.*/\1/p' $workflow | head -1)
have=$(xcodebuild -version 2>/dev/null | awk '/^Xcode/ { print $2 }' || true)
if [[ -z $have ]]; then
    print -u2 "✗ Xcode: none selected. Install Xcode $want (developer.apple.com/download/all), then:" \
        "sudo xcode-select -s /Applications/Xcode.app"
    failed=1
elif [[ $have != $want ]]; then
    print "! Xcode $have is selected; CI uses Xcode $want. Netzli may build, but tools/ci-local.sh, which every pull" \
        "request needs, runs only with Xcode $want: developer.apple.com/download/all has it, next to the App Store's."
else
    print "✓ Xcode $have"
fi

# The simulators CI tests on, e.g. "platform=iOS Simulator,name=iPhone 17,OS=27.2", and an iPad.
for destination in ${(f)"$(grep -o "platform=iOS Simulator[^']*" $workflow | sort -u)"}; do
    device=${${destination#*name=}%%,*}
    os=${destination##*OS=}
    [[ -n $have ]] || break
    if xcrun simctl list devices available 2>/dev/null | awk -v os="-- iOS $os --" -v device="    $device (" '
        /^-- / { in_os = ($0 == os) } in_os && index($0, device) == 1 { found = 1 } END { exit !found }'; then
        print "✓ the $device simulator with iOS $os"
    else
        print "! No $device simulator with iOS $os, which tools/ci-local.sh tests on. Add iOS $os in Xcode › Settings ›" \
            "Components, then: xcrun simctl create \"$device\" \"$device\" com.apple.CoreSimulator.SimRuntime.iOS-${os//./-}"
    fi
done

if command -v xcodegen >/dev/null; then
    print "✓ xcodegen"
else
    print -u2 "✗ xcodegen is missing: brew install xcodegen"
    failed=1
fi
for tool in uv jq; do
    if command -v $tool >/dev/null; then
        print "✓ $tool"
    else
        print "! $tool is missing, which tools/ci-local.sh needs: brew install $tool"
    fi
done
(( failed == 0 )) || exit 1

config=App/Config/Local.xcconfig
bundle_id=com.${(L)team}.netzli
if [[ ! -f $config ]]; then
    if [[ -n $team ]]; then
        print -l "// Your own build settings (docs/development.md › Building). Not committed." \
            "DEVELOPMENT_TEAM = $team" "NETZLI_BUNDLE_ID = $bundle_id" > $config
        print "✓ $config, with your team and the bundle ID $bundle_id"
    else
        print -l "// Your own build settings (docs/development.md › Building). Not committed." \
            "// To run Netzli on an iPhone: tools/setup.sh <your team ID>, which adds your team and a bundle ID of yours:" \
            "// DEVELOPMENT_TEAM = ABCDE12345" "// NETZLI_BUNDLE_ID = com.abcde12345.netzli" > $config
        print "✓ $config, for the simulator: tools/setup.sh <team ID> to run Netzli on an iPhone."
    fi
elif [[ -z $team ]]; then
    print "✓ $config is there; it's left as it is."
else
    current=$(sed -n 's/^[[:space:]]*DEVELOPMENT_TEAM[[:space:]]*=[[:space:]]*\([A-Za-z0-9]*\).*/\1/p' $config | tail -1)
    if [[ $current == $team ]]; then
        print "✓ $config has your team already."
    elif [[ -n $current ]]; then
        print -u2 "✗ $config has the team $current. To use $team, change DEVELOPMENT_TEAM there, then run tools/setup.sh again."
        exit 1
    else
        print -l "DEVELOPMENT_TEAM = $team" >> $config
        if ! grep -q '^[[:space:]]*NETZLI_BUNDLE_ID[[:space:]]*=' $config; then
            print -l "NETZLI_BUNDLE_ID = $bundle_id" >> $config
        fi
        print "✓ $config: added your team, and the bundle ID $bundle_id unless it had one."
    fi
fi

xcodegen generate --quiet
print "✓ Netzli.xcodeproj\n\nNext: open Netzli.xcodeproj, run the Netzli scheme on a simulator, and tap Try the demo."
