// USGS earthquakes, CelesTrak elements, GDELT events, official live channels.
// Logic adapted from simplifaisoul/osiris (MIT): src/app/api/{earthquakes,satellites,gdelt-events,live-news}.
// Copyright (c) 2026 Lixin Yin. MIT License.

import type { Earthquake, Incident, LiveChannel, TLEGroup } from '../types';
import { fetchJSON, fetchWithTimeout, isSafeHttpUrl } from '../util';

// ---------- USGS ----------

export async function fetchEarthquakes(): Promise<Earthquake[]> {
  // M2.5+ past day keeps the map readable; the app shows the strongest first.
  const fc = await fetchJSON<any>('https://earthquake.usgs.gov/earthquakes/feed/v1.0/summary/2.5_day.geojson');
  const out: Earthquake[] = [];
  for (const f of fc.features ?? []) {
    const c = f.geometry?.coordinates;
    const p = f.properties ?? {};
    if (!Array.isArray(c) || c.length < 2) continue;
    out.push({
      id: String(f.id), lat: c[1], lon: c[0], depth: c[2], mag: p.mag ?? undefined, place: p.place ?? undefined,
      time: p.time, url: p.url && isSafeHttpUrl(p.url) ? p.url : undefined, tsunami: p.tsunami ?? 0, alert: p.alert ?? undefined,
    });
  }
  return out.sort((a, b) => (b.mag ?? -9) - (a.mag ?? -9));
}

// ---------- CelesTrak ----------

export const TLE_GROUPS = ['stations', 'gps-ops', 'weather', 'starlink'] as const;

export function parseTLEText(text: string): [string, string, string][] {
  const lines = text.split(/\r?\n/).map(l => l.trimEnd()).filter(Boolean);
  const sets: [string, string, string][] = [];
  for (let i = 0; i + 2 < lines.length + 0; ) {
    if (!lines[i].startsWith('1 ') && lines[i + 1]?.startsWith('1 ') && lines[i + 2]?.startsWith('2 ')) {
      sets.push([lines[i].trim(), lines[i + 1], lines[i + 2]]);
      i += 3;
    } else {
      i += 1;
    }
  }
  return sets;
}

export async function fetchTLEs(): Promise<TLEGroup[]> {
  // CelesTrak asks clients to cache: data changes a few times a day, the Worker caches 6 h.
  const results = await Promise.allSettled(TLE_GROUPS.map(async g => {
    const r = await fetchWithTimeout(`https://celestrak.org/NORAD/elements/gp.php?GROUP=${g}&FORMAT=tle`, {}, 20000);
    if (!r.ok) throw new Error(`celestrak ${g} ${r.status}`);
    return { group: g, sets: parseTLEText(await r.text()) } as TLEGroup;
  }));
  const groups = results.filter((r): r is PromiseFulfilledResult<TLEGroup> => r.status === 'fulfilled').map(r => r.value);
  if (groups.length === 0) throw new Error('CelesTrak unavailable');
  return groups;
}

// ---------- GDELT 2.0 events ----------

const COL = { id: 0, sqlDate: 1, root: 28, quad: 29, goldstein: 30, articles: 33, tone: 34, geoName: 52, geoCountry: 53, lat: 56, lon: 57, dateAdded: 59, url: 60 } as const;

export function parseGdeltRow(row: string): Incident | null {
  const c = row.split('\t');
  if (c.length < 61) return null;
  const lat = Number(c[COL.lat]), lon = Number(c[COL.lon]);
  if (!Number.isFinite(lat) || !Number.isFinite(lon) || (lat === 0 && lon === 0) || c[COL.lat] === '') return null;
  const url = (c[COL.url] ?? '').trim();
  if (!isSafeHttpUrl(url)) return null;
  const s = /^\d{14}$/.test(c[COL.dateAdded]) ? c[COL.dateAdded] : /^\d{8}$/.test(c[COL.sqlDate]) ? c[COL.sqlDate] + '000000' : '';
  const date = s ? `${s.slice(0, 4)}-${s.slice(4, 6)}-${s.slice(6, 8)}T${s.slice(8, 10)}:${s.slice(10, 12)}:${s.slice(12, 14)}Z` : new Date().toISOString();
  return {
    id: c[COL.id], lat, lon, name: c[COL.geoName] || '—', country: c[COL.geoCountry] || undefined,
    root: c[COL.root] || undefined, quad: Number(c[COL.quad]) || 0, goldstein: Number(c[COL.goldstein]) || 0,
    tone: Number(Number(c[COL.tone]).toFixed(2)) || 0, articles: Number(c[COL.articles]) || 0, url, date,
  };
}

/** Inflates the single deflated entry of a GDELT export ZIP with the Workers DecompressionStream. */
export async function unzipSingle(buf: ArrayBuffer): Promise<string> {
  const v = new DataView(buf);
  if (v.getUint32(0, true) !== 0x04034b50) throw new Error('not a zip');
  const method = v.getUint16(8, true);
  const compressed = v.getUint32(18, true);
  const start = 30 + v.getUint16(26, true) + v.getUint16(28, true);
  const end = compressed > 0 ? start + compressed : buf.byteLength;
  const body = new Uint8Array(buf, start, end - start);
  if (method === 0) return new TextDecoder().decode(body);
  const stream = new Blob([body]).stream().pipeThrough(new DecompressionStream('deflate-raw'));
  return await new Response(stream).text();
}

export async function fetchIncidents(limit = 1500): Promise<{ window: string; events: Incident[] }> {
  const manifest = await (await fetchWithTimeout('https://data.gdeltproject.org/gdeltv2/lastupdate.txt')).text();
  const url = manifest.split('\n').map(l => l.trim().split(/\s+/).pop() ?? '').find(u => u.endsWith('.export.CSV.zip'));
  if (!url) throw new Error('no GDELT export listed');
  // lastupdate.txt can be ahead of the file by a moment: walk back up to 3 windows.
  const candidates = [url];
  const m = url.match(/(\d{14})\.export\.CSV\.zip$/);
  if (m) {
    const s = m[1];
    const t = Date.UTC(+s.slice(0, 4), +s.slice(4, 6) - 1, +s.slice(6, 8), +s.slice(8, 10), +s.slice(10, 12), +s.slice(12, 14));
    for (let k = 1; k <= 3; k++) {
      const d = new Date(t - k * 15 * 60_000);
      const p = (n: number) => String(n).padStart(2, '0');
      candidates.push(url.replace(/\d{14}(?=\.export)/, `${d.getUTCFullYear()}${p(d.getUTCMonth() + 1)}${p(d.getUTCDate())}${p(d.getUTCHours())}${p(d.getUTCMinutes())}${p(d.getUTCSeconds())}`));
    }
  }
  for (const u of candidates) {
    const r = await fetchWithTimeout(u.replace(/^http:/, 'https:'), {}, 20000);
    if (r.status === 404) continue;
    if (!r.ok) throw new Error(`GDELT ${r.status}`);
    const csv = await unzipSingle(await r.arrayBuffer());
    const events: Incident[] = [];
    for (const row of csv.split('\n')) {
      if (events.length >= limit) break;
      const e = parseGdeltRow(row);
      if (e && e.articles >= 2) events.push(e);   // single-article rows are mostly noise
    }
    return { window: u.split('/').pop() ?? '', events };
  }
  throw new Error('GDELT export unavailable');
}

// ---------- Official live channels (name + source + link; never re-streamed) ----------

/** Broadcasters' own YouTube live pages. Curated from the website list; RT removed (not on an
 *  official YouTube channel and restricted in the EU). Review yearly: channel URLs change. */
export const LIVE_CHANNELS: LiveChannel[] = [
  { id: 'nbcnews', name: 'NBC News NOW', city: 'New York', country: 'US', lat: 40.759, lon: -73.98, url: 'https://www.youtube.com/channel/UCeY0bbntWzzVIaj2z3QigXg/live', language: 'en' },
  { id: 'cbsnews', name: 'CBS News 24/7', city: 'New York', country: 'US', lat: 40.764, lon: -73.973, url: 'https://www.youtube.com/channel/UC8p1vwvWtl6T73JiExfWs1g/live', language: 'en' },
  { id: 'abcnews', name: 'ABC News Live', city: 'New York', country: 'US', lat: 40.763, lon: -73.979, url: 'https://www.youtube.com/channel/UCBi2mrWuNuyYy4gbM6fU18Q/live', language: 'en' },
  { id: 'cspan', name: 'C-SPAN', city: 'Washington DC', country: 'US', lat: 38.897, lon: -77.036, url: 'https://www.youtube.com/channel/UCb--64Gl51jIEVE-GLDAVTg/live', language: 'en' },
  { id: 'cbc', name: 'CBC News', city: 'Toronto', country: 'CA', lat: 43.644, lon: -79.387, url: 'https://www.youtube.com/channel/UCKy1dAqELon0zgzZPOz9SVw/live', language: 'en' },
  { id: 'skynews', name: 'Sky News', city: 'London', country: 'GB', lat: 51.5, lon: -0.118, url: 'https://www.youtube.com/channel/UCoMdktPbSTixAyNGwb-UYkQ/live', language: 'en' },
  { id: 'france24en', name: 'France 24 English', city: 'Paris', country: 'FR', lat: 48.83, lon: 2.28, url: 'https://www.youtube.com/channel/UCQfwfsi5VrQ8yKZ-UWmAEFg/live', language: 'en' },
  { id: 'dwnews', name: 'DW News', city: 'Berlin', country: 'DE', lat: 52.508, lon: 13.376, url: 'https://www.youtube.com/channel/UCknLrEdhRCp1aegoMqRaCZg/live', language: 'en' },
  { id: 'aljazeera', name: 'Al Jazeera English', city: 'Doha', country: 'QA', lat: 25.286, lon: 51.534, url: 'https://www.youtube.com/channel/UCNye-wNBqNL5ZzHSJj3l8Bg/live', language: 'en' },
  { id: 'nhkworld', name: 'NHK WORLD-JAPAN', city: 'Tokyo', country: 'JP', lat: 35.69, lon: 139.692, url: 'https://www.youtube.com/channel/UCSPEjw8F2nQDtmUKPFNF7_A/live', language: 'en' },
  { id: 'cna', name: 'CNA', city: 'Singapore', country: 'SG', lat: 1.29, lon: 103.852, url: 'https://www.youtube.com/channel/UC83jt4dlz1Gjl58fzQrrKZg/live', language: 'en' },
  { id: 'wion', name: 'WION', city: 'New Delhi', country: 'IN', lat: 28.614, lon: 77.209, url: 'https://www.youtube.com/channel/UC_gUM8rL-Lrg6O3adPW9K1g/live', language: 'en' },
  { id: 'cgtn', name: 'CGTN', city: 'Beijing', country: 'CN', lat: 39.904, lon: 116.407, url: 'https://www.youtube.com/channel/UCgrNz-aDmcr2uuto8_DL2jg/live', language: 'en' },
];
