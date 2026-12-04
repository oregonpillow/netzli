#!/bin/zsh
# Xcode Cloud (02 › CI), once it has built the app for its tests: the checks that need that build, and the Release
# build, as in tools/ci-local.sh. A failure here fails the build.
set -euo pipefail
[[ ${CI_XCODEBUILD_ACTION:-} == build-for-testing && ${CI_XCODEBUILD_EXIT_CODE:-1} == 0 ]] || exit 0
cd "$CI_PRIMARY_REPOSITORY_PATH"

# xcodebuild doesn't update the string catalog as Xcode does: tools/sync-strings.sh does.
print "String catalog is up to date"
tools/sync-strings.sh "$CI_DERIVED_DATA_PATH"
git diff --exit-code App/Resources/Localizable.xcstrings

# What TestFlight and the App Store get: the tests build for debugging only.
print "Release build"
xcodebuild build -quiet -project Netzli.xcodeproj -scheme Netzli -configuration Release \
    -destination 'generic/platform=iOS' -derivedDataPath "${TMPDIR:-/tmp}/Release" CODE_SIGNING_ALLOWED=NO
