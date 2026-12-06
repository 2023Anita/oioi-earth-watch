// Shared helpers: envelopes, ETags, edge cache + KV last-good fallback, fetch with timeout.
// Copyright (c) 2026 Lixin Yin. MIT License.

import type { BBox, Env, Envelope } from './types';

export const UA = 'OiOi-EarthWatch/1.0 (+https://2023anita.github.io)';

export function envelope<T>(source: string, data: T, updatedAt = new Date()): Envelope<T> {
  return { updatedAt: updatedAt.toISOString(), source, data };
}

export async function etagOf(body: string): Promise<string> {
  const digest = await crypto.subtle.digest('SHA-1', new TextEncoder().encode(body));
  const hex = [...new Uint8Array(digest)].slice(0, 10).map(b => b.toString(16).padStart(2, '0')).join('');
  return `"${hex}"`;
}

/** JSON response with ETag / 304 support and CDN cache headers. */
export async function json(req: Request, body: string, maxAge: number, extra: Record<string, string> = {}): Promise<Response> {
  const tag = await etagOf(body);
  const headers: Record<string, string> = {
    'Content-Type': 'application/json; charset=utf-8',
    'Cache-Control': `public, max-age=${maxAge}, s-maxage=${maxAge}, stale-while-revalidate=${maxAge * 4}`,
    ETag: tag,
    ...extra,
  };
  if (req.headers.get('If-None-Match') === tag) return new Response(null, { status: 304, headers });
  return new Response(body, { headers });
}

export async function fetchWithTimeout(url: string, init: RequestInit = {}, ms = 12000): Promise<Response> {
  const ctl = new AbortController();
  const t = setTimeout(() => ctl.abort(), ms);
  try {
    const headers = new Headers(init.headers);
    if (!headers.has('User-Agent')) headers.set('User-Agent', UA);
    return await fetch(url, { ...init, headers, signal: ctl.signal });
  } finally {
    clearTimeout(t);
  }
}

export async function fetchJSON<T = any>(url: string, init: RequestInit = {}, ms = 12000): Promise<T> {
  const r = await fetchWithTimeout(url, init, ms);
  if (!r.ok) throw new Error(`${url} → HTTP ${r.status}`);
  return (await r.json()) as T;
}

/**
 * Edge-cache a produced envelope for `ttl` seconds; on producer failure serve the last good copy
 * from KV (marked by its old updatedAt, so the app shows it as stale) instead of an error.
 */
export async function cachedEnvelope(env: Env, ctx: ExecutionContext, key: string, ttl: number,
                                     produce: () => Promise<Envelope<unknown>>): Promise<string> {
  const cache = (caches as unknown as { default: Cache }).default;
  const cacheReq = new Request(`https://cache.earthwatch.internal/${key}`);
  const hit = await cache.match(cacheReq);
  if (hit) return hit.text();
  try {
    const env_ = await produce();
    const body = JSON.stringify(env_);
    ctx.waitUntil(cache.put(cacheReq, new Response(body, { headers: { 'Cache-Control': `max-age=${ttl}` } })));
    ctx.waitUntil(env.SNAPSHOTS.put(key, body));
    return body;
  } catch (e) {
    const last = await env.SNAPSHOTS.get(key);
    if (last) return last;
    throw e;
  }
}

export function parseBBox(s: string | null): BBox | null {
  if (!s) return null;
  const p = s.split(',').map(Number);
  if (p.length !== 4 || p.some(n => !Number.isFinite(n))) return null;
  const [west, south, east, north] = p;
  if (south < -90 || north > 90 || south > north) return null;
  return { west, south, east, north };
}

export function inBBox(b: BBox, lat: number, lon: number): boolean {
  if (lat < b.south || lat > b.north) return false;
  if (b.east - b.west >= 360) return true;
  const w = ((b.west + 540) % 360) - 180;
  const e = ((b.east + 540) % 360) - 180;
  return w <= e ? lon >= w && lon <= e : lon >= w || lon <= e;
}

export function isSafeHttpUrl(u: string): boolean {
  try {
    const x = new URL(u);
    return x.protocol === 'https:' || x.protocol === 'http:';
  } catch {
    return false;
  }
}
