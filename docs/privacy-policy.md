# OiOi Earth Watch — Privacy Policy

_Published version: https://2023anita.github.io/oioi-earth-watch/privacy.html_

_Last updated: 6 December 2026 · Applies to the iOS app "OiOi Earth Watch" (OiOi 地球瞭望 / OiOi 地球ウォッチ), bundle com.oioiacademy.earthwatch, version 1.0._
_Publisher: Lixin Yin (OiOi MedAI Academy). Contact: ylx3020129@gmail.com._

## Short version
- **We collect no data.** There are no accounts, no sign-in, no email addresses, no analytics, no ads and no tracking.
- **Your favourites and watched regions stay on your device.** They are saved in the app's own storage on your iPhone or iPad and are never uploaded. Deleting the app deletes them.
- **Location stays on the device.** Only when you tap "My location" does the app ask for "While Using the App" access; it reads one position to centre the map and show the blue dot. The position is processed on the device only — never uploaded, stored or shared; no background location. "Watch the current map view" saves the rectangle you are looking at, not your position. When "Aircraft nearby" is on, the aircraft request carries the map centre rounded to 0.1° (≈ 11 km), as for any map view.
- **No notifications in 1.0.** The app does not request notification permission.

## What the app sends over the network
To draw the map the app downloads public data directly from the providers below. These requests contain no identifier of you or your device; like any internet request they reveal your IP address to the provider, which handles it under its own policy. We operate no server for this app and receive nothing.

| Request | Goes to | Contains |
|---|---|---|
| Earthquakes | USGS (earthquake.usgs.gov) | nothing personal |
| Satellite orbital elements | CelesTrak (celestrak.org) | nothing personal |
| Global events | GDELT Project (data.gdeltproject.org) | nothing personal |
| Ship positions (Baltic Sea) | Fintraffic Digitraffic (meri.digitraffic.fi) | nothing personal |
| Live aircraft and routes (flight search, follow, "Aircraft nearby") | adsb.lol (api.adsb.lol) · ODbL 1.0 | the flight number / callsign / registration you search for, or the centre (rounded to 0.1°) and radius of the map view — never your GPS position |
| Traffic camera lists and still images | the government transport agencies listed in the app (TfL, LTA Singapore, HK Transport Department, Fintraffic, NZTA, Caltrans, DriveBC) | camera image address |
| Base map tiles | OpenFreeMap, NASA GIBS | tile coordinates (as any map app) |
| Place search | Apple (MapKit) | the text you type in search |
| "Open source / official channel" links | the external site you choose | opened in Safari or that site's app, under that site's own policy |

If a later version adds an optional server of our own, or accounts or notifications, this policy and the App Store privacy label will be updated first.

## Data stored on your device
| Data | Purpose | Leaves the device? |
|---|---|---|
| Favourites, watched regions | let you return to ships, satellites, cameras, channels and areas you care about | no |
| Map position, layer choices, cached map data | open the map where you left it and work offline | no |

You can remove favourites and regions in the app (swipe to delete), clear the offline cache in Settings, or delete the app to remove everything.

## Children
The app is not directed at children under 13 and collects no data from anyone.

## Data sources and accuracy
All map content comes from public sources. It can be delayed, incomplete or wrong and must not be used for navigation, emergency or safety decisions.

## Changes
We will update this page and the date above if anything changes.

---
**中文摘要**：本 App 不收集任何数据：无账号、无登录、不收集邮箱、无分析、无广告、不追踪；“我的位置”仅在你点按时申请“使用 App 期间”定位，位置只在本机用于居中地图，不上传、不保存；1.0 不申请推送权限。收藏与关注区域只保存在你的设备上，不上传；删除 App 即全部删除。地图数据由 App 直接从公开数据源（USGS、CelesTrak、GDELT、芬兰 Fintraffic Digitraffic、各国政府交通部门）下载，请求中不含任何个人标识；我们没有为本 App 运营服务器。
