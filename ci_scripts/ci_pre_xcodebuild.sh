#!/bin/zsh
# Xcode Cloud (02 › CI), before it builds the app for its tests: the checks that don't need the app, as in
# tools/ci-local.sh. A failure here fails the build.
set -euo pipefail
[[ ${CI_XCODEBUILD_ACTION:-} == build-for-testing ]] || exit 0
cd "$CI_PRIMARY_REPOSITORY_PATH"

print "Format"
find App Packages/InternetBoxKit/Sources Packages/InternetBoxKit/Tests -name '*.swift' -print0 |
    xargs -0 xcrun swift-format lint --strict

print "InternetBoxKit tests"
(cd Packages/InternetBoxKit && swift test -Xswiftc -warnings-as-errors)
