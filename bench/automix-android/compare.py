# Android vs iPhone on the same recordings: cases/android-results.json (run.py) and cases/ios-results.json
# (Tests/AutoMixCompareTests.swift). Prints a table and writes cases/compare.txt.
import json, os
here = os.path.dirname(os.path.abspath(__file__))
a = {r["file"]: r for r in json.load(open(os.path.join(here, "cases", "android-results.json")))}
i = {r["file"]: r for r in json.load(open(os.path.join(here, "cases", "ios-results.json")))}
lines = [f"{'recording':34s} {'expected':9s} {'iPhone':9s} {'Android':9s}  same?"]
same = ok_a = ok_i = 0
for f in sorted(a):
    ra, ri = a[f], i.get(f, {})
    ci = ri.get("category", "-")
    same += ci == ra["category"]; ok_a += ra["category"] == ra["expected"]; ok_i += ci == ra["expected"]
    lines.append(f"{ra['name']:34s} {ra['expected']:9s} {ci:9s} {ra['category']:9s}  {'yes' if ci == ra['category'] else 'NO'}")
n = len(a)
lines += ["", f"Same category on both phones: {same} / {n}",
          f"Right on iPhone: {ok_i} / {n}", f"Right on Android: {ok_a} / {n}"]
print("\n".join(lines))
open(os.path.join(here, "cases", "compare.txt"), "w").write("\n".join(lines) + "\n")
