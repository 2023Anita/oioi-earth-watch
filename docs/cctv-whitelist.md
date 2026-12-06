# Traffic camera whitelist (cctv layer)

Rule (user decision, plan v2): **only cameras published by government / public transport agencies, plus
official YouTube embeds of those agencies.** Aggregators of unknown provenance are excluded.
Code: `worker/src/sources/cameras.ts` (`CAMERA_SOURCES`, `OFFICIAL_YOUTUBE`). The frame proxy only fetches
image URLs under each source's declared prefix (HTTPS only), so it cannot be used as an open proxy.

## Wired (live-tested 2026-12-06 02:40 UTC from the sandbox)
| id | Agency | Country | Index endpoint | Image prefix | Cameras |
|---|---|---|---|---|---|
| tfl | Transport for London (JamCams) | GB | api.tfl.gov.uk/Place/Type/JamCam | s3-eu-west-1.amazonaws.com/jamcams.tfl.gov.uk/ | 889 |
| lta-sg | Land Transport Authority | SG | api.data.gov.sg/v1/transport/traffic-images | images.data.gov.sg/api/traffic-images/ | 8* |
| hk-td | Transport Department | HK | static.data.gov.hk/td/…/Traffic_Camera_Locations_En.xml | tdcctv.data.one.gov.hk/ | 1013 |
| digitraffic-fi | Fintraffic Digitraffic (state-owned) | FI | tie.digitraffic.fi/api/weathercam/v1/stations | weathercam.digitraffic.fi/ | 808 |
| nzta | NZ Transport Agency Waka Kotahi | NZ | trafficnz.info/service/traffic/rest/4/cameras/all | trafficnz.info/camera/ | 247 |
| caltrans | California DOT | US | caltrans-gis.dot.ca.gov ArcGIS CCTV layer | cwwp2.dot.ca.gov/data/ | 2000** |
| drivebc | BC Ministry of Transportation | CA | www.drivebc.ca/api/webcams/ | www.drivebc.ca/images/ | 1073 |

\* the v1 data.gov.sg endpoint returned only 8 cameras at test time; switch to the v2 endpoint if that persists.
\*\* ArcGIS caps a page at 2000 features; add `resultOffset` paging to get all of them.

## Approved, not wired yet (official, need a key or more parsing)
| Agency | Country | Note |
|---|---|---|
| WSDOT | US | public JSON moved; the REST API needs a free access code (`WSDOT_ACCESS_CODE`) |
| Rijkswaterstaat | NL | api.rwsverkeersinfo.nl |
| ASFINAG (state-owned motorways) | AT | odo.asfinag.at |
| DGT – Dirección General de Tráfico | ES | dgt.es camaras.json |
| Lithuanian Road Administration | LT | eismoinfo.lt |
| Highway Bureau, MOTC | TW | thbapp.thb.gov.tw |
| MLIT river cameras | JP | cam.river.go.jp (static list) |
| Michigan DOT, 511 Ontario, 511 Alberta, City of Toronto | US/CA | from the website source |
| Vegagerðin | IS | gagnaveita.vegagerdin.is |

## Official YouTube embeds
None enabled yet. To add one: confirm with the YouTube oEmbed endpoint that `author_url` is the agency's own
channel, add it to `OFFICIAL_YOUTUBE` with the agency page as `page`. The website's Taiwan "Taipei 101 /
Kaohsiung harbour" video IDs returned 404 on oEmbed (2026-12-06) and were not carried over.

## Excluded (from the website's source list) — and why
| Source (website file) | Reason |
|---|---|
| opencctv.ts (East/SE/West Asia) | third-party aggregator, provenance unknown |
| asia-skyline / world-skyline .generated, skylinewebcams links | commercial tourist webcams |
| public-webcams.generated, free-webcambg.com | unofficial aggregators |
| camstreamer (sweden.ts), windy embeds, ipcamlive, rtsp.me | third-party hosting, not agencies |
| edmontontrafficcam.com | private site |
| Poland tkchopin HLS streams | private operator |
| Autostrade per l'Italia | private concessionaire (not a public agency) |
| world-live / asia-live YouTube lists | channel ownership unverified |
