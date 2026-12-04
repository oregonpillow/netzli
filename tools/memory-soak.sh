#!/bin/zsh
# Leaves Live open in the demo on a simulator and prints the app's memory (its footprint, as iOS counts it) once a
# minute (07 › P5.3). Live's series keep 30 minutes (04 › Buffers): a run should be longer, so they fill. It should
# stay flat after the first minutes: the series are small, and nothing else should grow.
#
#   tools/memory-soak.sh <simulator id> [minutes] [launch options…]
#
# The app must be installed on the simulator, e.g. by a build for it. Minutes are 40 by default. Further launch
# options go to the app, e.g. `-tab devices`; the default is `-tab live`.
set -euo pipefail

if (( $# < 1 )); then
    print -u2 "usage: $0 <simulator id> [minutes] [launch options…]"
    exit 2
fi
simulator=$1
minutes=${2:-40}
shift $(( $# < 2 ? $# : 2 ))
options=("$@")
(( ${#options} )) || options=(-tab live)

xcrun simctl boot "$simulator" 2>/dev/null || true
launched=$(xcrun simctl launch --terminate-running-process "$simulator" io.github.oregonpillow.netzli \
    -reset -demo "${options[@]}")
pid=${launched##* }

print "minute  footprint"
for minute in {1..$minutes}; do
    sleep 60
    if ! kill -0 "$pid" 2>/dev/null; then
        print -u2 "The app stopped after $minute minutes."
        exit 1
    fi
    footprint=$(footprint -p "$pid" 2>/dev/null | sed -n 's/.*Footprint: \([0-9.]* [KMG]*B\).*/\1/p' | head -1)
    printf "%6d  %s\n" "$minute" "$footprint"
done
xcrun simctl terminate "$simulator" io.github.oregonpillow.netzli
