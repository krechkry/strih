# A text's panel: the Text, Font, Style and Presets tabs, the font browser (Clean and Fat tabs), picking an app
# font (Montserrat, drawn on the video), its thickness, and saving a text preset.
# Sourced by emulator-run.sh (APP, OUT, open_project, shot, tap).
tap_last() {
  python3 - "$1" <<'PY'
import re, subprocess, sys
want = sys.argv[1]
subprocess.run(["adb", "shell", "uiautomator", "dump", "/sdcard/ui.xml"], capture_output=True)
xml = subprocess.run(["adb", "exec-out", "cat", "/sdcard/ui.xml"], capture_output=True, text=True).stdout
hit = None
for m in re.finditer(r'<node [^>]*>', xml):
    n = m.group(0)
    t = re.search(r' text="([^"]*)"', n); d = re.search(r'content-desc="([^"]*)"', n)
    if (t and t.group(1) == want) or (d and d.group(1) == want):
        hit = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', n)
if not hit:
    print(f"not found: {want!r}"); sys.exit(1)
x = (int(hit.group(1)) + int(hit.group(3))) // 2; y = (int(hit.group(2)) + int(hit.group(4))) // 2
subprocess.run(["adb", "shell", "input", "tap", str(x), str(y)])
PY
}
open_project "Z iPhonu"
tap "BOMBOCUT na Androidu"; sleep 2
shot s46-text-tools
tap "Edit"; sleep 2
shot s46-text-tab
tap "Font"; sleep 2
shot s46-font-tab
# the font bubble (the font's name in the font itself) opens all the fonts
tap "System"; sleep 3
shot s46-font-browser
tap "Montserrat"; sleep 3
shot s46-font-montserrat
tap "Fat"; sleep 2
shot s46-font-browser-fat
tap "✓"; sleep 2
shot s46-font-picked
tap "Style"; sleep 2
shot s46-style-tab
tap "Presets"; sleep 2
shot s46-presets-tab
tap "Save"; sleep 2
adb shell input text "Moje"; sleep 1
tap_last "Save"; sleep 2
shot s46-preset-saved
adb shell "run-as $APP cat files/text-presets.json" > $OUT/s46-text-presets.json 2>&1 || true
adb shell "run-as $APP cat files/Projects/00000000-0000-0000-0000-00000000A001.json" > $OUT/s46-project.json 2>&1 || true
adb shell input keyevent 4; sleep 1
