#!/bin/zsh
# Runs the UI test with the real router (App/Tests/NetzliUITests/RouterTests.swift): onboarding in the simulator, then
# every tab. It only reads, and logs in once. Then the launch test (LaunchTests.swift) starts the app 6 times with the
# router saved, and logs in each time. Needs IB_PASSWORD, and IB_HOSTNAME if onboarding doesn't find the router by
# itself.
#
#   tools/router-ui-test.sh [device]     the kind of simulator, 'iPhone 17' by default, with the newest iOS installed
#
# The password reaches the app through a named pipe: never in an argument, the environment or a file, as Xcode keeps
# the environment in the test results and the simulator's log. The test runs in a simulator of its own, deleted
# afterwards with everything in it: the password the app saved in its keychain, and the router's data in the app's
# storage and in the simulator's log, where the test's queries leave what they saw, e.g. the password field's dots.
# The test results show the router's data too, so they're deleted.
set -euo pipefail
cd "${0:A:h}/.."

if [[ -z ${IB_PASSWORD:-} ]]; then
    print -u2 "Set IB_PASSWORD to the router's password."
    exit 1
fi
device=${1:-iPhone 17}

xcodegen generate --quiet
work=$(mktemp -d)
writer=
udid=
cleanup() {
    # Each step runs whatever the one before did: the writer is gone once the app has read the pipe.
    if [[ -n $writer ]]; then kill $writer 2>/dev/null || true; fi
    rm -rf "$work" || true
    if [[ -n $udid ]]; then
        xcrun simctl shutdown "$udid" >/dev/null 2>&1 || true
        xcrun simctl delete "$udid" >/dev/null 2>&1 || true
    fi
}
trap cleanup EXIT
trap 'exit 130' INT TERM

if ! udid=$(xcrun simctl create "Netzli router test" "$device" 2>"$work/log"); then
    print -u2 "Can't make a simulator of the kind “$device”: $(<"$work/log")"
    exit 1
fi

mkfifo -m 600 "$work/password"
# The writer waits until the app opens the pipe. print is built into zsh, so no process has the password in its
# arguments.
{ print -rn -- "$IB_PASSWORD" > "$work/password" } </dev/null >/dev/null 2>&1 &
writer=$!
result=0
env -u IB_PASSWORD TEST_RUNNER_NETZLI_PASSWORD_PIPE="$work/password" ${IB_HOSTNAME:+TEST_RUNNER_IB_HOSTNAME=$IB_HOSTNAME} \
    xcodebuild test -project Netzli.xcodeproj -scheme Netzli -destination "id=$udid" \
    -only-testing:NetzliUITests/RouterTests -resultBundlePath "$work/results.xcresult" >"$work/log" 2>&1 || result=$?
grep -E "error:|Test Case|\*\* TEST" "$work/log" || tail -20 "$work/log"
if (( result == 0 )); then
    # The app keeps the router onboarding saved: the launch test starts it as it is.
    xcodebuild test-without-building -project Netzli.xcodeproj -scheme Netzli -destination "id=$udid" \
        -only-testing:NetzliUITests/LaunchTests -resultBundlePath "$work/launch.xcresult" >"$work/log" 2>&1 || result=$?
    grep -E "error:|Test Case|\*\* TEST" "$work/log" || tail -20 "$work/log"
fi
exit $result
