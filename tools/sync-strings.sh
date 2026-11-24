#!/bin/zsh
# Updates App/Resources/Localizable.xcstrings with the strings in the app's code, as Xcode does when it builds.
# xcodebuild leaves the catalog alone, but writes the .stringsdata files that list the strings.
#
#   tools/sync-strings.sh                   builds the app for the simulator first, into build/DerivedData
#   tools/sync-strings.sh <DerivedData>     uses an existing build, e.g. CI's
set -euo pipefail
cd "${0:A:h}/.."

derived=${1:-build/DerivedData}
if (( $# == 0 )); then
    xcodebuild build -quiet -project Netzli.xcodeproj -scheme Netzli \
        -destination 'generic/platform=iOS Simulator' -derivedDataPath "$derived"
fi

files=("${(@f)$(find "$derived/Build/Intermediates.noindex/Netzli.build" -path '*/Netzli.build/Objects-normal/*' \
    -name '*.stringsdata')}")
if [[ -z ${files[1]:-} ]]; then
    print -u2 "No .stringsdata files in $derived: build the app first."
    exit 1
fi
args=()
for file in $files; do args+=(--stringsdata "$file"); done
xcrun xcstringstool sync App/Resources/Localizable.xcstrings $args
