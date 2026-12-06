# OiOi Earth Watch · OiOi 地球瞭望 · OiOi 地球ウォッチ

A calm, live view of the planet for iPhone and iPad: ships (AIS), satellites computed on device (SGP4),
earthquakes, global events, official live-news channels, government traffic cameras and day/night — all
from free public data. Native SwiftUI · iOS 17+ · MapLibre Native (Metal) · 16 languages (incl. Arabic and
Hebrew right-to-left). Bundle `com.oioiacademy.earthwatch`.

Based on the web project [simplifaisoul/osiris](https://github.com/simplifaisoul/osiris) (MIT) — see
THIRD_PARTY_NOTICES.md. Code: MIT (LICENSE). App icon, brand mark and the OiOi capybara: all rights
reserved (ART_LICENSE.md).

## 1.0 scope
- **No account, no sign-in, no push, no server required.** Favourites and watched regions are stored on the
  device (`Services/LocalLibrary.swift`). Region earthquake notifications are planned for a later version.
- **Direct public sources** (`Packages/EarthWatchCore/Sources/EarthWatchCore/DirectSources.swift`): USGS,
  CelesTrak, GDELT (15-min export ZIP, pure-Swift inflate), Fintraffic Digitraffic AIS (Baltic Sea, no key),
  seven government traffic-camera APIs, broadcasters' official channel links.
- **Optional Worker** (`worker/`, Cloudflare): set `EW_API_BASE_URL` (Config/Secrets.xcconfig or the repository
  variable) to use it; it adds air lanes and caching. Not deployed. aisstream.io code is kept but off.
- **Not in 1.0:** submarine cables (TeleGeography data is CC BY-NC-SA, non-commercial), worldwide AIS.
- Privacy: Data Not Collected (`Config/PrivacyInfo.xcprivacy`, `docs/privacy-policy.md`).

## Build (on a Mac)
```sh
brew install xcodegen
python3 tools/build_strings.py --check     # String Catalog (16 languages) in sync
xcodegen generate && open EarthWatch.xcodeproj
```
CI (`.github/workflows/ci.yml`): Core tests on Linux, strings, simulator build + tests, Worker tests.
TestFlight (`.github/workflows/ios-testflight.yml`): push a tag `ios-v*` → fastlane signs with the OiOi
distribution certificate (repository secrets only) and uploads to TestFlight **internal** testing.
`asc-testflight.yml` (manual) shows build status / re-invites the internal tester. Nothing here submits for review.

Live check of the public sources (Linux or macOS): `EW_LIVE=1 swift test --package-path Packages/EarthWatchCore`.

## Layout
| path | what |
|---|---|
| `Packages/EarthWatchCore` | pure Swift, **builds and tests on Linux**: SGP4, terminator, motion, spatial index/diff/clustering, parsers, direct sources, inflate, ship store, layer catalog, frame policy, search, languages |
| `EarthWatch/App` | entry, AppModel (layers, selection, device conditions), root layout (iPhone drawer / iPad sidebar) |
| `EarthWatch/Map` | MapLibre wrapper, renderer (display-link motion loop), style, features & glyphs |
| `EarthWatch/Services` | LiveData (Worker or direct mode), optional Worker client (ETag), snapshot cache, LocalLibrary |
| `EarthWatch/Features` | Home, Detail cards, Layers, Search, Saved (favourites + watched regions), Settings/About |
| `Config` | Info.plist, PrivacyInfo.xcprivacy, xcconfig |
| `tools` | 16-language string table + generator/checker, CI helpers |
| `worker` | optional Cloudflare Worker (TypeScript) |
| `docs` | privacy policy / support drafts, data sources, camera whitelist |

## Adding a language (e.g. Portuguese-Portugal)
1. `tools/strings_table.py`: add the code to `LANGS`; add one column to every row in `tools/strings/*.py`.
2. `Config/Info.plist` → `CFBundleLocalizations`; `EarthWatchCore/Satellites.swift` → `AppLanguages.all` (and `rightToLeft` if RTL).
3. `python3 tools/build_strings.py` (fails loudly on any missing key or placeholder mismatch).

## 3D globe
Since build 7 the app links the MapLibre Native **globe pre-release `2026.11.2-globe`** (maplibre-native PR #4533)
and `EW_GLOBE_ENABLED = YES`: the style sets `"projection": {"type": "globe"}` (plus a `sky` atmosphere), the app
opens on the globe, spins it slowly while idle (any touch stops it), uses `isCoordinateOccluded` for taps and the
"behind the globe" pill, and a frame-rate watchdog (EarthWatchCore `FrameRateMonitor`) switches to the flat map when
the device stays below ~24 fps while the camera moves. The 3D/2D button and Settings remember the choice.
To go back to stable 2D: `exactVersion: 7.1.0` in `project.yml` and `EW_GLOBE_ENABLED = NO`.
`GlobeAppTests` (app-hosted) loads the globe style with every layer on and switches flat ↔ globe in CI.

## Screenshots
`.github/workflows/screenshots.yml` (manual) builds for the simulator and captures iPhone + iPad, RTL (ar/he),
long languages and large Dynamic Type via launch arguments (`-ewScreenshot YES -ewOpen layers|search|settings|onboarding|iss
-ewCamera lat,lon,zoom -ewLayers a,b -ewProjection globe|flat`).

## Smoothness implementation (where to look)
- 120 Hz: `CADisableMinimumFrameDurationOnPhone`, `MapRenderer.applyFramePlan()` (CAFrameRateRange + MLNMapView fps) driven by `FramePolicy` (Core).
- Interpolation: `TrackedMotion` (Core) — dead reckoning + blend-from-drawn-position, never jumps.
- Incremental: sources replaced only on `LiveData.versions` change; `SnapshotDiff` (Core).
- Clustering: MapLibre GPU clustering on the ship source (z < 5); `Clusterer` (Core) for lists/VoiceOver.
- Off-screen culling: moving ships and satellites only placed inside the padded viewport.
- Background: display link paused + polling stopped (`scenePhase`). Low Power / thermal: capped at 60/30 Hz.
- Cold start: last camera from UserDefaults + per-layer snapshot cache + MapLibre ambient tile cache.
