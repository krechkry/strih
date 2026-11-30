# Reverse: the first clip is written backwards once, then plays reversed (the clock in the test clip counts down).
open_project "Z iPhonu"
adb shell input tap 620 1950
sleep 2
tap "Reverse"
sleep 3
shot s05-reversing
for i in $(seq 1 20); do sleep 3; python3 android/ci/tap.py "Reverse" > /dev/null 2>&1 && break; done
# the tap above found the button again (done) and tapped it: that would undo, so tap Undo to keep it reversed
sleep 2
adb shell "run-as $APP ls files/Media" > $OUT/s05-media.txt
shot s05-reversed
tap "Undo"
sleep 3
shot s05-reversed-undo
