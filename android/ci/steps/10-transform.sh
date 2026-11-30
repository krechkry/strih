# Transform panel on a clip (mirror, keyframe, ellipse crop), Fill and Reset, then Aspect 1:1 and Background.
# The edits are saved into the test project, so it is put back at the end for the steps after this one.
# swipe the toolbar left (its row is where the "Split" button is) to reach the tools past the screen's edge
toolbar_left() {
  python3 - <<'EOF'
import re, subprocess
subprocess.run(["adb", "shell", "uiautomator", "dump", "/sdcard/ui.xml"], capture_output=True)
xml = subprocess.run(["adb", "exec-out", "cat", "/sdcard/ui.xml"], capture_output=True, text=True).stdout
for m in re.finditer(r'<node [^>]*text="Split"[^>]*bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', xml):
    y = (int(m.group(2)) + int(m.group(4))) // 2
    subprocess.run(["adb", "shell", "input", "swipe", "1000", str(y), "80", str(y), "400"])
    print("swiped the toolbar at", y)
    break
EOF
  sleep 1
}
open_project "Z iPhonu"
adb shell input tap 620 1950
sleep 2
tap "Transform"
sleep 3
shot s10-transform-panel
tap "Horizontal"
sleep 4
shot s10-mirrored
tap "Add keyframe"
sleep 2
shot s10-keyframe
tap "Delete keyframe"
sleep 1
tap "Crop"
sleep 1
tap "Ellipse"
sleep 4
shot s10-crop-ellipse
tap "Done"
sleep 1
tap "Fill"
sleep 4
shot s10-fill
tap "Reset"
sleep 4
shot s10-reset
# nothing picked: Aspect and Background
open_project "Z iPhonu"
toolbar_left
tap "Aspect"
sleep 2
shot s10-aspect-panel
tap "1:1"
sleep 5
shot s10-aspect-1x1
tap "Done"
sleep 1
toolbar_left
tap "Background"
sleep 2
shot s10-background
# put the test projects back as they were
adb shell am force-stop $APP
for f in android/ci/projects/*.json; do
  n=$(basename $f)
  adb shell "run-as $APP sh -c 'cp /data/local/tmp/$n files/Projects/$n'"
done
