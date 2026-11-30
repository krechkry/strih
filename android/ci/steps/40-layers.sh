# Layers, sounds and transitions: a text's Transition (in / out animation) and Composite panels, the transition
# picker on the cut between the two clips, the sound's Fades and Beats panels, and Disable on the sound.
# the toolbar's button when the same name is also on the timeline (the cut's mark is named Transition too): the last match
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
print(f"tapped the last {want!r} at {x},{y}")
PY
}
open_project "Z iPhonu"
# the text in its lane (its block shows its words)
tap "BOMBOCUT na Androidu"; sleep 2
shot s40-text-tools
tap_last "Transition"; sleep 2
shot s40-text-animation
tap "Pop"; sleep 2
shot s40-text-animation-pop
adb shell input keyevent 4; sleep 1
tap "Composite"; sleep 2
shot s40-text-composite
adb shell input keyevent 4; sleep 1
# let go of the text (tap it again), then tap the cut between the clips (its mark is named Transition)
tap "BOMBOCUT na Androidu"; sleep 1
tap "Transition"; sleep 3
shot s40-transition-picker
n=$(ready_count); tap "Slide left"; settle $n
shot s40-transition-slide-left
adb shell input keyevent 4; sleep 1
# the sound: Fades, Beats (1/8), Disable
tap "Zvuk z videa"; sleep 2
shot s40-sound-tools
tap "Fades"; sleep 2
shot s40-sound-fades
adb shell input keyevent 4; sleep 1
tap "Beats"; sleep 5
shot s40-beats
tap "1/8"; sleep 2
shot s40-beats-eighths
adb shell input keyevent 4; sleep 1
tap "Disable"; sleep 2
shot s40-sound-disabled
