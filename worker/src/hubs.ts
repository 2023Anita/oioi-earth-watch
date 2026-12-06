// Durable Objects that keep long-lived state:
//  * AisHub — one aisstream.io WebSocket for the whole service (the key never reaches the app),
//             merged with Fintraffic Digitraffic open AIS; serves bbox snapshots, naval subset,
//             per-ship recent tracks and sea lanes.
//  * AirHub — ADS-B samples (adsb.lol, every 10 min via cron) → air lanes. No aircraft layer is
//             exposed; only aggregated lines.
// Logic adapted from simplifaisoul/osiris (MIT) src/app/api/maritime/route.ts.
// Copyright (c) 2026 Lixin Yin. MIT License.

import type { Env, Vessel } from './types';
import { buildLanes, type TrackPoint } from './lanes';
import { fetchJSON, inBBox, parseBBox } from './util';

/** aisstream.io is switched OFF in 1.0 (no key; Digitraffic only). The code stays so a later version
 *  can turn it on by setting AISSTREAM_ENABLED = "true" in wrangler.toml and the AISSTREAM_API_KEY secret. */
export const aisstreamOn = (env: Env): boolean => env.AISSTREAM_ENABLED === 'true' && !!env.AISSTREAM_API_KEY;

const STALE_MS = 30 * 60_000;
const TRACK_STEP_MS = 5 * 60_000;
const TRACK_LEN = 24; // ≈ 2 h at 5-min spacing
const MAX_SNAPSHOT = 6000;

export class AisHub implements DurableObject {
  private ships = new Map<number, Vessel>();
  private tracks = new Map<number, TrackPoint[]>();
  private ws: WebSocket | null = null;
  private connecting = false;
  private lastDigitraffic = 0;
  private lanesCache: { at: number; body: string } | null = null;

  constructor(private state: DurableObjectState, private env: Env) {}

  async fetch(req: Request): Promise<Response> {
    const url = new URL(req.url);
    await this.ensureFeeds();
    switch (url.pathname) {
      case '/snapshot': return Response.json(this.snapshot(parseBBox(url.searchParams.get('bbox'))));
      case '/naval': return Response.json([...this.ships.values()].filter(s => s.type === 35));
      case '/lanes': return new Response(this.lanes(), { headers: { 'Content-Type': 'application/json' } });
      default: {
        const m = url.pathname.match(/^\/track\/(\d+)$/);
        if (m) return Response.json(this.tracks.get(Number(m[1])) ?? []);
        return new Response('not found', { status: 404 });
      }
    }
  }

  async alarm(): Promise<void> {
    this.prune();
    await this.ensureFeeds();
    // Keep the socket alive while someone has asked recently; let the object sleep otherwise.
    const lastAsk = (await this.state.storage.get<number>('lastAsk')) ?? 0;
    if (Date.now() - lastAsk < 15 * 60_000) await this.state.storage.setAlarm(Date.now() + 30_000);
    else { this.ws?.close(); this.ws = null; }
  }

  private async ensureFeeds(): Promise<void> {
    await this.state.storage.put('lastAsk', Date.now());
    if ((await this.state.storage.getAlarm()) === null) await this.state.storage.setAlarm(Date.now() + 30_000);
    if (aisstreamOn(this.env) && !this.ws && !this.connecting) await this.openStream();
    if (Date.now() - this.lastDigitraffic > 60_000) {
      this.lastDigitraffic = Date.now();
      await this.pullDigitraffic().catch(() => {});
    }
  }

  private async openStream(): Promise<void> {
    this.connecting = true;
    try {
      const resp = await fetch('https://stream.aisstream.io/v0/stream', { headers: { Upgrade: 'websocket' } });
      const ws = resp.webSocket;
      if (!ws) throw new Error('no websocket');
      ws.accept();
      ws.send(JSON.stringify({
        APIKey: this.env.AISSTREAM_API_KEY,
        BoundingBoxes: [[[-90, -180], [90, 180]]],
        FilterMessageTypes: ['PositionReport', 'ShipStaticData', 'StandardClassBPositionReport'],
      }));
      ws.addEventListener('message', ev => this.onAis(typeof ev.data === 'string' ? ev.data : new TextDecoder().decode(ev.data as ArrayBuffer)));
      ws.addEventListener('close', () => { this.ws = null; });
      ws.addEventListener('error', () => { this.ws = null; });
      this.ws = ws;
    } catch {
      this.ws = null;
    } finally {
      this.connecting = false;
    }
  }

  private onAis(raw: string): void {
    let m: any;
    try { m = JSON.parse(raw); } catch { return; }
    const mmsi = Number(m.MetaData?.MMSI);
    if (!mmsi) return;
    const s: Vessel = this.ships.get(mmsi) ?? { mmsi, lat: 0, lon: 0, ts: 0 };
    if (m.MetaData?.ShipName) s.name = String(m.MetaData.ShipName).trim() || s.name;
    const pr = m.Message?.PositionReport ?? m.Message?.StandardClassBPositionReport;
    if (pr) {
      s.lat = pr.Latitude; s.lon = pr.Longitude; s.sog = pr.Sog; s.cog = pr.Cog;
      s.hdg = pr.TrueHeading; s.nav = pr.NavigationalStatus; s.ts = Date.now();
      this.addTrack(s);
    }
    const sd = m.Message?.ShipStaticData;
    if (sd) {
      s.name = (sd.Name ?? '').trim() || s.name;
      s.dest = (sd.Destination ?? '').trim() || s.dest;
      s.type = sd.Type; s.call = (sd.CallSign ?? '').trim() || s.call; s.imo = sd.ImoNumber || s.imo;
      if (sd.Dimension) { s.len = (sd.Dimension.A ?? 0) + (sd.Dimension.B ?? 0) || s.len; s.beam = (sd.Dimension.C ?? 0) + (sd.Dimension.D ?? 0) || s.beam; }
      if (sd.MaximumStaticDraught) s.draught = sd.MaximumStaticDraught;
      if (sd.Eta) s.eta = ((sd.Eta.Month & 15) << 16) | ((sd.Eta.Day & 31) << 11) | ((sd.Eta.Hour & 31) << 6) | (sd.Eta.Minute & 63);
    }
    if (s.ts && !(s.lat === 0 && s.lon === 0)) this.ships.set(mmsi, s);
    if (this.ships.size > 40000) this.prune();
  }

  /** Fintraffic Digitraffic open AIS (CC BY 4.0) — Baltic; works without any key. */
  private async pullDigitraffic(): Promise<void> {
    const headers = { 'Digitraffic-User': this.env.DIGITRAFFIC_USER ?? 'OiOi-EarthWatch', 'Accept-Encoding': 'gzip' };
    const since = Date.now() - 2 * 60 * 60_000;
    const [loc, meta] = await Promise.all([
      fetchJSON<any>(`https://meri.digitraffic.fi/api/ais/v1/locations?from=${since}`, { headers }, 20000),
      this.ships.size === 0 || Math.random() < 0.1
        ? fetchJSON<any[]>('https://meri.digitraffic.fi/api/ais/v1/vessels', { headers }, 20000).catch(() => [])
        : Promise.resolve([] as any[]),
    ]);
    for (const v of meta) {
      const s = this.ships.get(v.mmsi);
      const info = { name: v.name?.trim(), dest: v.destination?.trim(), type: v.shipType, call: v.callSign, imo: v.imo || undefined,
        len: (v.referencePointA ?? 0) + (v.referencePointB ?? 0) || undefined, beam: (v.referencePointC ?? 0) + (v.referencePointD ?? 0) || undefined,
        draught: v.draught ? v.draught / 10 : undefined, eta: v.eta };
      if (s) Object.assign(s, info); else this.pendingMeta.set(v.mmsi, info);
    }
    for (const f of loc.features ?? []) {
      const p = f.properties ?? {}, c = f.geometry?.coordinates;
      if (!Array.isArray(c)) continue;
      const prev = this.ships.get(f.mmsi);
      const ts = p.timestampExternal ?? Date.now();
      if (prev && prev.ts >= ts) continue;
      const s: Vessel = { ...(prev ?? { mmsi: f.mmsi }), ...(this.pendingMeta.get(f.mmsi) ?? {}),
        mmsi: f.mmsi, lat: c[1], lon: c[0], sog: p.sog, cog: p.cog, hdg: p.heading, nav: p.navStat, ts };
      this.pendingMeta.delete(f.mmsi);
      this.ships.set(f.mmsi, s);
      this.addTrack(s);
    }
  }
  private pendingMeta = new Map<number, Partial<Vessel>>();

  private addTrack(s: Vessel): void {
    const tr = this.tracks.get(s.mmsi) ?? [];
    const last = tr[tr.length - 1];
    if (!last || s.ts - last.t >= TRACK_STEP_MS) {
      tr.push({ lat: s.lat, lon: s.lon, t: s.ts });
      if (tr.length > TRACK_LEN) tr.shift();
      this.tracks.set(s.mmsi, tr);
    }
  }

  private prune(): void {
    const now = Date.now();
    for (const [k, s] of this.ships) if (now - s.ts > STALE_MS) { this.ships.delete(k); this.tracks.delete(k); }
  }

  /** bbox-filtered snapshot; when too many ships match, keep moving + most recent first, then
   *  sample the rest evenly so the world view stays representative. */
  snapshot(b: ReturnType<typeof parseBBox>): Vessel[] {
    const now = Date.now();
    let list = [...this.ships.values()].filter(s => now - s.ts < STALE_MS && (!b || inBBox(b, s.lat, s.lon)));
    if (list.length <= MAX_SNAPSHOT) return list;
    list.sort((x, y) => Number((y.sog ?? 0) >= 0.5) - Number((x.sog ?? 0) >= 0.5) || y.ts - x.ts);
    const head = list.slice(0, MAX_SNAPSHOT / 2);
    const rest = list.slice(MAX_SNAPSHOT / 2);
    const step = rest.length / (MAX_SNAPSHOT / 2);
    for (let i = 0; i < MAX_SNAPSHOT / 2; i++) head.push(rest[Math.floor(i * step)]);
    return head;
  }

  lanes(): string {
    if (this.lanesCache && Date.now() - this.lanesCache.at < 10 * 60_000) return this.lanesCache.body;
    const body = JSON.stringify(buildLanes([...this.tracks.values()], 0.25, 2, 2));
    this.lanesCache = { at: Date.now(), body };
    return body;
  }
}

/** ~20 sample points around major air corridors; adsb.lol allows radius up to 250 nm. */
const AIR_SAMPLES: [number, number][] = [
  [51.5, -0.5], [50.0, 8.6], [48.9, 2.4], [41.0, 28.8], [25.3, 55.4], [28.6, 77.1], [1.4, 103.9], [22.3, 113.9],
  [31.2, 121.5], [35.7, 139.8], [37.5, 126.4], [-33.9, 151.2], [40.6, -73.8], [41.9, -87.9], [33.9, -118.4],
  [25.8, -80.3], [19.4, -99.1], [-23.4, -46.5], [55.9, 37.4], [60.3, 24.9], [43.7, -79.6], [-26.1, 28.2],
];

export class AirHub implements DurableObject {
  private tracks = new Map<string, TrackPoint[]>();
  constructor(private state: DurableObjectState, private env: Env) {}

  async fetch(req: Request): Promise<Response> {
    const url = new URL(req.url);
    if (url.pathname === '/sample') { await this.sample(); return new Response('ok'); }
    if (url.pathname === '/lanes') {
      if (this.tracks.size === 0) {
        const saved = await this.state.storage.get<[string, TrackPoint[]][]>('tracks');
        if (saved) this.tracks = new Map(saved);
      }
      return Response.json(buildLanes([...this.tracks.values()], 1.0, 2, 6));
    }
    return new Response('not found', { status: 404 });
  }

  private async sample(): Promise<void> {
    const now = Date.now();
    const results = await Promise.allSettled(AIR_SAMPLES.map(([lat, lon]) =>
      fetchJSON<any>(`https://api.adsb.lol/v2/point/${lat}/${lon}/250`, {}, 15000)));
    for (const r of results) {
      if (r.status !== 'fulfilled') continue;
      for (const a of r.value.ac ?? []) {
        if (typeof a.lat !== 'number' || typeof a.lon !== 'number' || a.alt_baro === 'ground') continue;
        const tr = this.tracks.get(a.hex) ?? [];
        tr.push({ lat: a.lat, lon: a.lon, t: now });
        if (tr.length > 6) tr.shift();
        this.tracks.set(a.hex, tr);
      }
    }
    for (const [k, tr] of this.tracks) if (now - tr[tr.length - 1].t > 60 * 60_000) this.tracks.delete(k);
    await this.state.storage.put('tracks', [...this.tracks.entries()].slice(0, 4000)); // stays under the 2 MB value limit
  }
}
