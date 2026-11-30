# Home and first start: the trial pill, Settings (Defaults, Battery saver), About, Storage (Clean up all), the first
# start pages, a photo from an iPhone project (still clip: its picture plays), its export, and Freeze frame.
# Sourced by emulator-run.sh (APP, OUT, open_project, shot, tap).

# the free week: Home's trial pill (debug build started with --ez trial true)
adb shell am force-stop $APP
adb shell am start -W -n $APP/.app.MainActivity --ez trial true > /dev/null
sleep 4
shot s50-home-trial
tap "Settings"; sleep 2
shot s50-settings
adb shell input swipe 540 1900 540 800 400; sleep 1
shot s50-settings-defaults
tap "Done"; sleep 1
tap "About"; sleep 2
shot s50-about
tap "Done"; sleep 1
tap "Storage"; sleep 3
shot s50-storage
tap "Done"; sleep 1

# first start: welcome and app language, then the caption languages (Later skips the download)
adb shell am force-stop $APP
adb shell am start -W -n $APP/.app.MainActivity --ez onboarding true > /dev/null
sleep 4
shot s50-welcome
tap "Continue"; sleep 2
shot s50-languages
tap "Later"; sleep 3
shot s50-after-onboarding

# an iPhone project with a photo (a 60 s, 1 fps still video): the editor plays its picture
adb shell rm -f /sdcard/Movies/BOMBOCUT/*.mp4
open_project "Fotka"
shot s50-still-editor
tap "Play"; sleep 1
shot s50-still-playing
tap "Pause" || true
tap "Export"; sleep 2
tap "Full HD · 30 fps"
sleep 1
python3 android/ci/tap.py "Export" last
for i in $(seq 1 30); do
  sleep 2
  if adb shell ls /sdcard/Movies/BOMBOCUT/ 2>/dev/null | grep -q mp4; then break; fi
done
sleep 2
F=$(adb shell ls /sdcard/Movies/BOMBOCUT/ | tr -d '\r' | grep mp4 | head -1)
if [ -n "$F" ]; then
  adb pull "/sdcard/Movies/BOMBOCUT/$F" $OUT/still.mp4
  # 2 s of the photo, then 3 s of the red clip; the photo part at 30 fps like the rest
  ffprobe -v error -show_entries format=duration:stream=codec_name,width,height,r_frame_rate,nb_frames -of default=nw=1 $OUT/still.mp4 > $OUT/s50-still-export.txt
  for t in 0.5 1.5 3.0; do ffmpeg -loglevel error -ss $t -i $OUT/still.mp4 -frames:v 1 $OUT/s50-still-export-$t.png; done
  rm $OUT/still.mp4
else
  shot s50-still-export-stuck
  echo "no export file" > $OUT/s50-still-export.txt
fi

# Freeze frame: a second in, pick the clip under the playhead, Freeze (a still clip goes in), then Undo
open_project "Z iPhonu"
# the playhead about a second in (a swipe on the timeline; playing ran to the end on the slow emulator)
adb shell input swipe 540 1960 380 1960 600
sleep 2
adb shell input tap 620 1950
sleep 2
shot s50-clip-tools
tap "Freeze"
sleep 8
shot s50-freeze
adb shell "run-as $APP cat files/Projects/00000000-0000-0000-0000-00000000A001.json" > $OUT/s50-freeze-project.json
adb shell "run-as $APP ls -la files/Media no_backup/Stills" > $OUT/s50-stills.txt 2>&1
tap "Undo"; sleep 1
adb logcat -d | grep -iE "still video|freeze frame|picture can't|Bombocut" | tail -60 > $OUT/s50-log.txt || true
