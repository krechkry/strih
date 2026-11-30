# Effects and the 1.4 transition looks (project "Efekty"): VHS on clip 1, Camera Shake on clip 2, Mosaic on clip 5;
# cuts: Glitch (0.9-1.5 s), Flash (1.8-2.4), Light Leak (2.7-3.3), Zoom in with motion blur (3.6-4.2), Shake (4.5-5.1).
# The panels in the editor, then an export and frames from it (what the shaders really draw).
open_project "Efekty"
# the first clip (VHS): its Effects panel
adb shell input tap 300 1950; sleep 2
shot s60-clip-tools
tap "Effects"; sleep 3
shot s60-fx-vhs
adb shell input swipe 540 2000 540 1300 400; sleep 1
shot s60-fx-vhs-more
adb shell input keyevent 4; sleep 1
# the cut after it (Glitch): the transition picker with the looks and their settings
tap "Transition"; sleep 3
shot s60-cut-glitch
adb shell input swipe 540 2000 540 1300 400; sleep 1
shot s60-cut-glitch-more
adb shell input keyevent 4; sleep 1
# export, then frames across the clips and the transitions
adb shell rm -f /sdcard/Movies/BOMBOCUT/*.mp4
tap "Export"; sleep 2
tap "Full HD · 30 fps"; sleep 1
python3 android/ci/tap.py "Export" last
for i in $(seq 1 100); do
  sleep 3
  if adb shell ls /sdcard/Movies/BOMBOCUT/ 2>/dev/null | grep -q mp4; then break; fi
done
sleep 3
shot s60-export-done
F=$(adb shell ls /sdcard/Movies/BOMBOCUT/ | tr -d '\r' | grep mp4 | head -1)
if [ -n "$F" ]; then
  adb pull "/sdcard/Movies/BOMBOCUT/$F" $OUT/fx.mp4
  for t in 0.5 1.05 1.2 1.35 1.65 2.0 2.1 2.25 2.9 3.0 3.15 3.8 3.9 4.0 4.4 4.7 4.8 4.95; do
    ffmpeg -loglevel error -ss $t -i $OUT/fx.mp4 -frames:v 1 -vf scale=360:-2 $OUT/s60-frame-$t.png
  done
  rm $OUT/fx.mp4
fi
