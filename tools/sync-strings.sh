#!/bin/zsh
# Updates the string catalogs with the strings in the code, as Xcode does when it builds: the app's,
# App/Resources/Localizable.xcstrings, InternetBoxKit's, for its messages, and DemoRouter's, for the demo's device
# names. xcodebuild leaves the catalogs alone, but writes the .stringsdata files that list the strings.
#
#   tools/sync-strings.sh                   builds the app for the simulator first, into build/DerivedData
#   tools/sync-strings.sh <DerivedData>     uses an existing build, e.g. CI's
#
# New strings need German, French and Italian too: tools/check-strings.py lists what's missing.
set -euo pipefail
cd "${0:A:h}/.."

derived=${1:-build/DerivedData}
if (( $# == 0 )); then
    xcodebuild build -quiet -project Netzli.xcodeproj -scheme Netzli \
        -destination 'generic/platform=iOS Simulator' -derivedDataPath "$derived"
fi
intermediates=$derived/Build/Intermediates.noindex

# The catalog, the folder to look in, and a pattern for the target's folder in it.
sync() {
    local files=("${(@f)$(find -E "$2" -regex ".*/$3/Objects-normal/.*\.stringsdata" 2>/dev/null)}")
    if [[ -z ${files[1]:-} ]]; then
        print -u2 "No .stringsdata files in $2: build the app first."
        exit 1
    fi
    local args=()
    for file in $files; do args+=(--stringsdata "$file"); done
    xcrun xcstringstool sync $1 $args
}
sync App/Resources/Localizable.xcstrings "$intermediates/Netzli.build" 'Netzli\.build'
sync Packages/InternetBoxKit/Sources/InternetBoxKit/Resources/Localizable.xcstrings \
    "$intermediates/InternetBoxKit.build" 'InternetBoxKit(-t)?\.build'
sync Packages/InternetBoxKit/Sources/DemoRouter/Resources/Localizable.xcstrings \
    "$intermediates/InternetBoxKit.build" 'DemoRouter(-t)?\.build'
