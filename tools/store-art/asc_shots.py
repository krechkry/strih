#!/usr/bin/env python3
"""App Store screenshots in App Store Connect, through the API (key never in git, see docs/app-store.md).

    python3 tools/store-art/asc_shots.py list [VERSION]
    python3 tools/store-art/asc_shots.py upload VERSION LOCALE DISPLAY_TYPE FILE...   (replaces that set, in this order)

DISPLAY_TYPE: APP_IPHONE_61 (6.3"), APP_IPAD_PRO_3GEN_129 (13"). Only a version in PREPARE_FOR_SUBMISSION is touched.
Never submits anything for review.
"""
import hashlib, importlib.util, json, os, sys, time, urllib.request

REPO = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
spec = importlib.util.spec_from_file_location("tf", os.path.join(REPO, "tf-what-to-test.py"))
tf = importlib.util.module_from_spec(spec)
spec.loader.exec_module(tf)
call = tf.call
APP_ID = "6825662298"


def version(v):
    r = call("GET", f"/apps/{APP_ID}/appStoreVersions?filter[versionString]={v}&filter[platform]=IOS")
    if not r["data"]:
        raise SystemExit(f"No version {v}")
    d = r["data"][0]
    return d["id"], d["attributes"]["appStoreState"]


def localizations(vid):
    return {d["attributes"]["locale"]: d["id"] for d in call("GET", f"/appStoreVersions/{vid}/appStoreVersionLocalizations?limit=50")["data"]}


def sets(lid):
    return {d["attributes"]["screenshotDisplayType"]: d["id"]
            for d in call("GET", f"/appStoreVersionLocalizations/{lid}/appScreenshotSets?limit=50")["data"]}


def shots(sid):
    return call("GET", f"/appScreenshotSets/{sid}/appScreenshots?limit=50")["data"]


def list_all(v):
    vid, state = version(v)
    print(f"version {v}: {state}")
    for loc, lid in sorted(localizations(vid).items()):
        for dt, sid in sorted(sets(lid).items()):
            names = [s["attributes"]["fileName"] for s in shots(sid)]
            print(f"  {loc:6} {dt:28} {len(names):2}  {', '.join(names)}")


def upload_one(sid, path):
    data = open(path, "rb").read()
    r = call("POST", "/appScreenshots", {"data": {"type": "appScreenshots",
             "attributes": {"fileName": os.path.basename(path), "fileSize": len(data)},
             "relationships": {"appScreenshotSet": {"data": {"type": "appScreenshotSets", "id": sid}}}}})
    shot = r["data"]
    for op in shot["attributes"]["uploadOperations"]:
        part = data[op["offset"]:op["offset"] + op["length"]]
        req = urllib.request.Request(op["url"], method=op["method"], data=part)
        for h in op["requestHeaders"]:
            req.add_header(h["name"], h["value"])
        urllib.request.urlopen(req, timeout=120).read()
    call("PATCH", f"/appScreenshots/{shot['id']}", {"data": {"type": "appScreenshots", "id": shot["id"],
         "attributes": {"uploaded": True, "sourceFileChecksum": hashlib.md5(data).hexdigest()}}})
    return shot["id"]


def upload(v, loc, dt, files):
    vid, state = version(v)
    if state != "PREPARE_FOR_SUBMISSION":
        raise SystemExit(f"Version {v} is {state}, not touching it")
    locs = localizations(vid)
    if loc not in locs:
        raise SystemExit(f"No {loc} localization on {v} (has {', '.join(sorted(locs))})")
    s = sets(locs[loc])
    if dt in s:
        sid = s[dt]
        for old in shots(sid):
            call("DELETE", f"/appScreenshots/{old['id']}")
    else:
        sid = call("POST", "/appScreenshotSets", {"data": {"type": "appScreenshotSets",
                   "attributes": {"screenshotDisplayType": dt},
                   "relationships": {"appStoreVersionLocalization": {"data": {"type": "appStoreVersionLocalizations",
                                                                              "id": locs[loc]}}}}})["data"]["id"]
    ids = [upload_one(sid, f) for f in files]
    call("PATCH", f"/appScreenshotSets/{sid}/relationships/appScreenshots",
         {"data": [{"type": "appScreenshots", "id": i} for i in ids]})
    # wait until Apple has processed them
    for _ in range(60):
        st = [x["attributes"]["assetDeliveryState"]["state"] for x in shots(sid)]
        if all(x == "COMPLETE" for x in st):
            break
        if any(x == "FAILED" for x in st):
            raise SystemExit(f"{loc} {dt}: processing failed {st}")
        time.sleep(5)
    print(f"{loc} {dt}: {len(ids)} uploaded")


if __name__ == "__main__":
    a = sys.argv[1:]
    if not a or a[0] == "list":
        list_all(a[1] if len(a) > 1 else "1.4")
    elif a[0] == "upload":
        upload(a[1], a[2], a[3], a[4:])
    else:
        print(__doc__)
