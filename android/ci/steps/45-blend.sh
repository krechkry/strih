# Blend modes and the layers' own looks (the "Prolnutí" project): a picture with an ellipse crop and Adjust under a
# video layer in Screen (rounded crop, turned), a text in Multiply and one in Difference. The preview, an export's
# frames, then the picture layer's Adjust, Filters and Transform panels.
# Sourced by emulator-run.sh (APP, OUT, open_project, shot, tap).
adb logcat -c || true
adb shell rm -f /sdcard/Movies/BOMBOCUT/*.mp4
open_project "Prolnutí"
sleep 2
shot s45-blend-editor
tap "Play"; sleep 1
shot s45-blend-playing
tap "Pause" || true
tap "Export"; sleep 2
tap "Full HD · 30 fps"
python3 android/ci/tap.py "Export" last
for i in $(seq 1 40); do
  sleep 2
  if adb shell ls /sdcard/Movies/BOMBOCUT/ 2>/dev/null | grep -q mp4; then break; fi
done
sleep 2
F=$(adb shell ls /sdcard/Movies/BOMBOCUT/ | tr -d '\r' | grep mp4 | head -1)
if [ -n "$F" ]; then
  adb pull "/sdcard/Movies/BOMBOCUT/$F" $OUT/blend.mp4
  ffprobe -v error -show_entries format=duration:stream=codec_name,width,height -of default=nw=1 $OUT/blend.mp4 > $OUT/s45-blend-export.txt
  for t in 0.5 2.0; do ffmpeg -loglevel error -ss $t -i $OUT/blend.mp4 -frames:v 1 $OUT/s45-blend-export-$t.png; done
  rm $OUT/blend.mp4
else
  shot s45-blend-export-stuck
  echo "no export file" > $OUT/s45-blend-export.txt
fi
adb logcat -d | grep -E "Bombocut: layers|layers: frame" | head -20 > $OUT/s45-log.txt || true
# the picture layer: its tools, Adjust, Filters, Transform (Crop tab)
open_project "Prolnutí"
tap "Picture"; sleep 2
shot s45-picture-tools
tap "Adjust"; sleep 2
shot s45-picture-adjust
adb shell input keyevent 4; sleep 1
tap "Filters"; sleep 4
shot s45-picture-filters
adb shell input keyevent 4; sleep 1
tap "Transform"; sleep 2
shot s45-picture-transform
tap "Crop"; sleep 2
shot s45-picture-crop
adb shell input keyevent 4; sleep 1
# the video layer: Composite shows Screen picked, no "drawn as Normal" note any more
tap "Video"; sleep 2
tap "Composite"; sleep 2
shot s45-video-composite
adb shell input keyevent 4; sleep 1
