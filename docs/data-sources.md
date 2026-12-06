# Data sources, licences, attribution (keep in sync with AboutView.sources)

| Layer | Source | Licence / terms | How used |
|---|---|---|---|
| maritime, sdk_naval, sdk_sea | Fintraffic Digitraffic AIS | CC BY 4.0 | **1.0: Baltic Sea, no key, read directly by the app** (incremental `from=` every ≥30 s, vessel list once a day); naval = AIS ship type 35 only; sea lanes from tracks the app has seen |
| (off in 1.0) | aisstream.io (WebSocket, key on the Worker only) | aisstream.io ToS (free tier) | code kept in worker/ behind `AISSTREAM_ENABLED`; not used |
| satellites | CelesTrak GP (TLE) | free, cache ≥ 2 h requested | app refreshes at most every 6 h (disk cache honoured across launches); SGP4 on device |
| earthquakes | USGS 2.5_day feed | public domain | app polls every 60 s while the layer is visible |
| global_incidents | GDELT 2.0 Events export | free, attribution | 15-min export ZIP read by the app (pure-Swift inflate); location + CAMEO type + source link; article text never fetched |
| live_news | broadcasters' official YouTube live pages | links only | opened in YouTube/Safari, not embedded |
| cctv, cctv_previews | government agencies (cctv-whitelist.md) | each agency's open-data terms | lists read by the app hourly; still images loaded over HTTPS straight from the agency, only under its whitelisted prefix (Worker proxy if configured) |
| flights (Aircraft nearby) + flight search/follow | adsb.lol (api.adsb.lol /v2/point, /v2/callsign, /v2/reg, /v2/hex; /api/0/routeset + vrs-standing-data routes) | ODbL 1.0 | **read directly by the app, no key**; 500 req/IP/day: nearby ≤ every 30 s only while the layer is on and zoomed in (radius ≤ 250 NM), follow ≈ every 20 s, slowed from 60 % used, paused near the end, 429 → Retry-After; attribution in layer note, search footer, detail card, About |
| sdk_air | adsb.lol | ODbL 1.0 | **only with the optional Worker** (hidden otherwise): 22 sample points every 10 min → aggregated lines |
| day_night | computed on device | — | NOAA/Meeus solar formulae |
| base map | OpenFreeMap / OpenMapTiles / OpenStreetMap; NASA GIBS VIIRS Black Marble | ODbL / OpenMapTiles licence; NASA open data | attribution button on map + About |
| app logic | simplifaisoul/osiris | MIT | ideas + parsing logic adapted; credited in About |

Submarine cables (TeleGeography, CC BY-NC-SA 3.0, non-commercial) were removed in 1.0 — data and layer deleted.
