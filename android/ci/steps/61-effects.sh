# Effects and the 1.4 transition looks (project "Efekty"): VHS on clip 1, Camera Shake on clip 2, Mosaic on clip 5,
# a picture layer with VHS (REC) top right over the whole project;
# clips of 1 s, cuts of 0.4 s: Glitch (0.6-1.0 s), Flash (1.2-1.6), Light Leak (1.8-2.2), Zoom in with motion blur (2.4-2.8).
# Short on purpose: the whole emulator job has to fit in 60 minutes.
# The panels in the editor, then an export and frames from it (what the shaders really draw).
open_project "Efekty"
# the first clip (VHS): its Effects panel
adb shell input tap 620 2030; sleep 2
shot s61-clip-tools
tap "Effects"; sleep 3
shot s61-fx-vhs
adb shell input swipe 540 2000 540 1300 400; sleep 1
shot s61-fx-vhs-more
adb shell input keyevent 4; sleep 1
# the cut after it (Glitch): the transition picker with the looks and their settings
tap "Transition"; sleep 3
shot s61-cut-glitch
adb shell input swipe 540 2000 540 1300 400; sleep 1
shot s61-cut-glitch-more
adb shell input keyevent 4; sleep 1
# export, then frames across the clips and the transitions
adb shell rm -f /sdcard/Movies/BOMBOCUT/*.mp4
tap "Export"; sleep 2
tap "Full HD · 30 fps"; sleep 1
python3 android/ci/tap.py "Export" last
for i in $(seq 1 60); do
  sleep 3
  if adb shell ls /sdcard/Movies/BOMBOCUT/ 2>/dev/null | grep -q mp4; then break; fi
done
sleep 3
shot s61-export-done
F=$(adb shell ls /sdcard/Movies/BOMBOCUT/ | tr -d '\r' | grep mp4 | head -1)
if [ -n "$F" ]; then
  adb pull "/sdcard/Movies/BOMBOCUT/$F" $OUT/fx.mp4
  for t in 0.3 0.7 0.8 0.9 1.3 1.4 1.5 1.9 2.0 2.1 2.5 2.6 2.7 3.2; do
    ffmpeg -loglevel error -ss $t -i $OUT/fx.mp4 -frames:v 1 -vf scale=360:-2 $OUT/s61-frame-$t.png
  done
  rm $OUT/fx.mp4
fi
