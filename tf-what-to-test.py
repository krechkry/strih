#!/usr/bin/env python3
"""Fill in "What to Test" for a TestFlight build, so Krystof sees in the TestFlight app what to try.

Usage:  ./tf-what-to-test.py BUILD_NUMBER [NOTES_FILE]
        (upload.sh calls it after the upload; NOTES_FILE defaults to docs/co-testovat.md)

Needs the App Store Connect API key (never in git): ~/.appstoreconnect/bombocut.env with ASC_KEY_ID and
ASC_ISSUER_ID, and ~/.appstoreconnect/private_keys/AuthKey_<ASC_KEY_ID>.p8. Signs the token with the
system openssl, so it needs no Python packages. Waits for Apple to process the build (up to 40 minutes).
"""
import base64, json, os, re, subprocess, sys, time, urllib.error, urllib.request

BUNDLE_ID = "cz.krechler.bombocut"
API = "https://api.appstoreconnect.apple.com/v1"
LIMIT = 4000  # Apple's limit for whatsNew


def env():
    vals = {}
    path = os.path.expanduser("~/.appstoreconnect/bombocut.env")
    for line in open(path):
        line = line.strip()
        if "=" in line and not line.startswith("#"):
            k, v = line.split("=", 1)
            vals[k.strip()] = v.strip().strip('"').strip("'")
    key_id, issuer = vals["ASC_KEY_ID"], vals["ASC_ISSUER_ID"]
    return key_id, issuer, os.path.expanduser(f"~/.appstoreconnect/private_keys/AuthKey_{key_id}.p8")


def b64(data):
    return base64.urlsafe_b64encode(data).rstrip(b"=")


def der_to_raw(der):
    # ECDSA signature from openssl is DER: 30 len 02 lenR R 02 lenS S. JWT wants R||S, 32 bytes each.
    i = 2 if der[1] < 0x80 else 3
    assert der[i] == 2
    rl = der[i + 1]; r = der[i + 2:i + 2 + rl]; i = i + 2 + rl
    assert der[i] == 2
    sl = der[i + 1]; s = der[i + 2:i + 2 + sl]
    return r.lstrip(b"\0").rjust(32, b"\0") + s.lstrip(b"\0").rjust(32, b"\0")


def token():
    key_id, issuer, key = env()
    now = int(time.time())
    head = b64(json.dumps({"alg": "ES256", "kid": key_id, "typ": "JWT"}).encode())
    body = b64(json.dumps({"iss": issuer, "iat": now, "exp": now + 1100, "aud": "appstoreconnect-v1"}).encode())
    msg = head + b"." + body
    der = subprocess.run(["openssl", "dgst", "-sha256", "-sign", key], input=msg, capture_output=True, check=True).stdout
    return (msg + b"." + b64(der_to_raw(der))).decode()


def call(method, path, data=None):
    req = urllib.request.Request(API + path, method=method, data=json.dumps(data).encode() if data else None)
    req.add_header("Authorization", "Bearer " + token())
    req.add_header("Content-Type", "application/json")
    try:
        with urllib.request.urlopen(req, timeout=60) as r:
            raw = r.read()
            return json.loads(raw) if raw else {}
    except urllib.error.HTTPError as e:
        raise SystemExit(f"App Store Connect {method} {path}: {e.code} {e.read().decode()[:500]}")


def main():
    if len(sys.argv) < 2:
        raise SystemExit(__doc__)
    number = sys.argv[1]
    notes_file = sys.argv[2] if len(sys.argv) > 2 else os.path.join(os.path.dirname(os.path.abspath(__file__)), "docs/co-testovat.md")
    if not os.path.exists(notes_file):
        print(f"No {notes_file}: What to Test stays empty.")
        return
    text = open(notes_file, encoding="utf-8").read().strip()
    # drop a leading markdown title, TestFlight shows plain text
    lines = text.splitlines()
    if lines and lines[0].startswith("# "):
        lines = lines[1:]
    # drop internal lines like "1.4.1 ČÁST 8 (větev `claude/...`, z `v1.4`): ...", testers do not need branch names
    text = re.sub(r"\n{3,}", "\n\n", "\n".join(l for l in lines if not re.search(r"\(větev `", l))).strip()
    if len(text) > LIMIT:
        text = text[:LIMIT - 20].rsplit("\n", 1)[0] + "\n(zkráceno)"

    app = call("GET", f"/apps?filter[bundleId]={BUNDLE_ID}")["data"][0]["id"]
    build = None
    for _ in range(80):  # 80 x 30 s = 40 minutes
        found = call("GET", f"/builds?filter[app]={app}&filter[version]={number}&limit=1")["data"]
        if found and found[0]["attributes"].get("processingState") == "VALID":
            build = found[0]["id"]
            break
        state = found[0]["attributes"].get("processingState") if found else "not there yet"
        print(f"Build {number}: {state}, waiting...", flush=True)
        time.sleep(30)
    if not build:
        raise SystemExit(f"Build {number} was not processed in 40 minutes. Run again later: ./tf-what-to-test.py {number}")

    existing = call("GET", f"/builds/{build}/betaBuildLocalizations")["data"]
    if existing:
        for loc in existing:
            call("PATCH", f"/betaBuildLocalizations/{loc['id']}",
                 {"data": {"type": "betaBuildLocalizations", "id": loc["id"], "attributes": {"whatsNew": text}}})
    else:
        locales = [l["attributes"]["locale"] for l in call("GET", f"/apps/{app}/betaAppLocalizations")["data"]] or ["en-US"]
        for locale in locales:
            call("POST", "/betaBuildLocalizations",
                 {"data": {"type": "betaBuildLocalizations", "attributes": {"locale": locale, "whatsNew": text},
                           "relationships": {"build": {"data": {"type": "builds", "id": build}}}}})
    print(f"What to Test filled in for build {number} ({len(text)} characters).")


if __name__ == "__main__":
    main()
