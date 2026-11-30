# iOS 1.4: a video in an upper track has a clip's tools (the "Prolnutí" project): its toolbar, Fill, Volume with
# fades, Speed with Keep pitch, then To main track; and a clip To layer in "Z iPhonu".
# Sourced by emulator-run.sh (APP, OUT, open_project, shot, tap).
open_project "Prolnutí"
tap "Video"; sleep 2
shot s47-video-tools
adb shell input swipe 900 2200 150 2200 300; sleep 1
shot s47-video-tools-2
adb shell input swipe 900 2200 150 2200 300; sleep 1
shot s47-video-tools-3
tap "Fill"; sleep 2
shot s47-video-fill
tap "Volume"; sleep 2
shot s47-video-volume
adb shell input keyevent 4; sleep 1
tap "To main track"; sleep 3
shot s47-to-main-track
adb shell "run-as $APP cat files/Projects/00000000-0000-0000-0000-00000000A004.json" > $OUT/s47-project.json 2>&1 || true
open_project "Z iPhonu"
tap "Play"; sleep 1
tap "Pause" || true
adb shell input tap 620 1950; sleep 2
for i in 1 2 3; do adb shell input swipe 900 2200 150 2200 300; sleep 1; done
shot s47-clip-tools-end
tap "To layer"; sleep 3
shot s47-clip-to-layer
tap "Undo"; sleep 1
