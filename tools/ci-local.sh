#!/bin/zsh
# Runs what CI runs (.github/workflows/ci.yml), all its jobs, on this Mac rather than on GitHub's macOS runner, which is
# too small for the app's UI tests (02 › CI). It tests a clean copy of a commit, as CI does, so a file that isn't
# committed fails here too.
#
#   tools/ci-local.sh                     the current commit
#   tools/ci-local.sh <commit>            another one, e.g. a branch
#   tools/ci-local.sh --new-simulator     on new simulators, deleted after, rather than the ones in use: no files,
#                                         settings or permissions from earlier runs, e.g. before a release (02 › Release)
#
# Needs the Xcode and the simulators that ci.yml names (it reads them from there), XcodeGen, uv and jq. Like CI, it runs
# without the router or any secret: it unsets the IB_ variables. It takes about 30 minutes. The summary at the end
# goes into the pull request; the logs, and the test results if the app's tests fail, are kept only if a step fails.
set -euo pipefail
repo=${0:A:h:h}
cd "$repo"
new_simulator=0
if [[ ${1:-} == --new-simulator ]]; then
    new_simulator=1
    shift
fi

for tool in git xcodebuild xcodegen uv jq; do
    if ! command -v $tool >/dev/null; then
        print -u2 "$tool is missing (docs/development.md › Building)."
        exit 1
    fi
done

workflow=.github/workflows/ci.yml
xcode_app=$(grep -o 'Xcode_[0-9.]*\.app' $workflow | head -1)
destination=$(grep -o "platform=iOS Simulator,name=iPhone[^']*" $workflow | head -1)
ipad_destination=$(grep -o "platform=iOS Simulator,name=iPad[^']*" $workflow | head -1)
if [[ -z $xcode_app || -z $destination || -z $ipad_destination ]]; then
    print -u2 "Can't find Xcode's version or the simulators in $workflow."
    exit 1
fi
xcode_version=${${xcode_app#Xcode_}%.app}
if [[ $(xcodebuild -version | head -1) != "Xcode $xcode_version" ]]; then
    print -u2 "CI uses Xcode $xcode_version, and this is $(xcodebuild -version | head -1): select it with xcode-select, or" \
        "set DEVELOPER_DIR to it."
    exit 1
fi

commit=$(git rev-parse --verify "${1:-HEAD}^{commit}")
if [[ -z ${1:-} && -n $(git status --porcelain) ]]; then
    print "Uncommitted changes aren't tested, only the commit $(git rev-parse --short HEAD)."
fi
for variable in ${(k)parameters[(I)IB_*]}; do unset $variable; done

work=$(mktemp -d "${${TMPDIR:-/tmp}%/}/netzli-ci.XXXXXX")
logs=$work/logs
mkdir "$logs"
failed=0
simulator=${${destination#platform=iOS Simulator,name=}/,OS=/ with iOS }
ipad=${${ipad_destination#platform=iOS Simulator,name=}%%,*}
new_udids=()
cleanup() {
    for udid in $new_udids; do
        xcrun simctl shutdown "$udid" 2>/dev/null || true
        xcrun simctl delete "$udid"
    done
    if (( failed )); then
        print "The logs are in $logs. Delete $work when you're done with them."
    else
        rm -rf "$work"
    fi
}
trap cleanup EXIT
trap 'failed=1; exit 130' INT TERM

if (( new_simulator )); then
    device=${${destination#*name=}%%,*}
    os=${destination##*OS=}
    new_udids+=($(xcrun simctl create "Netzli CI" "$device" "com.apple.CoreSimulator.SimRuntime.iOS-${os//./-}"))
    destination="platform=iOS Simulator,id=${new_udids[1]}"
    simulator+=" (a new one)"
    new_udids+=($(xcrun simctl create "Netzli CI iPad" "$ipad" "com.apple.CoreSimulator.SimRuntime.iOS-${os//./-}"))
    ipad_destination="platform=iOS Simulator,id=${new_udids[2]}"
    ipad+=" (a new one)"
fi

summary=()
job_failed=0
minutes() {
    local seconds=$(( SECONDS - $1 ))
    if (( seconds >= 60 )); then print -n "$(( seconds / 60 )) min "; fi
    print -n "$(( seconds % 60 )) s"
}
# step <name> <command...>: runs it unless an earlier step of the same job failed, as in CI. A step's commands are
# chained with &&, as set -e doesn't stop a function that runs as an if's condition.
step() {
    local name=$1 log="$logs/$(( ${#summary} + 1 )) $1.log" start=$SECONDS
    shift
    if (( job_failed )); then
        summary+=("  skipped  $name")
        return
    fi
    print "$name…"
    if "$@" >"$log" 2>&1; then
        summary+=("  passed   $name ($(minutes $start))")
    else
        summary+=("  FAILED   $name")
        job_failed=1
        failed=1
        tail -30 "$log"
    fi
}

netzli=$work/netzli
pyinternetbox=$work/pyinternetbox
git clone --quiet --no-checkout "$repo" "$netzli"
git -C "$netzli" checkout --quiet --detach "$commit"

# Generated files are up to date: first, as it's quick, and as its scripts write into the copy, which is reset after.
pyinternetbox_commit=$(jq -r .pyinternetbox "$netzli/Fixtures/golden-requests.json")
clone_pyinternetbox() {
    local source=https://github.com/oregonpillow/pyinternetbox.git
    # The checkout next to this one, if it has the commit, as it's faster. Its uncommitted files don't come along.
    if git -C "$repo/../pyinternetbox" cat-file -e "$pyinternetbox_commit^{commit}" 2>/dev/null; then
        source=$repo/../pyinternetbox
    fi
    git clone --quiet --no-checkout "$source" "$pyinternetbox" &&
        git -C "$pyinternetbox" checkout --quiet --detach "$pyinternetbox_commit" &&
        (cd "$pyinternetbox" && uv sync --locked)
}
generate() {
    (cd "$pyinternetbox" &&
        uv run python ../netzli/tools/gen_feature_catalog.py ../netzli/docs/05-feature-catalog.md &&
        uv run python ../netzli/tools/export_golden_requests.py &&
        uv run python ../netzli/tools/anonymize.py --write-sample) || return 1
    if [[ -n $(git -C "$netzli" status --porcelain) ]]; then
        git -C "$netzli" status --short
        git -C "$netzli" diff
        print "Generated files are out of date. Run the scripts in tools/ (docs/development.md › Building) and commit what they write."
        return 1
    fi
}
step "Set up pyinternetbox" clone_pyinternetbox
step "Check the tools' code" eval '(cd "$pyinternetbox" && uv run ruff check --line-length 140 ../netzli/tools &&
    uv run ruff format --check --line-length 140 ../netzli/tools)'
step "Triage's tests" eval '(cd "$netzli" && python3 tools/test_triage.py)'
step "Generated files are up to date" generate
git -C "$netzli" reset --quiet --hard
git -C "$netzli" clean --quiet -fdx

# The website builds, with the version of Zensical that ci.yml has.
job_failed=0
zensical=$(grep -o 'zensical==[0-9.]*' $workflow | head -1)
step "The website builds" eval '(cd "$netzli" && uvx --from $zensical zensical build --clean --strict)'

# Build and test.
job_failed=0
cd "$netzli"
step "Format" eval "find App Packages/InternetBoxKit/Sources Packages/InternetBoxKit/Tests -name '*.swift' -print0 |
    xargs -0 xcrun swift-format lint --strict"
step "Translations are complete" python3 tools/check-strings.py
step "InternetBoxKit tests" eval '(cd Packages/InternetBoxKit && swift test -Xswiftc -warnings-as-errors)'
step "Generate the Xcode project" xcodegen generate
# On two copies of the simulator at once, each with whole test classes, which nearly halves the UI tests' time. Not
# more: a third gains less, and puts more load on tests that look for something brief, e.g. "Copied" (owner).
# The backup test runs after, alone on the simulator itself: on a copy, the system's file picker shows the backup it
# saved, but gives the app no file when it's tapped.
backup_test=NetzliUITests/MoreTests/testBackups
step "App tests (unit, and UI in demo mode)" xcodebuild test -quiet -project Netzli.xcodeproj -scheme Netzli \
    -destination "$destination" -derivedDataPath build/DerivedData -resultBundlePath build/Netzli.xcresult \
    -parallel-testing-enabled YES -parallel-testing-worker-count 2 -skip-testing:$backup_test \
    SWIFT_TREAT_WARNINGS_AS_ERRORS=YES
step "The backup test, on the simulator itself" xcodebuild test-without-building -quiet -project Netzli.xcodeproj \
    -scheme Netzli -destination "$destination" -derivedDataPath build/DerivedData \
    -resultBundlePath build/Backups.xcresult -only-testing:$backup_test
# The iPad's own tests (07 › P8.1): the other UI tests run on the iPhone, and these skip there.
step "iPad tests, in demo mode" xcodebuild test-without-building -quiet -project Netzli.xcodeproj -scheme Netzli \
    -destination "$ipad_destination" -derivedDataPath build/DerivedData -resultBundlePath build/IPad.xcresult \
    -only-testing:NetzliUITests/IPadTests
# What TestFlight and the App Store get: the tests build for debugging only.
step "Release build" xcodebuild build -quiet -project Netzli.xcodeproj -scheme Netzli -configuration Release \
    -destination 'generic/platform=iOS' -derivedDataPath build/Release CODE_SIGNING_ALLOWED=NO \
    SWIFT_TREAT_WARNINGS_AS_ERRORS=YES
step "String catalogs are up to date" eval 'tools/sync-strings.sh build/DerivedData &&
    git diff --exit-code App/Resources/Localizable.xcstrings Packages/InternetBoxKit/Sources/InternetBoxKit/Resources'

counts=()
kit_log=("$logs"/*"InternetBoxKit tests.log"(N))
if [[ -n ${kit_log[1]:-} ]]; then
    # Swift Testing's runs; XCTest's report no tests, as the package has none.
    runs=(${(f)"$(grep -oE 'Test run with [0-9]+ tests?' "${kit_log[1]}" | grep -oE '[0-9]+')"})
    counts+=("  InternetBoxKit: ${(j: + :)runs} tests")
fi
triage_log=("$logs"/*"Triage's tests.log"(N))
if [[ -n ${triage_log[1]:-} ]]; then
    counts+=("  Triage: $(grep -oE '^Ran [0-9]+' "${triage_log[1]}" | grep -oE '[0-9]+') tests")
fi
results=(build/Netzli.xcresult(N) build/Backups.xcresult(N) build/IPad.xcresult(N))
if (( ${#results} )); then
    counts+=("  App: $(for result in $results; do xcrun xcresulttool get test-results summary --path $result; done |
        jq -rs 'def total(f): map(f) | add;
            "\(total(.passedTests)) passed, \(total(.failedTests)) failed, \(total(.skippedTests)) skipped"')")
    if (( failed )); then mv $results "$logs/"; fi
fi

print
print "CI on this Mac: $(git -C "$repo" rev-parse --short "$commit"), Xcode $xcode_version" \
    "($(xcodebuild -version | sed -n 's/^Build version //p')), $simulator, and $ipad"
print -l -- $summary
print -l -- $counts
if (( failed )); then
    print "Failed after $(minutes 0)."
    exit 1
fi
print "All passed in $(minutes 0)."
