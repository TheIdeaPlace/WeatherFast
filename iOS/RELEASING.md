# iOS Releasing — TestFlight & App Store (READ THIS FIRST)

Canonical guide for shipping FastWeather iOS. If you are an AI or a new
contributor, read this before touching any release step — it encodes several
things that cost real time to discover.

---

## ⛔ GOLDEN RULE: never build App Store binaries on this Mac

**This development Mac runs a _beta_ macOS.** Apple rejects any App Store binary
built on a beta OS/SDK as **`INVALID_BINARY`** — no matter which Xcode you
select. Pinning the released `Xcode.app` does **not** help; the operating system
itself is the disqualifier. (Builds 4 and 5 were both rejected this way before
we understood it.)

- **App Store (public) builds → MUST come from GitHub Actions** (`ios-release.yml`),
  which runs on a GitHub-hosted **released**-macOS runner.
- **TestFlight builds → local is fine.** TestFlight accepts beta-OS binaries;
  the App Store review does not.

How to tell if a machine is on beta macOS: `sw_vers -buildVersion`. A build
number ending in a **lowercase letter** (e.g. `26A5378j`) is a beta seed; a
released build ends in a **digit** (e.g. `24A335`). The CI workflow has a guard
that aborts if its runner is somehow on a beta OS.

---

## Cutting an App Store release (the runbook)

1. **Bump the build number** (and marketing version if needed) in
   `FastWeather.xcodeproj/project.pbxproj`, commit to `main`. Build numbers must
   be **unique and increasing** per marketing version; a rejected build's number
   is spent — go to the next one.
2. **Trigger the cloud build** (released-macOS runner builds + uploads):
   ```bash
   gh workflow run ios-release.yml -f build_number=<N>
   # optional: -f marketing_version=1.5.9   (leave off to keep the project's value)
   # trial run: -f upload=false   (builds, signs and validates; uploads nothing)
   gh run watch $(gh run list --workflow=ios-release.yml -L1 --json databaseId --jq '.[0].databaseId')
   ```
3. **Wait for the run to succeed.** It archives, exports, and uploads to App
   Store Connect. The build then processes for a few minutes (→ `VALID`).
4. **Attach the build to the App Store version and submit for review** — see
   [App Store submission flow](#app-store-submission-flow-via-ascpy) below.

That's it. Do **not** run a local `xcodebuild archive` for an App Store build.

---

## Versioning rules (learned the hard way)

- **Binary version** — `CFBundleShortVersionString` / `MARKETING_VERSION` must be
  **at most three integers**. `1.5.8.5` is rejected at upload (`error 90060`).
  Keep the binary at `1.5.8`.
- **Store label** — `appStoreVersions.versionString` MAY be four parts and does
  **not** have to equal the binary version. Kelly's convention labels the store
  version `X.Y.Z.build` (e.g. **`1.5.8.5`** for build 5) while the binary stays
  `1.5.8`. Set that label on the version record (see `rename_appstore_version`),
  not in the project.
- So a typical cycle: binary `1.5.8` / build `6`, store label `1.5.8.6`.

---

## Credentials & tooling (all OUTSIDE the repo)

Nothing secret is committed. Apple signing credentials live in Kelly's **signing
kit**, kept in the Azure Key Vault `theideaplace-kit`. The guide to it is
[`signing/README.md`](https://github.com/kellylford/The-Idea-Place-Projects/blob/main/signing/README.md)
in the projects repo; read that for anything about keys, certificates or renewals.

On a Mac the kit is the folder `~/.signing-kit/` (never in git). Restore it from
the vault on a new Mac with
`python3 <projects repo>/signing/sync-secrets.py pull-kit`. What a local release
uses from it:

- `asc-api-key.p8`: the App Store Connect API key, key ID `38ANZ53D9L` (Admin).
  The issuer ID is `d36bb41d-a198-401d-b36c-2e4fd15163e1`. Both identifiers are
  also in the projects repo's `signing/repos.json`.
- `apple-distribution.p12`: the Apple Distribution certificate, with its password
  in the macOS Keychain (service `signing-kit`). Local TestFlight builds use
  automatic signing, so they don't read this file; it's the source of the CI
  secret.

- `weatherkit.json` and the WeatherKit key it names (`AuthKey_<keyid>.p8`): used
  only by the data tools in `tools/datatesting`, not by releases.

`~/.fastweather-keys/` is retired. Don't put keys back in it, and don't copy keys into
`~/.appstoreconnect/private_keys/`: `release-testflight.sh` points `altool` at the
kit's key itself. The `.p8` that lived there, `Y83SZ2YWY2`, is the WeatherKit key,
not an App Store Connect key, and it still works; it's in the kit now.

`scripts/asc.py` is the App Store Connect REST client (signs its own ES256 JWT with
the `cryptography` lib). It reads the kit's key the same way `release-testflight.sh`
does (`ASC_KEY_PATH`, `ASC_KEY_ID`, `ASC_ISSUER_ID`, with the same defaults), and
`release-testflight.sh` uses it unless `ASC_PY` names another copy, and checks before
uploading that `python3` has the library it needs (`pip3 install --user cryptography`
on a new Mac). Its subcommands:
```bash
python3 scripts/asc.py check       # read-only: sign in and look up WeatherFast
python3 scripts/asc.py probe       # auth check — list visible apps
python3 scripts/asc.py discover    # app id, recent builds, beta group ids
python3 scripts/asc.py certificates   # read-only: count the account's signing certificates
python3 scripts/asc.py testflight --version 1.5.8 --build 6 \
        --notes-file scripts/RELEASE_NOTES.txt --groups "Internal test,External"
```
For one-off calls: `import asc; asc.api(method, path, body=, query=)`.

### GitHub Actions secrets
`ios-release.yml` reads `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_P8_BASE64`,
`DIST_CERT_P12_BASE64` and `DIST_CERT_PASSWORD`. These are **TheIdeaPlace
organization secrets**, shared with WeatherFast and Scores, and set from the kit
by `sync-secrets.py --apply` in the projects repo. Don't set them on this repo by
hand: a repo secret with the same name overrides the organization one. After a
certificate renewal, follow "Renewing an Apple certificate" in `signing/README.md`.

`AIRNOW_API_KEY` (optional) is a repo secret that is still set by hand, since
it isn't a signing secret. Run `gh secret set AIRNOW_API_KEY` in the Terminal app
and paste the key when asked, so it never lands in a transcript. Open-Meteo needs
no key: the app uses the free API (issue #195).

---

## Scripts in this folder

| Script | Purpose |
|--------|---------|
| `.github/workflows/ios-release.yml` (repo root) | **App Store build** on a released-macOS runner. The only correct way to build for the App Store from this environment. |
| `scripts/release-testflight.sh` | **Local TestFlight** pipeline. `--upload-only` = build+upload only; `--wire-only --version X --build Y` = skip build, just wire an already-uploaded build (notes + groups + beta review). **Do not use for App Store** — see the golden rule. |
| `scripts/release_signing.py` | Used by `ios-release.yml`: signs the archive without a development certificate, and checks the exported app's signature and entitlements. |
| `scripts/setup-release-secrets.sh` | Retired. Prints where the signing secrets come from now (`sync-secrets.py`) and sets nothing. Kept so the old Desktop launcher doesn't just fail. |
| `scripts/ExportOptions.plist` | App Store export options (method `app-store-connect`, automatic signing, team). |
| `scripts/RELEASE_NOTES.txt` | Working TestFlight "What to Test" text. |

---

## App Store submission flow (via `asc.py`)

After the cloud build is uploaded and `VALID`. Helper functions in `asc.py`;
the raw REST endpoints are noted so this works even without the client.

1. **Find the build id**: `find_build(app, "1.5.8", "6")` — note `Build.version`
   is the build number; the `1.5.8` comes from `preReleaseVersion.version`.
   ⚠️ ASC **sparse fieldsets drop relationships**: request
   `fields[builds]=version,processingState,preReleaseVersion` or the
   `preReleaseVersion` link is omitted and the version can't be matched.
2. **Prepare the version record** (`GET /v1/apps/{app}/appStoreVersions`):
   - Reuse the pending version (it holds the release notes). If its label needs
     to change, `rename_appstore_version(vid, "1.5.8.6")`
     (`PATCH /v1/appStoreVersions/{vid}` → `versionString`). Renaming preserves
     the `appStoreVersionLocalizations` (release notes / whatsNew).
3. **Attach the build**: `attach_build_to_appstore_version(vid, build_id)`
   (`PATCH /v1/appStoreVersions/{vid}/relationships/build`). This moves the
   version `INVALID_BINARY` → `PREPARE_FOR_SUBMISSION`.
4. **Clear stale submissions**: a version stays locked to a prior submission. If
   `add_review_item` returns `409 ITEM_PART_OF_ANOTHER_SUBMISSION`, cancel the old
   one: `cancel_review_submission(id)` (`PATCH …/reviewSubmissions/{id}` →
   `canceled:true`). A rejected submission shows `state=UNRESOLVED_ISSUES` with
   its item `REJECTED`.
5. **Create → add → submit**:
   - `create_review_submission(app)` → `POST /v1/reviewSubmissions` (platform IOS + app)
   - `add_review_item(sub, vid)` → `POST /v1/reviewSubmissionItems`
     (**retry for ~10-20s** while the cancel from step 4 propagates)
   - `submit_review_submission(sub)` → `PATCH …/reviewSubmissions/{sub}` `submitted:true`
6. **Verify**: version state should read `WAITING_FOR_REVIEW`.

---

## TestFlight (local build is OK)

**From GitHub, internal testers only:** give `ios-release.yml` a What to Test file, and it
adds the uploaded build to **Internal test** with those notes. It needs no Mac and no signing kit:
```bash
gh workflow run ios-release.yml -f build_number=<N> \
    -f internal_notes_file=iOS/ReleaseNotes/TestFlight-<X.Y.Z>-build<N>-ReleaseNotes.txt
```

**From this Mac:**

```bash
cd iOS
scripts/release-testflight.sh --notes scripts/RELEASE_NOTES.txt
```
Builds, uploads, sets the What-to-Test notes, assigns the **Internal test** and
**External** beta groups, and submits external Beta App Review. Internal testers
get it immediately; external testers after beta review. It needs the kit's key
at `~/.signing-kit/asc-api-key.p8` (see Credentials above). Run
`python3 scripts/asc.py discover` to see group ids. See
`scripts/RELEASE.md` for flag details.

---

## Gotchas that already bit us (don't rediscover them)

- **Beta macOS ⇒ invalid App Store binary.** The whole reason `ios-release.yml`
  exists. (Golden rule above.)
- **`CFBundleShortVersionString` ≤ 3 integers** at the binary level; the 4-part
  label goes on the store version record only.
- **OpenSSL 3 cannot read a Keychain-exported `.p12`** (legacy encryption) — it
  false-fails "password wrong." Verify/import with Apple's `security` tool
  instead (that's also what the CI runner uses). `sync-secrets.py kit` checks
  the kit's certificates and passwords for you.
- **`GROUPS` is a reserved bash array** (the user's group IDs). A shell var named
  `GROUPS` silently becomes `20` (the `staff` gid) on macOS. Name it anything
  else (`BETA_GROUPS`).
- **macOS default bash is 3.2** and `sed` is BSD (no `\b`). Scripts target that.
- **ASC sparse fieldsets drop relationships** unless the relationship name is in
  `fields[...]`.
- **Build numbers are single-use.** Rejected build 4 → had to go to 5 → 6.
