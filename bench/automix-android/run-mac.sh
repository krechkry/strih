#!/bin/bash
# Auto Mix, iPhone vs Android on the same recordings. Run on the Mac from the strih folder:
#   bench/automix-android/run-mac.sh
# Needs Xcode (with an iPhone simulator) and Python 3; downloads the recordings and the Android model once.
set -e
cd "$(dirname "$0")"
HERE="$PWD"
echo "== 1/5 Python tools (once, in bench/automix-android/.venv)"
[ -d .venv ] || python3 -m venv .venv
.venv/bin/pip -q install --upgrade pip > /dev/null
.venv/bin/pip -q install sherpa-onnx librosa soundfile numpy
echo "== 2/5 Recordings and the Android model (once)"
[ -f esc50.csv ] && [ -d sherpa-onnx-ced-tiny-audio-tagging-2024-04-19 ] || ./fetch.sh
.venv/bin/python make_cases.py
echo "== 3/5 Android (CED tiny, the same settings as the app)"
.venv/bin/python run.py
echo "== 4/5 iPhone (the app's AutoMixAnalyzer with Apple SoundAnalysis, on the simulator; a few minutes)"
cd ../..
XG=$(command -v xcodegen || echo ~/.local/bin/xcodegen)
"$XG" generate > /dev/null
UDID=$(xcrun simctl list devices available -j | python3 -c "
import json,sys
d=json.load(sys.stdin)['devices']
c=[x for k,v in d.items() if 'iOS' in k for x in v if x['name'].startswith('iPhone')]
print(sorted(c,key=lambda x:x['name'])[-1]['udid'])")
rm -f "$HERE/cases/ios-results.json"
TEST_RUNNER_AUTOMIX_CASES="$HERE/cases" xcodebuild test -project Bombocut.xcodeproj -scheme Bombocut \
  -destination "id=$UDID" -only-testing:BombocutTests/AutoMixCompareTests CODE_SIGNING_ALLOWED=NO \
  > "$HERE/cases/ios-test.log" 2>&1 || { echo "The iPhone test failed, see bench/automix-android/cases/ios-test.log"; tail -20 "$HERE/cases/ios-test.log"; exit 1; }
grep -E "^(OK|XX)  |iPhone: " "$HERE/cases/ios-test.log" || true
echo "== 5/5 Comparison"
cd "$HERE"
.venv/bin/python compare.py
echo
echo "Saved: bench/automix-android/cases/compare.txt (send it to Claude)"
