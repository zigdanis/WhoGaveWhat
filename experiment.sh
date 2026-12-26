#!/bin/zsh
# Temporary measurement, never merged: where the CI minutes of the unit suite go.
zmodload zsh/datetime
W=$RUNNER_TEMP/exp; mkdir -p $W
say() { print -r -- "### $*"; }
timed() { local name=$1; shift; local t=$EPOCHREALTIME; "$@" > $W/$name.log 2>&1; local rc=$?; say "$name rc=$rc $(printf %.0f $((EPOCHREALTIME-t))) s"; }
build() { timed $1 xcodebuild build-for-testing -project WhoGaveWhat.xcodeproj -scheme WhoGaveWhat -destination 'generic/platform=iOS Simulator' \
  ARCHS=arm64 -derivedDataPath $W/$1 CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=- ENABLE_ONLY_ACTIVE_RESOURCES=NO -showBuildTimingSummary ${@:2}
  sed -n '/Build Timing Summary/,/^\*\* /p' $W/$1.log | grep -v '^$' | head -8; }
newsim() { xcrun simctl create "$1" "iPhone Duo" "iOS 27.1"; }
suite() { local name=$1 sim=$2; shift 2; timed $name xcodebuild test-without-building "$@" -destination "platform=iOS Simulator,id=$sim" \
  -parallel-testing-enabled NO -resultBundlePath $W/$name.xcresult -collect-test-diagnostics never -only-testing:WhoGaveWhatTests
  grep -E "Test run with|All tests' started" $W/$name.log; grep -m1 -E '^20.* WhoGaveWhat\[' $W/$name.log | cut -c1-60; date '+%H:%M:%S now'; }
sample() { say "cpu $1"; top -l 2 -n 12 -o cpu -stats command,cpu,time | tail -13; uptime; }
sysctl -n hw.ncpu hw.memsize; xcrun simctl list devices available | grep -A12 'iOS 27'
build plain COMPILER_INDEX_STORE_ENABLE=NO
build wmo COMPILER_INDEX_STORE_ENABLE=NO SWIFT_COMPILATION_MODE=wholemodule
P=(-project WhoGaveWhat.xcodeproj -scheme WhoGaveWhat -derivedDataPath $W/plain)
X=(-xctestrun $W/plain/Build/Products/*.xctestrun)
A=$(newsim A); timed boot-A xcrun simctl boot $A; (sleep 25; sample boot-A) & timed status-A xcrun simctl bootstatus $A -b; tail -4 $W/status-A.log; wait
sample before-A-suite; (sleep 60; sample A-suite) & suite A-project $A $P; wait
suite A-warm-xctestrun $A $X
xcrun simctl shutdown $A
B=$(newsim B); timed boot-B xcrun simctl boot $B; suite B-nowait-xctestrun $B $X
xcrun simctl shutdown $B
C=$(newsim C); timed boot-C xcrun simctl boot $C; timed status-C xcrun simctl bootstatus $C -b; suite C-xctestrun $C $X
xcrun simctl shutdown $C
