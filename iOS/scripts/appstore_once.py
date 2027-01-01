#!/usr/bin/env python3
"""One-off: WeatherFast 1.6.3 (6) to the App Store as 1.6.3.6. Not for main.

  look    read-only: versions, submissions, build 6
"""
import difflib, hashlib, json, sys, time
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


if __name__ == "__main__":
    {"look": look}[sys.argv[1]]()
