> **Optional.** The iOS app 1.0 does not need this Worker: with no `EW_API_BASE_URL` it reads every layer
> directly from the public sources. The Worker adds air lanes and server-side caching. Not deployed.
> aisstream.io is switched off (`AISSTREAM_ENABLED = "false"` in wrangler.toml).

# OiOi Earth Watch API (Cloudflare Worker) — not deployed

One clean, cached JSON API for the app. Every response: `{ "updatedAt": ISO-8601, "source": "...", "data": … }`
with an `ETag` (the app sends `If-None-Match`, unchanged data costs a 304). Upstream outages serve the last good
snapshot from KV instead of an error.

| endpoint | data | cache |
|---|---|---|
| `GET /v1/ships?bbox=w,s,e,n` | `{ships: Vessel[]}` ≤ 6000 per request (moving + newest first, rest sampled) | 10 s |
| `GET /v1/ships/naval` | ships with AIS type 35 only | 30 s |
| `GET /v1/ships/:mmsi/track` | last ~2 h of 5-min samples | 60 s |
| `GET /v1/satellites` | CelesTrak `stations, gps-ops, weather, starlink` as `[name, l1, l2]` | 6 h |
| `GET /v1/earthquakes` | USGS M2.5+ past day | 60 s |
| `GET /v1/incidents` | GDELT latest 15-min export, ≥ 2 articles, location + type + link | 15 min |
| `GET /v1/live-news` | broadcasters' official live pages (links) | 1 day |
| `GET /v1/cameras` | whitelisted government cameras (docs/cctv-whitelist.md) | 1 h |
| `GET /v1/cameras/:id/frame` | still image proxy, HTTPS, only the agency's own image prefix | 60 s |
| `GET /v1/lanes/sea`, `/v1/lanes/air` | aggregated traffic lines from AIS tracks / ADS-B samples | 10 min |

Durable Objects: `AisHub` (single aisstream.io WebSocket for everyone — the key never ships in the app — merged
with Fintraffic Digitraffic open AIS), `AirHub` (adsb.lol samples every 10 min via cron → air lanes).

## Local checks (run in the sandbox, 2026-12-06)
```sh
npm ci
npm run typecheck        # tsc --noEmit: clean
npm test                 # vitest: 10/10 pass
npx vitest run test/smoke.live.test.ts   # live upstream smoke test (USGS, GDELT, CelesTrak, 7 camera agencies): all answered
npx wrangler deploy --dry-run            # bundles: 311 KiB / 91 KiB gzip
```

## Deploy (needs your Cloudflare account — not done)
```sh
npx wrangler login
npx wrangler kv namespace create SNAPSHOTS          # paste id into wrangler.toml
npx wrangler secret put AISSTREAM_API_KEY           # free key from https://aisstream.io (optional but needed for worldwide ships)
npx wrangler deploy                                 # Durable Objects need the Workers Paid plan ($5/mo) for production use
```
Then put the Worker URL into the app's `Config/Secrets.xcconfig` (`EW_API_BASE_URL`) and the CI secret of the same name.

Notes: aisstream.io's free tier has no SLA and may rate-limit; Digitraffic needs no key (Baltic only). CelesTrak asks
clients not to poll more than every 2 hours — the 6 h cache respects that.
