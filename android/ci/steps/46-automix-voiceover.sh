# Auto Mix and live voiceover (iOS 1.4): the main bar's Auto Mix panel, a mix for YouTube, what it heard; then
# Voiceover: the mode's bar, 3-2-1, recording (the emulator's mic), stop, the take as a new sound "Voice 1".
adb shell pm grant $APP android.permission.RECORD_AUDIO 2>/dev/null || true
open_project "Z iPhonu"
tap "Auto Mix"; sleep 2
shot s46-automix-panel
tap "YouTube"; sleep 2
shot s46-automix-listening
for i in $(seq 1 30); do
  sleep 2
  python3 - <<'PY' && break
import subprocess, sys
subprocess.run(["adb", "shell", "uiautomator", "dump", "/sdcard/ui.xml"], capture_output=True)
xml = subprocess.run(["adb", "exec-out", "cat", "/sdcard/ui.xml"], capture_output=True, text=True).stdout
sys.exit(0 if "Remove Auto Mix" in xml else 1)
PY
done
tap "What Auto Mix heard"; sleep 1
shot s46-automix-heard
adb logcat -d | grep -iE "auto mix|classifier|AudioTagging" | tail -30 > $OUT/s46-automix-log.txt || true
adb shell input keyevent 4; sleep 1
tap "Voiceover"; sleep 2
shot s46-voiceover-bar
tap "Record"; sleep 1
shot s46-voiceover-countdown
sleep 4
shot s46-voiceover-recording
sleep 2
tap "Stop"; sleep 3
shot s46-voiceover-take
adb shell "run-as $APP ls -l files/Media" > $OUT/s46-voiceover-media.txt 2>&1
adb logcat -d | grep -iE "voiceover|mic didn't|AudioRecord" | tail -30 > $OUT/s46-voiceover-log.txt || true
tap "Close"; sleep 2
shot s46-voiceover-closed
