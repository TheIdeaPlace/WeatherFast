#!/usr/bin/env python3
"""One-off: WeatherFast 1.6.3 (6) to the App Store as 1.6.3.6. Not for main.

  look     read-only: versions, submissions, build 6
  prepare  make the 1.6.3.6 version record with the What's New text and build 6; submits nothing
  submit   send 1.6.3.6 for review, once, after checking it all again
"""
import hashlib, json, sys, time
from pathlib import Path
import asc

VERSION, BUILD, LABEL = "1.6.3", "6", "1.6.3.6"
NOTES = (Path(__file__).parents[1] / "ReleaseNotes/AppStore-1.6.3-WhatsNew.txt").read_text().strip()


def get(path, ok404=False, **query):
    st, j = asc.api("GET", path, query=query or None)
    if ok404 and st == 404:
        return {"data": None}
    if st != 200:
        raise SystemExit(f"GET {path} failed ({st}): {json.dumps(j)}")
    return j


def sha(s):
    return hashlib.sha256((s or "").encode()).hexdigest()[:12]


def versions(app):
    j = get(f"/v1/apps/{app}/appStoreVersions", limit=10, include="build")
    inc = {(x["type"], x["id"]): x["attributes"] for x in j.get("included", [])}
    out = []
    for v in j["data"]:
        b = (v["relationships"].get("build", {}).get("data") or {}).get("id")
        out.append((v["id"], v["attributes"], b, inc.get(("builds", b), {})))
    return out


def texts(vid):
    return {x["attributes"]["locale"]: (x["id"], x["attributes"])
            for x in get(f"/v1/appStoreVersions/{vid}/appStoreVersionLocalizations", limit=50)["data"]}


def shots(loc_id):
    out = {}
    for s in get(f"/v1/appStoreVersionLocalizations/{loc_id}/appScreenshotSets", limit=50)["data"]:
        pics = get(f"/v1/appScreenshotSets/{s['id']}/appScreenshots", limit=50)["data"]
        out[s["attributes"]["screenshotDisplayType"]] = [p["attributes"].get("sourceFileChecksum") for p in pics]
    return out


def submissions(app):
    out = []
    for s in get("/v1/reviewSubmissions", **{"filter[app]": app, "limit": 50})["data"]:
        if s["attributes"]["state"] == "COMPLETE":
            continue
        items = get(f"/v1/reviewSubmissions/{s['id']}/items", include="appStoreVersion", limit=20)
        held = [(i["attributes"]["state"], (i["relationships"].get("appStoreVersion", {}).get("data") or {}).get("id"))
                for i in items["data"]]
        out.append((s["id"], s["attributes"], held))
    return out


def show_version(vid, a, bid, b, full=True):
    print(f"\n-- {a['versionString']} [{a.get('platform')}] {a.get('appVersionState')} / {a.get('appStoreState')}")
    print(f"   id {vid}  release {a.get('releaseType')} at {a.get('earliestReleaseDate')}  created {a.get('createdDate')}  build {b.get('version')} ({bid})")
    if not full:
        return
    for loc, (lid, t) in texts(vid).items():
        print(f"   {loc}: description {len(t.get('description') or '')} chars {sha(t.get('description'))}, keywords {sha(t.get('keywords'))}, "
              f"promo {sha(t.get('promotionalText'))}, support {t.get('supportUrl')}, marketing {t.get('marketingUrl')}")
        print(f"   {loc} screenshots: " + ", ".join(f"{k} {len(p)}" for k, p in sorted(shots(lid).items())))
        print(f"   {loc} What's New: {t.get('whatsNew')!r}")
    phased = get(f"/v1/appStoreVersions/{vid}/appStoreVersionPhasedRelease", ok404=True).get("data")
    print("   phased release:", phased and phased["attributes"])
    # Presence only: this log is public.
    detail = get(f"/v1/appStoreVersions/{vid}/appStoreReviewDetail", ok404=True).get("data")
    print("   review contact filled in:", detail and {k: bool(v) for k, v in detail["attributes"].items()})


def look():
    app = asc.find_app()
    print("app", app)
    vs = versions(app)
    for i, v in enumerate(vs):
        show_version(*v, full=i < 2)
    print("\n== open review submissions ==")
    for s in submissions(app):
        print("  ", s)
    b = asc.find_build(app, VERSION, BUILD)
    if not b:
        raise SystemExit("build not found")
    a = get(f"/v1/builds/{b['id']}")["data"]["attributes"]
    print("\n== build 6 ==\n  ", b["id"], {k: a.get(k) for k in
          ("version", "processingState", "expired", "expirationDate", "uploadedDate", "usesNonExemptEncryption", "minOsVersion", "buildAudienceType")})
    print("\n== app info ==")
    for i in get(f"/v1/apps/{app}/appInfos")["data"]:
        at = i["attributes"]
        print("  ", i["id"], at.get("appStoreState"), at.get("state"), at.get("appStoreAgeRating"))
        for l in get(f"/v1/appInfos/{i['id']}/appInfoLocalizations")["data"]:
            x = l["attributes"]
            print("    ", x["locale"], x["name"], "|", x.get("subtitle"), "|", x.get("privacyPolicyUrl"))
    print(f"\nNew text: {len(NOTES)} chars {sha(NOTES)}")


KEEP = ("description", "keywords", "promotionalText", "supportUrl", "marketingUrl")


def write(method, path, body, ok=(200, 201, 204)):
    # No automatic retry: after an unclear answer, read the state before doing anything else.
    st, j = asc.api(method, path, body=body, retries=1)
    print(f"   {method} {path.split('/')[2]}: {st}")
    if st not in ok:
        raise SystemExit(f"{method} {path} failed ({st}): {json.dumps(j, indent=1)}")
    return j.get("data")


def state_of(app):
    vs = versions(app)
    mine = [v for v in vs if v[1]["versionString"] == LABEL]
    live = [v for v in vs if v[1]["appVersionState"] == "READY_FOR_DISTRIBUTION"][0]
    other = [v for v in vs if v[1]["versionString"] != LABEL and v[1]["appVersionState"] not in
             ("READY_FOR_DISTRIBUTION", "REPLACED_WITH_NEW_VERSION")]
    if other:
        raise SystemExit(f"another version is pending: {[(v[1]['versionString'], v[1]['appVersionState']) for v in other]}")
    if live[1]["versionString"] != "1.6.2.4":
        raise SystemExit(f"live version is {live[1]['versionString']}, not 1.6.2.4")
    b = asc.find_build(app, VERSION, BUILD)
    at = get(f"/v1/builds/{b['id']}")["data"]["attributes"]
    if at["processingState"] != "VALID" or at["expired"]:
        raise SystemExit("build 6 is not usable")
    return live, (mine[0] if mine else None), b["id"]


def problems(live, mine, build):
    """Everything that isn't as agreed: text, label, build, release, and all else as in the live version."""
    bad = []
    a = mine[1]
    if a["releaseType"] != "AFTER_APPROVAL" or a.get("earliestReleaseDate"):
        bad.append(f"release {a['releaseType']} {a.get('earliestReleaseDate')}")
    if mine[2] != build:
        bad.append(f"build {mine[2]}")
    if a.get("copyright") != live[1].get("copyright"):
        bad.append(f"copyright {a.get('copyright')!r}, live {live[1].get('copyright')!r}")
    old, new = texts(live[0]), texts(mine[0])
    if set(old) != set(new):
        bad.append(f"languages {sorted(new)}, live {sorted(old)}")
    for loc in set(old) & set(new):
        if (new[loc][1].get("whatsNew") or "").strip() != NOTES:
            bad.append(f"{loc} What's New differs")
        bad += [f"{loc} {k} differs" for k in KEEP if (new[loc][1].get(k) or None) != (old[loc][1].get(k) or None)]
        o, n = shots(old[loc][0]), shots(new[loc][0])
        if o != n:
            bad.append(f"{loc} screenshots {({k: len(v) for k, v in n.items()})}, live {({k: len(v) for k, v in o.items()})}")
    o, n = (get(f"/v1/appStoreVersions/{v}/appStoreReviewDetail", ok404=True).get("data") for v in (live[0], mine[0]))
    if (o and o["attributes"]) != (n and n["attributes"]):
        bad.append("review contact differs from the live version's")
    return bad


def prepare():
    app = asc.find_app()
    if submissions(app):
        raise SystemExit(f"a review submission is open: {submissions(app)}")
    live, mine, build = state_of(app)
    if not mine:
        write("POST", "/v1/appStoreVersions", {"data": {
            "type": "appStoreVersions",
            "attributes": {"platform": "IOS", "versionString": LABEL, "releaseType": "AFTER_APPROVAL"},
            "relationships": {"app": {"data": {"type": "apps", "id": app}},
                              "build": {"data": {"type": "builds", "id": build}}}}})
        time.sleep(10)
        live, mine, build = state_of(app)
    if mine[1]["appVersionState"] != "PREPARE_FOR_SUBMISSION":
        raise SystemExit(f"{LABEL} is {mine[1]['appVersionState']}")
    for loc, (lid, t) in texts(mine[0]).items():
        if loc == "en-US" and (t.get("whatsNew") or "").strip() != NOTES:
            write("PATCH", f"/v1/appStoreVersionLocalizations/{lid}", {"data": {
                "type": "appStoreVersionLocalizations", "id": lid, "attributes": {"whatsNew": NOTES}}})
    live, mine, build = state_of(app)
    show_version(*mine)
    print("\nNot as agreed:", problems(live, mine, build) or "nothing")
    print("Nothing was submitted.")


def submit():
    app = asc.find_app()
    if submissions(app):
        raise SystemExit(f"a review submission is already there: {submissions(app)}")
    live, mine, build = state_of(app)
    if not mine or mine[1]["appVersionState"] != "PREPARE_FOR_SUBMISSION":
        raise SystemExit(f"{LABEL} isn't ready to submit: {mine and mine[1]['appVersionState']}")
    bad = problems(live, mine, build)
    if bad:
        raise SystemExit(f"not as agreed: {bad}")
    sub = write("POST", "/v1/reviewSubmissions", {"data": {
        "type": "reviewSubmissions", "attributes": {"platform": "IOS"},
        "relationships": {"app": {"data": {"type": "apps", "id": app}}}}})["id"]
    write("POST", "/v1/reviewSubmissionItems", {"data": {
        "type": "reviewSubmissionItems",
        "relationships": {"reviewSubmission": {"data": {"type": "reviewSubmissions", "id": sub}},
                          "appStoreVersion": {"data": {"type": "appStoreVersions", "id": mine[0]}}}}})
    write("PATCH", f"/v1/reviewSubmissions/{sub}", {"data": {
        "type": "reviewSubmissions", "id": sub, "attributes": {"submitted": True}}})
    time.sleep(15)
    look()


if __name__ == "__main__":
    {"look": look, "prepare": prepare, "submit": submit}[sys.argv[1]]()
