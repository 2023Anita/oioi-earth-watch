// OiOi Earth Watch API — one clean, cached JSON API for the app over public data sources.
// Every response is an Envelope { updatedAt, source, data } with an ETag (the app sends If-None-Match).
// Copyright (c) 2026 Lixin Yin. MIT License.

import type { Env, TrafficCamera } from './types';
import { cachedEnvelope, envelope, fetchWithTimeout, json } from './util';
import { fetchEarthquakes, fetchIncidents, fetchTLEs, LIVE_CHANNELS } from './sources/basic';
import { fetchAllCameras, isAllowedImage } from './sources/cameras';

export { AisHub, AirHub } from './hubs';
import { aisstreamOn } from './hubs';

const ROUTES: Record<string, { ttl: number }> = {
  '/v1/earthquakes': { ttl: 60 },
  '/v1/incidents': { ttl: 900 },
  '/v1/satellites': { ttl: 6 * 3600 },
  '/v1/live-news': { ttl: 86400 },
  '/v1/cameras': { ttl: 3600 },
  '/v1/lanes/sea': { ttl: 600 },
  '/v1/lanes/air': { ttl: 600 },
};

function cors(env: Env, req: Request): Record<string, string> {
  const origin = req.headers.get('Origin');
  const allowed = (env.ALLOWED_ORIGINS ?? '').split(',').map(s => s.trim()).filter(Boolean);
  return origin && allowed.includes(origin) ? { 'Access-Control-Allow-Origin': origin, Vary: 'Origin' } : {};
}

async function handle(req: Request, env: Env, ctx: ExecutionContext): Promise<Response> {
  const url = new URL(req.url);
  const path = url.pathname.replace(/\/+$/, '') || '/';
  const extra = cors(env, req);
  if (req.method === 'OPTIONS') return new Response(null, { headers: { ...extra, 'Access-Control-Allow-Methods': 'GET', 'Access-Control-Allow-Headers': 'If-None-Match' } });
  if (req.method !== 'GET') return new Response('method not allowed', { status: 405 });

  const ais = () => env.AIS_HUB.get(env.AIS_HUB.idFromName('global'));
  const air = () => env.AIR_HUB.get(env.AIR_HUB.idFromName('global'));
  const aisSource = aisstreamOn(env) ? 'aisstream.io · Fintraffic Digitraffic' : 'Fintraffic Digitraffic (CC BY 4.0)';

  switch (path) {
    case '/':
    case '/v1':
      return Response.json({ name: 'OiOi Earth Watch API', version: 1, endpoints: [...Object.keys(ROUTES), '/v1/ships', '/v1/ships/naval', '/v1/ships/:mmsi/track', '/v1/cameras/:id/frame'] });

    // Ships are bbox-scoped and change every few seconds: no shared cache key, short max-age.
    case '/v1/ships': {
      const r = await ais().fetch(`https://hub/snapshot?${url.searchParams}`);
      return json(req, JSON.stringify(envelope(aisSource, { ships: await r.json() })), 10, extra);
    }
    case '/v1/ships/naval': {
      const r = await ais().fetch('https://hub/naval');
      return json(req, JSON.stringify(envelope(aisSource, { ships: await r.json() })), 30, extra);
    }
    case '/v1/earthquakes': {
      const body = await cachedEnvelope(env, ctx, 'earthquakes', 60, async () =>
        envelope('USGS Earthquake Hazards Program', { quakes: await fetchEarthquakes() }));
      return json(req, body, 60, extra);
    }
    case '/v1/incidents': {
      const body = await cachedEnvelope(env, ctx, 'incidents', 900, async () => envelope('GDELT Project', await fetchIncidents()));
      return json(req, body, 900, extra);
    }
    case '/v1/satellites': {
      const body = await cachedEnvelope(env, ctx, 'satellites', 6 * 3600, async () => envelope('CelesTrak', { groups: await fetchTLEs() }));
      return json(req, body, 3600, extra);
    }
    case '/v1/live-news':
      return json(req, JSON.stringify(envelope('Broadcasters’ official channels', { channels: LIVE_CHANNELS }, new Date('2026-12-06T00:00:00Z'))), 86400, extra);
    case '/v1/cameras': {
      const body = await cachedEnvelope(env, ctx, 'cameras', 3600, async () => {
        const { cameras } = await fetchAllCameras();
        return envelope('Government transport agencies', { cameras });
      });
      return json(req, body, 3600, extra);
    }
    case '/v1/lanes/sea': {
      const r = await ais().fetch('https://hub/lanes');
      return json(req, JSON.stringify(envelope(`${aisSource} · aggregated`, { features: await r.json() })), 600, extra);
    }
    case '/v1/lanes/air': {
      const r = await air().fetch('https://hub/lanes');
      return json(req, JSON.stringify(envelope('adsb.lol (ODbL) · aggregated', { features: await r.json() })), 600, extra);
    }
  }

  let m = path.match(/^\/v1\/ships\/(\d{9})\/track$/);
  if (m) {
    const r = await ais().fetch(`https://hub/track/${m[1]}`);
    return json(req, JSON.stringify(envelope(aisSource, { samples: await r.json() })), 60, extra);
  }

  // Camera still proxy: HTTPS, ~60 s edge cache, only URLs belonging to the camera's whitelisted agency.
  m = path.match(/^\/v1\/cameras\/([A-Za-z0-9._-]{1,64})\/frame$/);
  if (m) {
    const id = m[1];
    const listBody = await cachedEnvelope(env, ctx, 'cameras', 3600, async () => envelope('Government transport agencies', await fetchAllCameras()));
    const cam = (JSON.parse(listBody).data.cameras as TrafficCamera[]).find(c => c.id === id);
    if (!cam?.image || !isAllowedImage(cam.source, cam.image)) return new Response('not found', { status: 404 });
    const upstream = await fetchWithTimeout(cam.image, { cf: { cacheTtl: 60, cacheEverything: true } } as RequestInit, 10000);
    const type = upstream.headers.get('Content-Type') ?? '';
    if (!upstream.ok || !type.startsWith('image/')) return new Response('unavailable', { status: 502 });
    return new Response(upstream.body, { headers: { 'Content-Type': type, 'Cache-Control': 'public, max-age=60', ...extra } });
  }

  return new Response('not found', { status: 404 });
}

export default {
  async fetch(req: Request, env: Env, ctx: ExecutionContext): Promise<Response> {
    try {
      return await handle(req, env, ctx);
    } catch (e) {
      return Response.json({ error: 'upstream unavailable' }, { status: 503, headers: { 'Retry-After': '30' } });
    }
  },

  /** Every 10 min: sample ADS-B for air lanes; keep the hot caches warm. */
  async scheduled(_ev: ScheduledController, env: Env, ctx: ExecutionContext): Promise<void> {
    ctx.waitUntil(env.AIR_HUB.get(env.AIR_HUB.idFromName('global')).fetch('https://hub/sample').then(() => undefined));
    ctx.waitUntil(cachedEnvelope(env, ctx, 'earthquakes', 60, async () =>
      envelope('USGS Earthquake Hazards Program', { quakes: await fetchEarthquakes() })).then(() => undefined).catch(() => undefined));
  },
} satisfies ExportedHandler<Env>;
