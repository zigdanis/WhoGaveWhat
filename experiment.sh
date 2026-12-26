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
sample() { say "top $1"; ps -Axo cputime,rss,comm | sort -rn | head -${2:-14} | awk '{n=split($0,a,"/"); print $1, int($2/1024) "MB", a[n]}'; sysctl -n vm.swapusage; uptime; }
sysctl -n hw.ncpu hw.memsize
build plain COMPILER_INDEX_STORE_ENABLE=NO
X=(-xctestrun $W/plain/Build/Products/*.xctestrun)
D=(); for j in $(<optional-daemons.txt); do D+=(--disabledJob=com.apple.$j); done
say "disabled ${#D}"
A=$(newsim A); timed boot-A-lean xcrun simctl boot $A $D; timed status-A xcrun simctl bootstatus $A -b; sample A-lean 25
suite A-lean $A $X; sample A-after 25
suite A-lean-again $A $X
xcrun simctl shutdown $A; sleep 5
B=$(newsim B); timed boot-B-lean xcrun simctl boot $B $D; suite B-lean-nowait $B $X; sample B-after
xcrun simctl shutdown $B; sleep 5
C=$(newsim C); timed boot-C-full xcrun simctl boot $C; timed status-C xcrun simctl bootstatus $C -b; suite C-full $C $X; sample C-after 25
xcrun simctl shutdown $C
