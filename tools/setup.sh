#!/bin/zsh
# Sets up a clone of Netzli to build and test it (CONTRIBUTING.md, 02 › Issues and contributions): checks Xcode's
# version, as CI has it, XcodeGen and uv; writes App/Config/Local.xcconfig if it's missing; and generates the Xcode
# project. It asks for nothing else: no router, no password, no account.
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

failed=0
want=$(sed -n 's/.*Xcode_\([0-9.]*\)\.app.*/\1/p' .github/workflows/ci.yml | head -1)
have=$(xcodebuild -version 2>/dev/null | awk '/^Xcode/ { print $2 }' || true)
if [[ -z $have ]]; then
    print -u2 "✗ Xcode: none selected. Install Xcode $want from the App Store, then: sudo xcode-select -s /Applications/Xcode.app"
    failed=1
elif [[ $have != $want ]]; then
    print "! Xcode $have is selected; CI uses Xcode $want. It may build, with warnings or errors CI doesn't have."
else
    print "✓ Xcode $have"
fi
for tool in xcodegen uv jq; do
    if command -v $tool >/dev/null; then
        print "✓ $tool"
    elif [[ $tool == jq ]]; then
        print "! jq is missing, which tools/ci-local.sh needs: brew install jq"
    else
        print -u2 "✗ $tool is missing: brew install $tool"
        failed=1
    fi
done
(( failed == 0 )) || exit 1

config=App/Config/Local.xcconfig
if [[ -f $config ]]; then
    print "✓ $config is there; it's left as it is."
elif [[ -n $team ]]; then
    cat > $config <<EOF
// Your own build settings (docs/development.md › Building). Not committed.
DEVELOPMENT_TEAM = $team
NETZLI_BUNDLE_ID = netzli.${(L)team}.app
EOF
    print "✓ $config, with your team and the bundle ID netzli.${(L)team}.app"
else
    cat > $config <<'EOF'
// Your own build settings (docs/development.md › Building). Not committed.
// To run Netzli on an iPhone, your team's ID and a bundle ID of yours, then xcodegen generate:
// DEVELOPMENT_TEAM = ABCDE12345
// NETZLI_BUNDLE_ID = com.yourname.netzli
EOF
    print "✓ $config, for the simulator: tools/setup.sh <team ID> to run Netzli on an iPhone."
fi

xcodegen generate --quiet
print "✓ Netzli.xcodeproj\n\nNext: open Netzli.xcodeproj, run the Netzli scheme on a simulator, and tap Try the demo."
