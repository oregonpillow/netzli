#!/bin/zsh
# Makes the App Store's screenshots (02 › Release): the UI test AppStoreScreenshots, in the demo without its banner,
# with a tidy status bar (9:41, full battery), in light mode, in English, German, French and Italian. They're saved in
# build/app-store/<simulator>/<language>/ as "1 Home.png" and so on, in the store's order, for App Store Connect. It
# takes about 3 minutes per simulator and language.
#
#   tools/app-store-screenshots.sh                     the three App Store Connect asks for: iPhone 18 Pro (6.3-inch
#                                                      display, the size it requires), iPhone Duo (its outer display)
#                                                      and iPad Pro 13-inch (M5)
#   tools/app-store-screenshots.sh "iPhone Duo" ...    some simulators, by name
#
# Needs XcodeGen and jq. A simulator that wasn't running is shut down again after, as each one keeps a few cores busy.
set -euo pipefail
repo=${0:A:h:h}
cd "$repo"

for tool in xcodebuild xcodegen jq; do
    if ! command -v $tool >/dev/null; then
        print -u2 "$tool is missing (docs/development.md › Building)."
        exit 1
    fi
done
for variable in ${(k)parameters[(I)IB_*]}; do unset $variable; done

simulators=("$@")
(( $# )) || simulators=("iPhone 18 Pro" "iPhone Duo" "iPad Pro 13-inch (M5)")
work=$(mktemp -d "${${TMPDIR:-/tmp}%/}/netzli-screenshots.XXXXXX")
udid=
booted=()
failed=0
cleanup() {
    if [[ -n $udid ]]; then xcrun simctl status_bar $udid clear 2>/dev/null || true; fi
    for id in $booted; do xcrun simctl shutdown $id 2>/dev/null || true; done
    if (( failed )); then
        print -u2 "The log and the test results are in $work. Delete it when you're done with them."
    else
        rm -rf "$work"
    fi
}
trap cleanup EXIT

xcodegen generate --quiet
bundle=$(xcodebuild -showBuildSettings -quiet -project Netzli.xcodeproj -target Netzli -json 2>/dev/null |
    jq -r '.[0].buildSettings.PRODUCT_BUNDLE_IDENTIFIER')
for name in $simulators; do
    # The newest iOS that has a simulator of that name.
    udid=$(xcrun simctl list devices available -j | jq -r --arg name "$name" '
        [.devices | to_entries[] | select(.key | contains(".iOS-")) | .value[] | select(.name == $name) | .udid] | last // empty')
    if [[ -z $udid ]]; then
        print -u2 "There's no simulator called $name (xcrun simctl list devices)."
        exit 1
    fi
    print "$name…"
    if xcrun simctl boot $udid 2>/dev/null; then booted+=($udid); fi
    xcrun simctl bootstatus $udid -b >/dev/null
    xcrun simctl ui $udid appearance light
    xcrun simctl status_bar $udid override --time 9:41 --dataNetwork wifi --wifiMode active --wifiBars 3 \
        --cellularMode active --cellularBars 4 --operatorName "" --batteryState discharging --batteryLevel 100
    # A new install: the iPad keeps an app's windows, and would show one left from before as "1 Hidden Window".
    xcrun simctl uninstall $udid "$bundle" 2>/dev/null || true

    rm -rf "build/app-store/$name"
    for language in en de fr it; do
        results=$work/$udid-$language.xcresult
        if ! TEST_RUNNER_NETZLI_APP_STORE=1 TEST_RUNNER_NETZLI_LANGUAGE=$language xcodebuild test -quiet \
            -project Netzli.xcodeproj -scheme Netzli -destination "platform=iOS Simulator,id=$udid" \
            -derivedDataPath "$work/DerivedData" -resultBundlePath "$results" \
            -only-testing:NetzliUITests/AppStoreScreenshots >"$work/test.log" 2>&1; then
            failed=1
            grep -E "error:|failed" "$work/test.log" | cut -c1-300 | tail -20 || true
            print -u2 "The screenshots' test failed in $language."
            exit 1
        fi

        attachments=$work/$udid-$language
        xcrun xcresulttool export attachments --path "$results" --output-path "$attachments" >/dev/null
        out=build/app-store/$name/$language
        mkdir -p "$out"
        # The attachments' names are "1 Home" and so on, which the export makes "1 Home_0_<UUID>.png".
        jq -r '.[].attachments[] | [.exportedFileName, .suggestedHumanReadableName] | @tsv' \
            "$attachments/manifest.json" | while IFS=$'\t' read -r file title; do
            cp "$attachments/$file" "$out/${title%%_*}.png"
        done
        print "  $(ls "$out" | wc -l | tr -d ' ') screenshots in $out, $(sips -g pixelWidth -g pixelHeight \
            "$out/1 Home.png" | awk '/pixelWidth/ { w = $2 } /pixelHeight/ { h = $2 } END { print w " × " h }') pixels"
    done
done
