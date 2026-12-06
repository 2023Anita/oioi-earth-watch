#!/usr/bin/env python3
"""Set the privacy-policy URL (appInfoLocalizations) and support URL (appStoreVersionLocalizations)
for OiOi Earth Watch in App Store Connect, on every existing localization of the editable
app info / version. Only those two fields are written. Never submits, never touches TestFlight.
Usage: asc_urls.py [check|set]
"""
import base64, os, sys, time
import jwt, requests

API = "https://api.appstoreconnect.apple.com"
APP_ID = "6843544101"
PRIVACY = "https://2023anita.github.io/oioi-earth-watch/privacy.html"
SUPPORT = "https://2023anita.github.io/oioi-earth-watch/support.html"
LOCKED = {"READY_FOR_DISTRIBUTION", "READY_FOR_SALE", "REPLACED_WITH_NEW_INFO", "WAITING_FOR_REVIEW", "IN_REVIEW"}


def token():
    p8 = os.environ["ASC_KEY_P8"]
    if "BEGIN PRIVATE KEY" not in p8:
        p8 = base64.b64decode(p8).decode()
    now = int(time.time())
    return jwt.encode({"iss": os.environ["ASC_ISSUER_ID"], "iat": now, "exp": now + 1100, "aud": "appstoreconnect-v1"},
                      p8, algorithm="ES256", headers={"kid": os.environ["ASC_KEY_ID"], "typ": "JWT"})


S = requests.Session()
S.headers["Authorization"] = "Bearer " + token()


def call(method, path, body=None):
    r = S.request(method, API + path, json=body)
    if r.status_code not in (200, 201, 204):
        print(f"ERROR {method} {path} -> {r.status_code}: {r.text[:1200]}")
        sys.exit(1)
    return r.json() if r.text else {}


mode = (sys.argv[1] if len(sys.argv) > 1 else "check").strip()
print("mode:", mode)

for info in call("GET", f"/v1/apps/{APP_ID}/appInfos")["data"]:
    st = info["attributes"].get("appStoreState") or info["attributes"].get("state")
    print(f"appInfo {info['id']} state={st}")
    if st in LOCKED:
        continue
    for loc in call("GET", f"/v1/appInfos/{info['id']}/appInfoLocalizations?limit=50")["data"]:
        a = loc["attributes"]
        print(f"  [{a['locale']}] privacyPolicyUrl={a.get('privacyPolicyUrl')}")
        if mode == "set" and a.get("privacyPolicyUrl") != PRIVACY:
            call("PATCH", f"/v1/appInfoLocalizations/{loc['id']}",
                 {"data": {"type": "appInfoLocalizations", "id": loc["id"], "attributes": {"privacyPolicyUrl": PRIVACY}}})
            print(f"  [{a['locale']}] privacyPolicyUrl -> {PRIVACY}")

for ver in call("GET", f"/v1/apps/{APP_ID}/appStoreVersions?limit=10")["data"]:
    st = ver["attributes"].get("appStoreState")
    print(f"version {ver['attributes']['versionString']} {ver['id']} state={st}")
    if st in LOCKED:
        continue
    for loc in call("GET", f"/v1/appStoreVersions/{ver['id']}/appStoreVersionLocalizations?limit=50")["data"]:
        a = loc["attributes"]
        print(f"  [{a['locale']}] supportUrl={a.get('supportUrl')}")
        if mode == "set" and a.get("supportUrl") != SUPPORT:
            call("PATCH", f"/v1/appStoreVersionLocalizations/{loc['id']}",
                 {"data": {"type": "appStoreVersionLocalizations", "id": loc["id"], "attributes": {"supportUrl": SUPPORT}}})
            print(f"  [{a['locale']}] supportUrl -> {SUPPORT}")
print("done")
