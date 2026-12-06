#!/bin/zsh
# Uploads a build of main to App Store Connect, for TestFlight (02 › Release): a Release archive, signed by Xcode with
# the account it's signed in to, then sent with Xcode's upload. Its build number is the number of commits on main, so
# `git rev-list --reverse main | sed -n <build>p` finds its commit again. It takes about 5 minutes, then App Store Connect
# processes the build for another 10 to 30, and e-mails when it's ready in TestFlight.
#
#   tools/testflight.sh            archive and upload
#   tools/testflight.sh --check    archive and export, without uploading: to try the signing
#
# Needs XcodeGen, DEVELOPMENT_TEAM in App/Config/Local.xcconfig (README › Building), the owner's Apple Account in
# Xcode › Settings › Accounts, with App Store Connect access for that team, and main checked out, clean and pushed,
# after tools/ci-local.sh passed on it. The archive stays in build/testflight/, for crash reports' symbols.
set -euo pipefail
repo=${0:A:h:h}
cd "$repo"

upload=1
case ${1:-} in
    --check) upload=0 ;;
    "") ;;
    *) print -u2 "Usage: tools/testflight.sh [--check]"; exit 2 ;;
esac

for tool in xcodebuild xcodegen; do
    if ! command -v $tool >/dev/null; then
        print -u2 "$tool is missing (README › Building)."
        exit 1
    fi
done
team=$(sed -n 's/^[[:space:]]*DEVELOPMENT_TEAM[[:space:]]*=[[:space:]]*\([A-Z0-9]*\).*/\1/p' App/Config/Local.xcconfig 2>/dev/null | head -1)
if [[ -z $team ]]; then
    print -u2 "DEVELOPMENT_TEAM isn't set in App/Config/Local.xcconfig (README › Building)."
    exit 1
fi
if [[ $(git branch --show-current) != main ]]; then
    print -u2 "Check out main first: TestFlight gets what was merged."
    exit 1
fi
if [[ -n $(git status --porcelain) ]]; then
    print -u2 "main has changes that aren't committed."
    exit 1
fi
git fetch -q origin main
if [[ $(git rev-parse HEAD) != $(git rev-parse origin/main) ]]; then
    print -u2 "main isn't the same as on GitHub: pull or push first."
    exit 1
fi

build=$(git rev-list --count HEAD)
commit=$(git rev-parse --short HEAD)
xcodegen generate --quiet
version=$(xcodebuild -showBuildSettings -project Netzli.xcodeproj -scheme Netzli -configuration Release 2>/dev/null |
    sed -n 's/^[[:space:]]*MARKETING_VERSION = //p' | head -1)
out=build/testflight/$version-$build
rm -rf $out
mkdir -p $out
print "Netzli $version ($build), commit $commit"

print "Archive…"
xcodebuild archive -quiet -project Netzli.xcodeproj -scheme Netzli -configuration Release \
    -destination 'generic/platform=iOS' -archivePath $out/Netzli.xcarchive -allowProvisioningUpdates \
    CURRENT_PROJECT_VERSION=$build >$out/archive.log 2>&1 || {
    print -u2 "The archive failed: $out/archive.log"
    exit 1
}

destination=export
(( upload )) && destination=upload
export_options=$out/ExportOptions.plist
plutil -create xml1 $export_options
plutil -insert method -string app-store-connect $export_options
plutil -insert destination -string $destination $export_options
plutil -insert teamID -string $team $export_options
plutil -insert signingStyle -string automatic $export_options
plutil -insert uploadSymbols -bool YES $export_options
plutil -insert manageAppVersionAndBuildNumber -bool NO $export_options

if (( upload )); then print "Upload…"; else print "Export, without uploading…"; fi
# Only Apple's tools: /usr/bin/rsync, which packs the app, starts another rsync, and Homebrew's doesn't understand it.
PATH=/usr/bin:/bin:/usr/sbin:/sbin xcodebuild -exportArchive -archivePath $out/Netzli.xcarchive \
    -exportOptionsPlist $export_options -exportPath $out/export -allowProvisioningUpdates >$out/export.log 2>&1 || {
    grep -A1 "^error:" $out/export.log | sed 's/^/  /' >&2 || true
    print -u2 "It failed: $out/export.log"
    exit 1
}
if (( upload )); then
    print "Uploaded. App Store Connect e-mails once it has processed it; then it's in TestFlight as $version ($build)."
else
    print "Signed and exported to $out/export, not uploaded."
fi
