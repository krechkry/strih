# Reverse: the first clip is written backwards once, then plays reversed (the clock in the test clip counts down),
# in the preview and in the export.
open_project "Z iPhonu"
adb shell input tap 620 1950
sleep 2
tap "Reverse"
sleep 3
shot s05-reversing
# done when the project plays the reversed copy (the file itself is there from the first frame written)
for i in $(seq 1 30); do
  sleep 3
  adb shell "run-as $APP cat files/Projects/00000000-0000-0000-0000-00000000A001.json" | grep -q reversed- && break
done
sleep 4
adb shell "run-as $APP ls files/Media" > $OUT/s05-media.txt
shot s05-reversed
# the export: at 0.2 s the clock shows about 2.3 s (the clip's end comes first)
adb shell rm -f /sdcard/Movies/BOMBOCUT/*.mp4
tap "Export"; sleep 2
tap "Full HD · 30 fps"; sleep 1
python3 android/ci/tap.py "Export" last
for i in $(seq 1 40); do
  sleep 3
  if adb shell ls /sdcard/Movies/BOMBOCUT/ 2>/dev/null | grep -q mp4; then break; fi
done
sleep 2
F=$(adb shell ls /sdcard/Movies/BOMBOCUT/ | tr -d '\r' | grep mp4 | head -1)
if [ -n "$F" ]; then
  adb pull "/sdcard/Movies/BOMBOCUT/$F" $OUT/reversed.mp4
  for t in 0.2 1.5; do ffmpeg -loglevel error -ss $t -i $OUT/reversed.mp4 -frames:v 1 $OUT/s05-export-$t.png; done
  rm $OUT/reversed.mp4
else
  shot s05-export-stuck
fi
close_export
tap "Undo"
sleep 4
shot s05-reversed-undo
