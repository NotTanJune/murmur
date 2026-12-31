#!/bin/zsh
# Builds the rig into ~/Library/Caches/MurmurBuild/rig, only what is older than its sources.
R=${0:A:h}; P=${R:h:h}; B=$HOME/Library/Caches/MurmurBuild/rig; mkdir -p $B/{design,app,res}; cd $B
SDK=$(xcrun --sdk macosx --show-sdk-path); IOS=$SDK/System/iOSSupport
F=(-target arm64-apple-ios26.0-macabi -sdk $SDK -Fsystem $IOS/System/Library/Frameworks -I $IOS/usr/lib/swift -L $IOS/usr/lib/swift
   -swift-version 6 -O -whole-module-optimization -enable-testing -suppress-warnings -num-threads 2 -I $B -L $B)
stale() { local out=$1; shift; [[ ! -e $out ]] && return 0; for f in "$@"; do [[ $f -nt $out ]] && return 0; done; return 1 }
lib() {
    local n=$1; shift; stale lib$n.a "$@" || return 0
    nice -n 10 swiftc $F -parse-as-library -emit-module -emit-library -static -module-name $n -o lib$n.a "$@" || { rm -f lib$n.a; echo "FAILED $n"; return 1 }
}
# A copy of `$2` as `$1` with the sed edit `$3`: the few lines that differ on a Mac.
edited() { [[ $1 -nt $2 ]] || sed "$3" $2 > $1 }
design() { for f in $P/Sources/MurmurDesign/**/*.swift; do edited design/${f:t} $f 's/canImport(AppKit)/os(macOS)/'; done; lib MurmurDesign design/*.swift }
K=$P/Sources/MurmurKit
design & lib MurmurDictionary $P/Sources/MurmurDictionary/**/*.swift || exit 1
lib MurmurKit $K/Support/{AppStorage,CrashMarker,Log,MurmurEnvironment,Settings}.swift $K/Formatting/CleanupProfile.swift $K/{Dictionary,Emoji}/*.swift $K/Dictation/Hinglish.swift $R/kitstubs.swift &
lib MurmurTyping $P/Sources/MurmurTyping/**/*.swift $R/shim.swift & wait
# The simulated thumb is the swipe benchmark's. A Mac process has no memory limit to report.
S=$P/Tests/MurmurTypingTests/SwipeBenchTests.swift
[[ app/sloppy.swift -nt $S ]] || { print 'import CoreGraphics\nimport Foundation\n'; sed -n '/^enum SloppySwipe {/,$p' $S } > app/sloppy.swift
edited app/SmartPredictions.swift $P/ios/Keyboard/SmartPredictions.swift 's|Double(os_proc_available_memory()) / 1_048_576|500|'
# The scenarios look inside the controller.
edited app/TypingController.swift $P/ios/Keyboard/TypingController.swift 's/^    private /    /;s/@ObservationIgnored private var/@ObservationIgnored var/'
APP=(app/{sloppy,SmartPredictions,TypingController}.swift $P/ios/Keyboard/{KeyPlaneView,TypingLearner,KeyFeedback,EmojiRecents}.swift
     $P/ios/Shared/{TypingFiles,KeyboardStatus}.swift $R/{main,scenarios,tune,random,short,timing}.swift)
if stale rig $APP lib*.a; then
    nice -n 10 swiftc $F -module-name Rig -o rig $APP -lMurmurTyping -lMurmurKit -lMurmurDesign -lMurmurDictionary || exit 1
fi
[[ -e TypingLM ]] || ln -sfn $P/ios/TypingLM TypingLM
[[ -e res/en.mtm ]] || ln -sfn $P/Sources/MurmurTyping/Resources/en.mtm res/en.mtm
exit 0
