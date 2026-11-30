# Stacks: a project from the iPhone with a closed Stack over its first two clips (its layer: smaller, turned, black
# and white), the Stack opened and closed with its chip, its toolbar, Speed 2x, Transform, Adjust, Unstack and
# undo, then a new Stack made from picked clips. The test projects are put back at the end.
# swipe the toolbar left (its row is where the "Split" button is) to reach the tools past the screen's edge
toolbar_left() {
  python3 - <<'PY'
import re, subprocess
subprocess.run(["adb", "shell", "uiautomator", "dump", "/sdcard/ui.xml"], capture_output=True)
xml = subprocess.run(["adb", "exec-out", "cat", "/sdcard/ui.xml"], capture_output=True, text=True).stdout
for m in re.finditer(r'<node [^>]*text="Split"[^>]*bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', xml):
    y = (int(m.group(2)) + int(m.group(4))) // 2
    subprocess.run(["adb", "shell", "input", "swipe", "1000", str(y), "80", str(y), "400"])
    print("swiped the toolbar at", y)
    break
PY
  sleep 1
}
open_project "Skupina"
sleep 2
shot s60-closed
tap "Open stack"
sleep 2
shot s60-open
tap "Close stack"
sleep 2
shot s60-selected
tap "Speed"
sleep 2
shot s60-speed
tap "2x"
sleep 4
shot s60-speed-2x
tap "Done"
sleep 1
tap "Adjust"
sleep 2
shot s60-adjust
tap "Done"
sleep 1
toolbar_left
tap "Transform"
sleep 3
shot s60-transform
tap "Done"
sleep 1
toolbar_left
toolbar_left
shot s60-tools-end
tap "Unstack"
sleep 4
shot s60-unstacked
tap "Undo"
sleep 4
shot s60-undo
# a new Stack: nothing picked, Stack, All, Stack (2)
open_project "Z iPhonu"
tap "Stack"
sleep 2
shot s60-pick
tap "All"
sleep 1
tap "Stack (2)"
sleep 4
shot s60-made
# put the test projects back as they were
adb shell am force-stop $APP
for f in android/ci/projects/*.json; do
  n=$(basename $f)
  adb shell "run-as $APP sh -c 'cp /data/local/tmp/$n files/Projects/$n'"
done
