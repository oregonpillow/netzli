#!/bin/zsh
# Xcode Cloud (02 › CI), after it clones the repository: Netzli.xcodeproj isn't committed, so make it from project.yml,
# as on a Mac (README › Building). Warnings are errors, as in tools/ci-local.sh: Local.xcconfig, which isn't committed,
# sets that here.
set -euo pipefail
cd "$CI_PRIMARY_REPOSITORY_PATH"

if ! command -v xcodegen >/dev/null; then
    export HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_INSTALL_CLEANUP=1
    # Homebrew's downloads sometimes fail on Xcode Cloud: once more.
    brew install xcodegen || brew install xcodegen
fi
print "SWIFT_TREAT_WARNINGS_AS_ERRORS = YES" > App/Config/Local.xcconfig
xcodegen generate
