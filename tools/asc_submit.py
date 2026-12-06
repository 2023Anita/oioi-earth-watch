#!/usr/bin/env python3
"""App Store submission for OiOi Earth Watch via the App Store Connect API (adapted from OiOi ConfMap).

Reads appstore/metadata.json and appstore/screenshots/{iphone,ipad}/<folder>/*.png (folder per locale: metadata screenshotFolders).
Steps (argv, comma separated):
  newversion  create the App Store version META["version"] if it does not exist yet (copies the live metadata)
  check    print app / version / build / localizations / review submission state
  meta     version 1.0.0 (copyright, MANUAL release, build), categories, age rating, content rights,
           app-info + version localizations (en-US, ja, zh-Hans), review details
  shots    replace the 6.9" iPhone (APP_IPHONE_67) and 13" iPad (APP_IPAD_PRO_3GEN_129) screenshots in every locale
  cancel   cancel the open review submission (Remove from Review) and wait until editable
  submit   create a review submission with the version and submit it for review
  extras   read-only: price schedule, territory count (China mainland must be off), build encryption flag
  release  release an approved version (PENDING_DEVELOPER_RELEASE) to the App Store; only on explicit owner OK
App Privacy, price and availability are set in the App Store Connect website (no public API for privacy).
Release type comes from metadata.json "releaseType" (MANUAL default; AFTER_APPROVAL = goes live automatically once approved, owner decision 2026-12-03).
"""
import base64, hashlib, json, os, sys, time
import jwt, requests

API = "https://api.appstoreconnect.apple.com"
BUNDLE_ID = "com.oioiacademy.earthwatch"
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
META = json.load(open(os.path.join(ROOT, "appstore", "metadata.json")))
FAILED = []


def token():
    p8 = os.environ["ASC_KEY_P8"]
    if "BEGIN PRIVATE KEY" not in p8:
        p8 = base64.b64decode(p8).decode()
    now = int(time.time())
    return jwt.encode({"iss": os.environ["ASC_ISSUER_ID"], "iat": now, "exp": now + 1100, "aud": "appstoreconnect-v1"},
                      p8, algorithm="ES256", headers={"kid": os.environ["ASC_KEY_ID"], "typ": "JWT"})


S = requests.Session()
TOKEN_AT = 0


def call(method, path, body=None, ok=(200, 201, 204), quiet=False):
    global TOKEN_AT
    if time.time() - TOKEN_AT > 900:
        S.headers["Authorization"] = "Bearer " + token()
        TOKEN_AT = time.time()
    r = S.request(method, API + path, json=body)
    if r.status_code not in ok:
        if not quiet:
            print(f"ERROR {method} {path} -> {r.status_code}: {r.text[:2000]}")
            FAILED.append(f"{method} {path} {r.status_code}")
        return None
    return r.json() if r.text else {}


def app():
    d = call("GET", f"/v1/apps?filter[bundleId]={BUNDLE_ID}")
    a = d["data"][0]
    print(f"App {a['attributes']['name']} id={a['id']} attrs={json.dumps(a['attributes'], ensure_ascii=False)}")
    return a


def version(aid):
    d = call("GET", f"/v1/apps/{aid}/appStoreVersions?filter[platform]=IOS&limit=10")
    for v in d["data"]:
        st = v["attributes"].get("appVersionState") or v["attributes"].get("appStoreState")
        print(f"Version {v['attributes']['versionString']} id={v['id']} state={st} release={v['attributes'].get('releaseType')}")
    editable = [v for v in d["data"] if (v["attributes"].get("appVersionState") or v["attributes"].get("appStoreState"))
                in ("PREPARE_FOR_SUBMISSION", "DEVELOPER_REJECTED", "REJECTED", "METADATA_REJECTED", "READY_FOR_REVIEW",
                    "WAITING_FOR_REVIEW", "IN_REVIEW")]
    return (editable or d["data"])[0]


def build(aid):
    d = call("GET", f"/v1/builds?filter[app]={aid}&filter[version]={META['build']}&filter[preReleaseVersion.version]={META['version']}&limit=5")
    if not d or not d["data"]:
        sys.exit(f"Build {META['version']} ({META['build']}) not found")
    b = d["data"][0]
    print(f"Build {META['version']} ({META['build']}) id={b['id']} processing={b['attributes']['processingState']} "
          f"encryption={b['attributes'].get('usesNonExemptEncryption')} expired={b['attributes'].get('expired')}")
    return b


def app_info(aid):
    d = call("GET", f"/v1/apps/{aid}/appInfos")
    for i in d["data"]:
        print(f"AppInfo id={i['id']} attrs={json.dumps(i['attributes'])}")
    for i in d["data"]:
        if (i["attributes"].get("appStoreState") or i["attributes"].get("state")) in ("PREPARE_FOR_SUBMISSION", "PREPARE_FOR_SUBMISSION".lower()):
            return i
    return d["data"][0]


def step_check(aid):
    v = version(aid)
    build(aid)
    vb = call("GET", f"/v1/appStoreVersions/{v['id']}/build", quiet=True)
    print("Version build:", (vb or {}).get("data") and vb["data"]["attributes"]["version"])
    info = app_info(aid)
    for l in call("GET", f"/v1/appInfos/{info['id']}/appInfoLocalizations")["data"]:
        print("AppInfoLoc", l["attributes"]["locale"], json.dumps({k: l["attributes"].get(k) for k in ("name", "subtitle", "privacyPolicyUrl")}, ensure_ascii=False))
    for l in call("GET", f"/v1/appStoreVersions/{v['id']}/appStoreVersionLocalizations")["data"]:
        a = l["attributes"]
        sets = call("GET", f"/v1/appStoreVersionLocalizations/{l['id']}/appScreenshotSets?include=appScreenshots")
        counts = {s["attributes"]["screenshotDisplayType"]: len(s["relationships"]["appScreenshots"].get("data") or []) for s in sets["data"]}
        states = [i["attributes"].get("assetDeliveryState", {}).get("state") for i in sets.get("included", [])]
        want = META["locales"].get(a["locale"], {})
        print("VersionLoc", a["locale"], "promo_matches", a.get("promotionalText") == want.get("promotionalText"),
              "desc_matches", a.get("description") == want.get("description"), "desc", len(a.get("description") or ""), "kw", a.get("keywords"), "support", a.get("supportUrl"), "shots", counts, states)
    rd = call("GET", f"/v1/appStoreVersions/{v['id']}/appStoreReviewDetail", quiet=True)
    print("ReviewDetail:", json.dumps((rd or {}).get("data", {}).get("attributes"), ensure_ascii=False)[:300] if rd and rd.get("data") else None)
    ar = call("GET", f"/v1/appInfos/{info['id']}/ageRatingDeclaration", quiet=True)
    print("AgeRating:", json.dumps(ar["data"]["attributes"]) if ar else None)
    rs = call("GET", f"/v1/reviewSubmissions?filter[app]={aid}&limit=10")
    for s in rs["data"]:
        print(f"ReviewSubmission id={s['id']} {json.dumps(s['attributes'])}")


def step_meta(aid):
    v = version(aid)
    st = v["attributes"].get("appVersionState") or v["attributes"].get("appStoreState")
    if v["attributes"]["versionString"] != META["version"] and st not in ("PREPARE_FOR_SUBMISSION", "DEVELOPER_REJECTED"):
        sys.exit(f"Editable version is {v['attributes']['versionString']} ({st}), expected {META['version']}; run newversion first")
    vid = v["id"]  # an unsubmitted first version (e.g. the default "1.0") is renamed to META["version"] below
    b = build(aid)
    if b["attributes"]["processingState"] != "VALID":
        sys.exit("Build is not VALID yet")
    call("PATCH", f"/v1/appStoreVersions/{vid}", {"data": {"type": "appStoreVersions", "id": vid, "attributes": {
        "versionString": META["version"], "copyright": META["copyright"], "releaseType": META.get("releaseType", "MANUAL")}}})
    call("PATCH", f"/v1/appStoreVersions/{vid}/relationships/build", {"data": {"type": "builds", "id": b["id"]}})
    print(f"Version: versionString/copyright/releaseType={META.get('releaseType', 'MANUAL')}/build set")
    call("PATCH", f"/v1/apps/{aid}", {"data": {"type": "apps", "id": aid, "attributes": {
        "contentRightsDeclaration": META["contentRights"]}}})
    info = app_info(aid)
    call("PATCH", f"/v1/appInfos/{info['id']}", {"data": {"type": "appInfos", "id": info["id"], "relationships": {
        "primaryCategory": {"data": {"type": "appCategories", "id": META["primaryCategory"]}},
        "secondaryCategory": {"data": {"type": "appCategories", "id": META["secondaryCategory"]}}}}})
    print("Categories set")
    # age rating: everything "none"/false except healthOrWellnessTopics from metadata (medical research reference)
    ar = call("GET", f"/v1/appInfos/{info['id']}/ageRatingDeclaration")
    if ar:
        enums = {"alcoholTobaccoOrDrugUseOrReferences", "contests", "gamblingSimulated", "gunsOrOtherWeapons",
                 "medicalOrTreatmentInformation", "profanityOrCrudeHumor", "sexualContentGraphicAndNudity",
                 "sexualContentOrNudity", "horrorOrFearThemes", "matureOrSuggestiveThemes", "violenceCartoonOrFantasy",
                 "violenceRealisticProlongedGraphicOrSadistic", "violenceRealistic"}
        skip = {"kidsAgeBand", "ageRatingOverride", "ageRatingOverrideV2", "koreaAgeRatingOverride",
                "developerAgeRatingInfoUrl", "gracRatingClassificationNumber"}
        attrs = {}
        for k in ar["data"]["attributes"]:
            if k in skip:
                continue
            attrs[k] = "NONE" if k in enums else (k == "healthOrWellnessTopics" and bool(META.get("healthOrWellnessTopics")))
        attrs.pop("seventeenPlus", None)
        res = call("PATCH", f"/v1/ageRatingDeclarations/{ar['data']['id']}", {"data": {"type": "ageRatingDeclarations",
                   "id": ar["data"]["id"], "attributes": attrs}})
        print("Age rating:", json.dumps(res["data"]["attributes"]) if res else "FAILED")
    # app info localizations
    existing = {l["attributes"]["locale"]: l for l in call("GET", f"/v1/appInfos/{info['id']}/appInfoLocalizations")["data"]}
    for loc, d in META["locales"].items():
        attrs = {"name": d["name"], "subtitle": d["subtitle"], "privacyPolicyUrl": META["privacyPolicyUrl"]}
        for attempt in (attrs, dict(attrs, name=META["fallbackName"])):
            if loc in existing:
                r = call("PATCH", f"/v1/appInfoLocalizations/{existing[loc]['id']}", {"data": {"type": "appInfoLocalizations",
                         "id": existing[loc]["id"], "attributes": attempt}})
            else:
                r = call("POST", "/v1/appInfoLocalizations", {"data": {"type": "appInfoLocalizations",
                         "attributes": dict(attempt, locale=loc), "relationships": {"appInfo": {"data": {"type": "appInfos", "id": info["id"]}}}}})
                if r:
                    existing[loc] = r["data"]
            if r:
                print(f"AppInfoLoc {loc}: name={attempt['name']} subtitle={attempt['subtitle']}")
                break
            if attempt["name"] == META["fallbackName"]:
                break
            print(f"AppInfoLoc {loc}: retrying with fallback name {META['fallbackName']}")
    # version localizations
    vlocs = {l["attributes"]["locale"]: l for l in call("GET", f"/v1/appStoreVersions/{vid}/appStoreVersionLocalizations")["data"]}
    for loc, d in META["locales"].items():
        attrs = {"description": d["description"], "keywords": d["keywords"], "promotionalText": d["promotionalText"],
                 "supportUrl": META["supportUrl"]}
        if META.get("marketingUrl"):
            attrs["marketingUrl"] = META["marketingUrl"]
        if d.get("whatsNew") and META["version"] != "1.0.0":
            attrs["whatsNew"] = d["whatsNew"]
        if loc in vlocs:
            r = call("PATCH", f"/v1/appStoreVersionLocalizations/{vlocs[loc]['id']}", {"data": {"type": "appStoreVersionLocalizations",
                     "id": vlocs[loc]["id"], "attributes": attrs}})
        else:
            r = call("POST", "/v1/appStoreVersionLocalizations", {"data": {"type": "appStoreVersionLocalizations",
                     "attributes": dict(attrs, locale=loc), "relationships": {"appStoreVersion": {"data": {"type": "appStoreVersions", "id": vid}}}}})
        print(f"VersionLoc {loc}: {'ok' if r else 'FAILED'}")
    # review details
    rv = META["review"]
    rd = call("GET", f"/v1/appStoreVersions/{vid}/appStoreReviewDetail", quiet=True)
    if rd and rd.get("data"):
        r = call("PATCH", f"/v1/appStoreReviewDetails/{rd['data']['id']}", {"data": {"type": "appStoreReviewDetails",
                 "id": rd["data"]["id"], "attributes": rv}})
    else:
        r = call("POST", "/v1/appStoreReviewDetails", {"data": {"type": "appStoreReviewDetails", "attributes": rv,
                 "relationships": {"appStoreVersion": {"data": {"type": "appStoreVersions", "id": vid}}}}})
    print("Review details:", "ok" if r else "FAILED")


def upload(set_id, path):
    data = open(path, "rb").read()
    r = call("POST", "/v1/appScreenshots", {"data": {"type": "appScreenshots", "attributes": {
        "fileName": os.path.basename(path), "fileSize": len(data)},
        "relationships": {"appScreenshotSet": {"data": {"type": "appScreenshotSets", "id": set_id}}}}})
    if not r:
        return None
    sid = r["data"]["id"]
    for op in r["data"]["attributes"]["uploadOperations"]:
        chunk = data[op["offset"]:op["offset"] + op["length"]]
        hdrs = {h["name"]: h["value"] for h in op.get("requestHeaders") or []}
        u = requests.request(op["method"], op["url"], headers=hdrs, data=chunk)
        if u.status_code >= 300:
            print(f"ERROR upload chunk {path} -> {u.status_code} {u.text[:300]}")
            FAILED.append(f"upload {path}")
            return None
    call("PATCH", f"/v1/appScreenshots/{sid}", {"data": {"type": "appScreenshots", "id": sid, "attributes": {
        "uploaded": True, "sourceFileChecksum": hashlib.md5(data).hexdigest()}}})
    return sid


SHOT_TYPES = {"iphone": "APP_IPHONE_67", "ipad": "APP_IPAD_PRO_3GEN_129"}


def step_shots(aid):
    """Replace 6.9" iPhone and 13" iPad screenshots from appstore/screenshots/{iphone,ipad}/<locale>/."""
    v = version(aid)
    vlocs = {l["attributes"]["locale"]: l for l in call("GET", f"/v1/appStoreVersions/{v['id']}/appStoreVersionLocalizations")["data"]}
    pending = []
    for loc in META["locales"]:
        if loc not in vlocs:
            print(f"No version localization {loc}; run meta first")
            continue
        lid = vlocs[loc]["id"]
        sets = call("GET", f"/v1/appStoreVersionLocalizations/{lid}/appScreenshotSets?include=appScreenshots")
        for kind, dtype in SHOT_TYPES.items():
            folder = os.path.join(ROOT, "appstore", "screenshots", kind, META.get("screenshotFolders", {}).get(loc, loc))
            target = next((s for s in sets["data"] if s["attributes"]["screenshotDisplayType"] == dtype), None)
            if target:
                for old in target["relationships"]["appScreenshots"].get("data") or []:
                    call("DELETE", f"/v1/appScreenshots/{old['id']}")
            if not os.path.isdir(folder):
                print(f"skip {loc}/{kind}: no folder")
                continue
            if target:
                set_id = target["id"]
            else:
                r = call("POST", "/v1/appScreenshotSets", {"data": {"type": "appScreenshotSets", "attributes": {
                    "screenshotDisplayType": dtype}, "relationships": {"appStoreVersionLocalization": {
                    "data": {"type": "appStoreVersionLocalizations", "id": lid}}}}})
                if not r:
                    continue
                set_id = r["data"]["id"]
            for f in sorted(x for x in os.listdir(folder) if x.endswith(".png")):
                sid = upload(set_id, os.path.join(folder, f))
                print(f"Uploaded {loc}/{kind}/{f} -> {sid}")
                if sid:
                    pending.append((loc, f"{kind}/{f}", sid))
    for _ in range(40):
        left = []
        for loc, f, sid in pending:
            st = call("GET", f"/v1/appScreenshots/{sid}")["data"]["attributes"].get("assetDeliveryState", {})
            if st.get("state") == "FAILED":
                print(f"ERROR screenshot {loc}/{f} FAILED: {st.get('errors')}")
                FAILED.append(f"screenshot {loc}/{f}")
            elif st.get("state") != "COMPLETE":
                left.append((loc, f, sid))
        pending = left
        if not pending:
            break
        time.sleep(6)
    print("Screenshots still processing:", [(l, f) for l, f, _ in pending])


def step_newversion(aid):
    d = call("GET", f"/v1/apps/{aid}/appStoreVersions?filter[platform]=IOS&filter[versionString]={META['version']}&limit=5")
    if d and d["data"]:
        print(f"Version {META['version']} exists id={d['data'][0]['id']}")
        return
    r = call("POST", "/v1/appStoreVersions", {"data": {"type": "appStoreVersions", "attributes": {
        "platform": "IOS", "versionString": META["version"], "copyright": META["copyright"], "releaseType": "MANUAL"},
        "relationships": {"app": {"data": {"type": "apps", "id": aid}}}}})
    if not r:
        sys.exit("Could not create the new version")
    print(f"Created version {META['version']} id={r['data']['id']}")
    time.sleep(5)
    version(aid)


def step_cancel(aid):
    """Remove the version from review: cancel the open review submission, wait until the version is editable."""
    rs = call("GET", f"/v1/reviewSubmissions?filter[app]={aid}&filter[platform]=IOS&limit=10")
    for s in rs["data"]:
        st = s["attributes"]["state"]
        print(f"ReviewSubmission {s['id']} state={st}")
        if st in ("WAITING_FOR_REVIEW", "IN_REVIEW", "UNRESOLVED_ISSUES"):
            r = call("PATCH", f"/v1/reviewSubmissions/{s['id']}", {"data": {"type": "reviewSubmissions", "id": s["id"],
                     "attributes": {"canceled": True}}})
            print("Cancel ->", r and r["data"]["attributes"]["state"])
    for _ in range(40):
        v = version(aid)
        st = v["attributes"].get("appVersionState") or v["attributes"].get("appStoreState")
        if st in ("PREPARE_FOR_SUBMISSION", "DEVELOPER_REJECTED", "READY_FOR_REVIEW"):
            print("EDITABLE:", st)
            return
        time.sleep(15)
    sys.exit("Version did not become editable in 10 minutes")


def step_submit(aid):
    v = version(aid)
    vid = v["id"]
    rs = call("GET", f"/v1/reviewSubmissions?filter[app]={aid}&filter[platform]=IOS&limit=10")
    sub = None
    for s in rs["data"]:
        if s["attributes"]["state"] in ("READY_FOR_REVIEW",):
            sub = s
    if not sub:
        r = call("POST", "/v1/reviewSubmissions", {"data": {"type": "reviewSubmissions", "attributes": {"platform": "IOS"},
                 "relationships": {"app": {"data": {"type": "apps", "id": aid}}}}})
        if not r:
            sys.exit("Could not create review submission")
        sub = r["data"]
    print(f"ReviewSubmission {sub['id']} state={sub['attributes']['state']}")
    items = call("GET", f"/v1/reviewSubmissions/{sub['id']}/items?include=appStoreVersion")
    have = any(((i["relationships"].get("appStoreVersion") or {}).get("data") or {}).get("id") == vid for i in items["data"])
    if not have:
        r = call("POST", "/v1/reviewSubmissionItems", {"data": {"type": "reviewSubmissionItems", "relationships": {
            "reviewSubmission": {"data": {"type": "reviewSubmissions", "id": sub["id"]}},
            "appStoreVersion": {"data": {"type": "appStoreVersions", "id": vid}}}}})
        if not r:
            sys.exit("Could not add the version to the review submission (see error above)")
    r = call("PATCH", f"/v1/reviewSubmissions/{sub['id']}", {"data": {"type": "reviewSubmissions", "id": sub["id"],
             "attributes": {"submitted": True}}})
    if r:
        print(f"SUBMITTED: reviewSubmission {sub['id']} state={r['data']['attributes']['state']}")
    time.sleep(10)
    version(aid)


def step_release(aid):
    """Release the approved version that waits in PENDING_DEVELOPER_RELEASE. Never releases anything else."""
    d = call("GET", f"/v1/apps/{aid}/appStoreVersions?filter[platform]=IOS&limit=10")
    ready = [v for v in d["data"] if (v["attributes"].get("appVersionState") or v["attributes"].get("appStoreState"))
             in ("PENDING_DEVELOPER_RELEASE", "PENDING_RELEASE")]
    if not ready:
        version(aid)
        sys.exit("No version waits for developer release; nothing released")
    v = ready[0]
    print(f"Releasing {v['attributes']['versionString']} id={v['id']}")
    r = call("POST", "/v1/appStoreVersionReleaseRequests", {"data": {"type": "appStoreVersionReleaseRequests",
             "relationships": {"appStoreVersion": {"data": {"type": "appStoreVersions", "id": v["id"]}}}}})
    print("RELEASE REQUEST:", r and r["data"]["id"])
    time.sleep(15)
    version(aid)


def step_autorelease(aid):
    """Set the current version to go live automatically once approved (owner OK required)."""
    v = version(aid)
    r = call("PATCH", f"/v1/appStoreVersions/{v['id']}", {"data": {"type": "appStoreVersions", "id": v["id"],
             "attributes": {"releaseType": "AFTER_APPROVAL"}}})
    print("AUTORELEASE:", bool(r))
    version(aid)


def step_extras(aid):
    """Read-only checks: price (free), availability (CHN off), build export compliance."""
    ps = call("GET", f"/v1/apps/{aid}/appPriceSchedule?include=manualPrices,baseTerritory", quiet=True)
    if ps:
        for i in ps.get("included", []):
            print("Price item", i["type"], i["id"][:60], json.dumps(i.get("attributes"))[:200])
    av, ts = _territories(aid)
    on = sorted(_code(t) for t in ts if t["attributes"].get("available"))
    print("AVAILABLE territories:", len(on), "CHN available:", "CHN" in on)
    b = build(aid)
    print("Build usesNonExemptEncryption:", b["attributes"].get("usesNonExemptEncryption"))


EU_EEA = "AUT BEL BGR HRV CYP CZE DNK EST FIN FRA DEU GRC HUN IRL ITA LVA LTU LUX MLT NLD POL PRT ROU SVK SVN ESP SWE ISL LIE NOR".split()
NEW_TERRITORIES = ["JPN", "KOR"] + EU_EEA + ["GBR", "CHE"]


def _territories(aid):
    av = call("GET", f"/v1/apps/{aid}/appAvailabilityV2")
    if not av:
        return None, []
    out, url = [], f"/v2/appAvailabilities/{av['data']['id']}/territoryAvailabilities?limit=200&include=territory"
    while url:
        d = call("GET", url)
        out += d["data"]
        nxt = d.get("links", {}).get("next")
        url = nxt.replace(API, "") if nxt else None
    return av, out


def _code(t):
    return t["relationships"]["territory"]["data"]["id"]


def step_territories(aid):
    """List where the app is available, with any content status (e.g. TRADER_STATUS_NOT_PROVIDED)."""
    av, ts = _territories(aid)
    on = [t for t in ts if t["attributes"].get("available")]
    print("AVAILABLE:", len(on), sorted(_code(t) for t in on))
    for t in ts:
        if _code(t) in NEW_TERRITORIES or t["attributes"].get("available"):
            print(" ", _code(t), json.dumps(t["attributes"]))


def step_addterr(aid):
    """Make the app available in NEW_TERRITORIES (owner OK required: 2026-12-05 “一起”)."""
    av, ts = _territories(aid)
    for t in ts:
        if _code(t) in NEW_TERRITORIES and not t["attributes"].get("available"):
            r = call("PATCH", f"/v1/territoryAvailabilities/{t['id']}",
                     {"data": {"type": "territoryAvailabilities", "id": t["id"], "attributes": {"available": True}}})
            print("ENABLE", _code(t), bool(r))
    step_territories(aid)


if __name__ == "__main__":
    steps = (sys.argv[1] if len(sys.argv) > 1 else "check").split(",")
    a = app()
    for s in steps:
        print(f"===== {s} =====")
        globals()["step_" + s.strip()](a["id"])
    if FAILED:
        print("FAILED calls:", FAILED)
        sys.exit(1)
