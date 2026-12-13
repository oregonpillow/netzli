#!/bin/zsh
# Uploads a build of main to App Store Connect, for TestFlight (02 › Release): a Release archive, signed in Apple's
# cloud, then sent with Xcode's upload. Its build number is the number of commits on main, so
# `git rev-list --reverse main | sed -n <build>p` finds its commit again. It takes about 5 minutes, then App Store Connect
# processes the build for another 10 to 30, and e-mails when it's ready in TestFlight.
#
#   tools/testflight.sh                           archive and upload
#   tools/testflight.sh --check                   archive and export, without uploading: to try the signing
#   tools/testflight.sh --store-key <file> <issuer ID>
#                                                 keeps an App Store Connect API key in the login keychain, and deletes
#                                                 the file
#
# It signs in to App Store Connect with the API key in the login keychain (02 › Release, *App Store Connect API key*),
# without one with the Apple Account in Xcode › Settings › Accounts. The key is written to a file only while xcodebuild
# runs, in a folder of its own that's deleted after; Xcode's upload logs, which hold what it signed in with, too.
#
# Needs XcodeGen, DEVELOPMENT_TEAM in App/Config/Local.xcconfig (docs/development.md › Building), the key or the
# account, and main checked out, clean and pushed, after tools/ci-local.sh passed on it. The archive stays in
# build/testflight/, for crash reports' symbols.
set -euo pipefail
repo=${0:A:h:h}
cd "$repo"

key_service=netzli-app-store-connect-key

# An API key from App Store Connect › Users and Access › Integrations › Team Keys, with the Admin role, which signing
# in the cloud needs. Its file, AuthKey_<key ID>.p8, can be downloaded only once: it goes into the keychain, as base 64
# on one line, through security's standard input rather than its arguments, which other processes can see.
store_key() {
    local file=$1 issuer=$2
    local key_id=${${file:t:r}#AuthKey_}
    if [[ ! -f $file || $file:t != AuthKey_*.p8 ]] || ! grep -q "BEGIN PRIVATE KEY" $file; then
        print -u2 "$file isn't an App Store Connect API key (AuthKey_<key ID>.p8)."
        exit 1
    fi
    if [[ ! $issuer =~ '^[0-9a-f-]{36}$' ]]; then
        print -u2 "$issuer isn't an issuer ID: App Store Connect shows it above the keys."
        exit 1
    fi
    print "add-generic-password -U -a $key_id -s $key_service -l Netzli-App-Store-Connect-API-key -j issuer:$issuer" \
        "-T /usr/bin/security -w $(base64 -i $file | tr -d '\n')" | security -i >/dev/null
    if [[ "$(security find-generic-password -s $key_service -a $key_id -w | base64 -d | shasum -a 256)" != \
        "$(shasum -a 256 <$file)" ]]; then
        print -u2 "The keychain's copy isn't the same as the file: the file stays."
        exit 1
    fi
    rm $file
    print "Key $key_id is in the login keychain, and $file is deleted."
}

upload=1
case ${1:-} in
    --check) upload=0 ;;
    --store-key) (( $# == 3 )) || { print -u2 "Usage: tools/testflight.sh --store-key <file> <issuer ID>"; exit 2; }
        store_key $2 $3; exit ;;
    "") ;;
    *) print -u2 "Usage: tools/testflight.sh [--check | --store-key <file> <issuer ID>]"; exit 2 ;;
esac

for tool in xcodebuild xcodegen; do
    if ! command -v $tool >/dev/null; then
        print -u2 "$tool is missing (docs/development.md › Building)."
        exit 1
    fi
done
team=$(sed -n 's/^[[:space:]]*DEVELOPMENT_TEAM[[:space:]]*=[[:space:]]*\([A-Z0-9]*\).*/\1/p' App/Config/Local.xcconfig 2>/dev/null | head -1)
if [[ -z $team ]]; then
    print -u2 "DEVELOPMENT_TEAM isn't set in App/Config/Local.xcconfig (docs/development.md › Building)."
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

# The API key, if the keychain has one, for this run only. After, Xcode's upload logs go too: they hold what it signed in
# with. It writes them in the user's temporary folder, whatever TMPDIR says, and names them in the export's log.
private=$(mktemp -d)
cleanup() {
    local logs
    rm -rf $private
    [[ -n ${out:-} && -f $out/export.log ]] || return 0
    sed -n 's/.*Created bundle at path "\(.*\.xcdistributionlogs\)".*/\1/p' $out/export.log | while read -r logs; do
        rm -rf $logs
    done
}
trap cleanup EXIT
trap 'exit 130' INT TERM
signin=()
key_id=$(security find-generic-password -s $key_service 2>/dev/null | sed -n 's/^ *"acct"<blob>="\(.*\)"$/\1/p')
if [[ -n $key_id ]]; then
    issuer=$(security find-generic-password -s $key_service -a $key_id | sed -n 's/^ *"icmt"<blob>="issuer:\(.*\)"$/\1/p')
    (umask 077 && security find-generic-password -s $key_service -a $key_id -w | base64 -d >$private/AuthKey_$key_id.p8)
    signin=(-authenticationKeyPath $private/AuthKey_$key_id.p8 -authenticationKeyID $key_id
        -authenticationKeyIssuerID $issuer)
else
    print "No App Store Connect API key in the keychain: with the account in Xcode › Settings › Accounts."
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
    -destination 'generic/platform=iOS' -archivePath $out/Netzli.xcarchive -allowProvisioningUpdates $signin \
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
    -exportOptionsPlist $export_options -exportPath $out/export -allowProvisioningUpdates $signin \
    >$out/export.log 2>&1 || {
    grep -A1 "^error:" $out/export.log | sed 's/^/  /' >&2 || true
    print -u2 "It failed: $out/export.log"
    exit 1
}
if (( upload )); then
    print "Uploaded. App Store Connect e-mails once it has processed it; then it's in TestFlight as $version ($build)."
else
    print "Signed and exported to $out/export, not uploaded."
fi
