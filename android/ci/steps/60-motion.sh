# AutoZoom, Stabilize and Track on a clip (the textured test clip "red.mp4": testsrc2 has moving parts).
# The edits are saved into the test project, so it is put back at the end for the steps after this one.
# a toolbar button: swiped into view first when it is past the screen's edge
tool() {
  python3 - "$1" <<'PY'
import re, subprocess, sys, time
want = sys.argv[1]
for attempt in range(6):
    subprocess.run(["adb", "shell", "uiautomator", "dump", "/sdcard/ui.xml"], capture_output=True)
    xml = subprocess.run(["adb", "exec-out", "cat", "/sdcard/ui.xml"], capture_output=True, text=True).stdout
    split = None
    for m in re.finditer(r'<node [^>]*>', xml):
        n = m.group(0)
        t = re.search(r' text="([^"]*)"', n)
        b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', n)
        if not t or not b: continue
        x = (int(b.group(1)) + int(b.group(3))) // 2; y = (int(b.group(2)) + int(b.group(4))) // 2
        if t.group(1) == "Split": split = y
        if t.group(1) == want and 40 < x < 1040:
            subprocess.run(["adb", "shell", "input", "tap", str(x), str(y)])
            print(f"tapped tool {want!r} at {x},{y}"); sys.exit(0)
    y = split or 2150
    subprocess.run(["adb", "shell", "input", "swipe", "900", str(y), "400", str(y), "300"])
    time.sleep(1)
print(f"tool not found: {want!r}"); sys.exit(1)
PY
  sleep 2
}
# waits (up to $2 seconds) until a text is on screen
wait_for() {
  for i in $(seq 1 ${2:-60}); do
    adb shell uiautomator dump /sdcard/ui.xml > /dev/null 2>&1
    if adb exec-out cat /sdcard/ui.xml | grep -q "text=\"$1\""; then echo "found $1 after $i s"; return 0; fi
    sleep 1
  done
  echo "not found in time: $1"; return 1
}
open_project "Z iPhonu"
adb shell input tap 620 1950
sleep 2
tool "AutoZoom"
shot s60-autozoom-off
python3 android/ci/tap.py "AutoZoom" last
sleep 4
shot s60-autozoom-on
tap "End"
sleep 4
shot s60-autozoom-end
# drag the lime frame (the End framing) up and right; it snaps to the edges and the middle
adb shell input swipe 540 450 640 380 800
sleep 4
shot s60-autozoom-dragged
tap "Done"
sleep 1
tool "Stabilize"
shot s60-stabilize-panel
# uiautomator writes "&" as "&amp;"
tap "Analyze &amp; stabilize"
sleep 2
shot s60-stabilize-analyzing
wait_for "Analyze again" 90
sleep 3
shot s60-stabilize-done
tap "Locked"
sleep 4
shot s60-stabilize-locked
tap "Done"
sleep 1
tool "Track"
sleep 1
shot s60-track-pick
# a box around the middle of the picture
adb shell input swipe 380 450 700 900 600
sleep 1
shot s60-track-box
tap "Track"
sleep 2
shot s60-tracking
wait_for "Track subject" 90
sleep 3
shot s60-track-panel
tap "Fill, no borders"
sleep 4
shot s60-track-fill
tap "Done"
sleep 2
shot s60-track-closed
# Mask: People, then Main subject, then Blur dragged to the middle (the test clip has no person: all background)
tool "Mask"
shot s60-mask-panel
tap "People"
sleep 4
shot s60-mask-people
tap "Main subject"
sleep 4
shot s60-mask-subject
# scroll the panel down to the Background sliders
adb shell input swipe 540 1900 540 1350 600
sleep 1
python3 - <<'PY'
import re, subprocess
subprocess.run(["adb", "shell", "uiautomator", "dump", "/sdcard/ui.xml"], capture_output=True)
xml = subprocess.run(["adb", "exec-out", "cat", "/sdcard/ui.xml"], capture_output=True, text=True).stdout
for m in re.finditer(r'<node [^>]*text="Blur"[^>]*bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', xml):
    y = int(m.group(4)) + 60
    subprocess.run(["adb", "shell", "input", "swipe", "70", str(y), "700", str(y), "600"])
    print("dragged Blur at", y)
    break
PY
sleep 5
shot s60-mask-blur
adb shell "run-as $APP cat files/Projects/00000000-0000-0000-0000-00000000A001.json" | grep -o "\"mask\":{[^}]*}" > $OUT/s60-mask.txt || true
tap "Done"
sleep 2
# the preview in the emulator can keep an older frame: the export shows what the clip really looks like
adb shell rm -f /sdcard/Movies/BOMBOCUT/*.mp4
tap "Export"
sleep 2
tap "Full HD · 30 fps"
sleep 1
python3 android/ci/tap.py "Export" last
for i in $(seq 1 60); do
  sleep 3
  if adb shell ls /sdcard/Movies/BOMBOCUT/ 2>/dev/null | grep -q mp4; then break; fi
done
sleep 3
F=$(adb shell ls /sdcard/Movies/BOMBOCUT/ | tr -d '\r' | grep mp4 | head -1)
if [ -n "$F" ]; then
  adb pull "/sdcard/Movies/BOMBOCUT/$F" $OUT/motion.mp4
  # before 1.0 s: the project's video layer starts there, and the emulator runs out of video decoders with three videos
  for t in 0.1 0.5 0.9; do ffmpeg -loglevel error -ss $t -i $OUT/motion.mp4 -frames:v 1 $OUT/s60-export-$t.png; done
  rm $OUT/motion.mp4
else
  shot s60-export-stuck
fi
adb logcat -d | grep -vE "uiautomator|RuntimeInit|AndroidRuntime: (Shutting|Using|Leaving|Calling)|Codec2Client|CCodec|ColorUtils" | grep -iE "Bombocut|Exception|Error|  at " | tail -200 > $OUT/s60-log.txt || true
adb shell "run-as $APP cat files/Projects/00000000-0000-0000-0000-00000000A001.json" > $OUT/s60-project.json || true
# put the test projects back as they were
adb shell am force-stop $APP
for f in android/ci/projects/*.json; do
  n=$(basename $f)
  adb shell "run-as $APP sh -c 'cp /data/local/tmp/$n files/Projects/$n'"
done
