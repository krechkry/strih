#!/usr/bin/env python3
"""Taps the first on-screen element whose text or content description matches (uiautomator dump)."""
import re, subprocess, sys, time
want = sys.argv[1]
# "last": tap the last match on screen (e.g. the Export button under the Export title)
last = len(sys.argv) > 2 and sys.argv[2] == "last"
for attempt in range(5):
    subprocess.run(["adb", "shell", "uiautomator", "dump", "/sdcard/ui.xml"], capture_output=True)
    xml = subprocess.run(["adb", "exec-out", "cat", "/sdcard/ui.xml"], capture_output=True, text=True).stdout
    # a system "isn't responding" dialog (the emulator's launcher, not us) sits over the app: let it wait
    if "isn't responding" in xml or "isn&apos;t responding" in xml:
        w = re.search(r'<node [^>]*text="Wait"[^>]*bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', xml)
        if w:
            subprocess.run(["adb", "shell", "input", "tap", str((int(w.group(1)) + int(w.group(3))) // 2), str((int(w.group(2)) + int(w.group(4))) // 2)])
            print("dismissed a system 'not responding' dialog")
            time.sleep(1)
            continue
    nodes = [m.group(0) for m in re.finditer(r'<node [^>]*>', xml)]
    if last: nodes.reverse()
    for n in nodes:
        t = re.search(r' text="([^"]*)"', n); d = re.search(r'content-desc="([^"]*)"', n)
        if (t and t.group(1) == want) or (d and d.group(1) == want):
            b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', n)
            x = (int(b.group(1)) + int(b.group(3))) // 2; y = (int(b.group(2)) + int(b.group(4))) // 2
            subprocess.run(["adb", "shell", "input", "tap", str(x), str(y)])
            print(f"tapped {want!r} at {x},{y}")
            sys.exit(0)
    # not on screen: it can sit past the edge of a sideways row (a toolbar, a panel's tiles). From the second try
    # on, swipe every short sideways-scrolling row left (never the timeline, it is taller)
    if attempt >= 1:
        rows = 0
        for n in nodes:
            if 'scrollable="true"' not in n: continue
            b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', n)
            x0, y0, x1, y1 = map(int, b.groups())
            if y1 - y0 > 320 or x1 - x0 < 500: continue
            y = (y0 + y1) // 2
            subprocess.run(["adb", "shell", "input", "swipe", str(x0 + (x1 - x0) * 85 // 100), str(y), str(x0 + (x1 - x0) * 15 // 100), str(y), "400"])
            rows += 1
        if rows: print(f"looking for {want!r}: swiped {rows} row(s) left")
        # Home: the project list goes on below the screen's edge
        if "Open a project file (.bbc)" in xml and attempt >= 2:
            subprocess.run(["adb", "shell", "input", "swipe", "540", "1900", "540", "1000", "500"])
            print(f"looking for {want!r}: scrolled the project list")
    time.sleep(1)
print(f"not found: {want!r}")
sys.exit(1)
