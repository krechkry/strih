# LOG footage and caption export (1.4).
# LOG: a video tagged like Apple Log (BT.2020 primaries, no curve named) picked in Files: the question card, then
# Convert (the new project's clip gets the Log Neutral filter). Then Settings > Defaults shows the LOG footage row.
# Export captions: a caption line's tools, Export, Copy as text, Share file (SRT): the .srt the app wrote is saved.
# Sourced by emulator-run.sh (APP, OUT, open_project, shot, tap).

ffmpeg -loglevel error -y -f lavfi -i "testsrc2=s=360x640:r=30:d=2" -c:v libx264 -pix_fmt yuv420p \
  -color_primaries bt2020 -color_trc unknown -colorspace bt2020nc -movflags +write_colr /tmp/applelog-test.mov
# some ffmpeg builds drop the BT.2020 primaries: write the colr box as the iPhone does (9 / 2 / 9)
python3 - <<'PY'
b = bytearray(open("/tmp/applelog-test.mov", "rb").read())
i = b.find(b"colr")
if i > 0: b[i + 8:i + 14] = bytes([0, 9, 0, 2, 0, 9])
open("/tmp/applelog-test.mov", "wb").write(b)
PY
adb push /tmp/applelog-test.mov /sdcard/Download/applelog-test.mov > /dev/null
adb shell am broadcast -a android.intent.action.MEDIA_SCANNER_SCAN_FILE -d file:///sdcard/Download/applelog-test.mov > /dev/null
adb shell am force-stop $APP
adb shell am start -W -n $APP/.app.MainActivity > /dev/null; sleep 4
tap "Files"; sleep 3
shot s55-picker
tap "applelog-test.mov" || { tap "Downloads"; sleep 2; tap "applelog-test.mov"; }
sleep 6
shot s55-log-question
tap "Convert to Rec.709"; sleep 4
shot s55-log-editor
# the newest project's clip should carry {"id":"logNeutral"}
adb shell "run-as $APP sh -c 'grep -l logNeutral files/Projects/*.json'" > $OUT/s55-log-check.txt 2>&1 || echo "no project with logNeutral" >> $OUT/s55-log-check.txt
ffprobe -v error -show_entries stream=codec_name,color_primaries,color_transfer,color_space -of default=nw=1 /tmp/applelog-test.mov >> $OUT/s55-log-check.txt 2>&1
adb shell "run-as $APP ls -l files/Media" >> $OUT/s55-log-check.txt 2>&1
adb logcat -d | grep "LOG check" >> $OUT/s55-log-check.txt || true
xxd /tmp/applelog-test.mov | grep -A1 colr >> $OUT/s55-log-check.txt || true

# Settings > Defaults: the LOG footage row and its menu
adb shell am force-stop $APP
adb shell am start -W -n $APP/.app.MainActivity > /dev/null; sleep 4
tap "Settings"; sleep 2
adb shell input swipe 540 1900 540 600 400; sleep 1
shot s55-settings-log
tap "Ask on import"; sleep 1
shot s55-settings-log-menu
adb shell input keyevent 4; sleep 1

# caption export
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
        subprocess.run(["adb", "shell", "input", "swipe", "1000", str(y), "300", str(y), "300"])
        break
PY
}
open_project "Z iPhonu"
tap "Ahoj lidi"; sleep 2
swipe_tools; sleep 1
python3 android/ci/tap.py "Export" last; sleep 1
shot s55-export-menu
tap "Share file (SRT)"; sleep 3
shot s55-export-share
adb shell "run-as $APP sh -c 'cat cache/share/captions/*/*.srt'" > $OUT/s55-captions.srt 2>&1 || true
adb shell "run-as $APP sh -c 'ls -laR cache/share'" > $OUT/s55-captions-files.txt 2>&1 || true
adb shell input keyevent 4; sleep 1
# Copy last: Android's clipboard preview then covers the bottom tools
python3 android/ci/tap.py "Export" last; sleep 1
tap "Copy as text"; sleep 1
shot s55-export-copied
