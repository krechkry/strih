# Speech and Reverse for sounds, waveforms: the sound's lane shows its waveform, Speech > Remove noise makes the
# cleaned sound behind the wait card, Reverse turns the sound round (the button then says Forward), the clip's Speech.
# slides the toolbar to its far end (the clip's Speech sits past the screen's edge)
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
        for _ in range(3):
            subprocess.run(["adb", "shell", "input", "swipe", "1000", str(y), "100", str(y), "300"])
        print("swiped the toolbar at", y)
        break
PY
}
open_project "Z iPhonu"
tap "Zvuk z videa"; sleep 3
shot s45-sound-waveform
tap "Speech"; sleep 2
shot s45-speech-panel
tap "Remove noise"; sleep 2
shot s45-speech-wait
for i in $(seq 1 40); do
  sleep 3
  python3 - <<'PY' && break
import subprocess, sys
subprocess.run(["adb", "shell", "uiautomator", "dump", "/sdcard/ui.xml"], capture_output=True)
xml = subprocess.run(["adb", "exec-out", "cat", "/sdcard/ui.xml"], capture_output=True, text=True).stdout
sys.exit(1 if "Working on the voice" in xml else 0)
PY
done
shot s45-speech-ready
adb shell "run-as $APP ls -l cache/speech" > $OUT/s45-speech-files.txt 2>&1
adb logcat -d | grep -iE "speech cleanup|denois|sherpa" | tail -40 > $OUT/s45-speech-log.txt || true
adb shell input keyevent 4; sleep 1
swipe_tools; sleep 1
tap "Reverse"; sleep 8
shot s45-sound-reversed
# the button now says Forward, and the reversed copy is in Media
adb shell uiautomator dump /sdcard/ui.xml > /dev/null; adb exec-out cat /sdcard/ui.xml | grep -o 'text="Forward"' > $OUT/s45-reverse-check.txt || echo "no Forward button" > $OUT/s45-reverse-check.txt
adb shell "run-as $APP ls files/Media" >> $OUT/s45-reverse-check.txt 2>&1
# the first clip's Speech (and its waveform along the bottom of the strip)
adb shell input tap 620 1950; sleep 2
swipe_tools; sleep 1
shot s45-clip-tools-end
tap "Speech"; sleep 2
shot s45-clip-speech
