# Auto Mix and live voiceover (iOS 1.4): the main bar's Auto Mix panel, a mix for YouTube, what it heard; then
# Voiceover: the mode's bar, 3-2-1, recording (the emulator's mic), stop, the take as a new sound "Voice 1".
adb shell pm grant $APP android.permission.RECORD_AUDIO 2>/dev/null || true
# slides the toolbar to its far end (Auto Mix sits past the screen's edge)
swipe_tools() {
  python3 - <<'PY'
import re, subprocess
subprocess.run(["adb", "shell", "uiautomator", "dump", "/sdcard/ui.xml"], capture_output=True)
xml = subprocess.run(["adb", "exec-out", "cat", "/sdcard/ui.xml"], capture_output=True, text=True).stdout
for m in re.finditer(r'<node [^>]*>', xml):
    n = m.group(0)
    if ' text="Split"' in n:
        b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', n)
        y = (int(b.group(2)) + int(b.group(4))) // 2
        subprocess.run(["adb", "shell", "input", "swipe", "1000", str(y), "300", str(y), "400"])
        print("swiped the toolbar at", y)
        break
PY
}
open_project "Z iPhonu"
swipe_tools; sleep 1
tap "Voiceover"; sleep 2
shot s47-voiceover-bar
tap "Record"; sleep 1
shot s47-voiceover-countdown
# REC shows once the preview plays (the emulator can take a while to get the player ready)
for i in $(seq 1 20); do
  sleep 1
  python3 - <<'PY' && break
import subprocess, sys
subprocess.run(["adb", "shell", "uiautomator", "dump", "/sdcard/ui.xml"], capture_output=True)
xml = subprocess.run(["adb", "exec-out", "cat", "/sdcard/ui.xml"], capture_output=True, text=True).stdout
sys.exit(0 if "Recording, tap to stop" in xml else 1)
PY
done
sleep 2
shot s47-voiceover-recording
tap "Stop"; sleep 3
shot s47-voiceover-take
adb shell "run-as $APP ls -l files/Media" > $OUT/s47-voiceover-media.txt 2>&1
adb logcat -d | grep -iE "voiceover|mic didn't|AudioRecord|preview state|ExoPlayer|AudioTrack|MediaCodecAudio" | tail -30 > $OUT/s47-voiceover-log.txt || true
tap "Close"; sleep 2
shot s47-voiceover-closed
sleep 2
swipe_tools; sleep 1
tap "Auto Mix"; sleep 2
shot s47-automix-panel
tap "YouTube"; sleep 2
shot s47-automix-listening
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
shot s47-automix-heard
adb logcat -d | grep -iE "auto mix|classifier|AudioTagging" | tail -30 > $OUT/s47-automix-log.txt || true
tap "Done"; sleep 1
