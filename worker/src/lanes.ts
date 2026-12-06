// Traffic lanes: aggregate many short track segments into a weighted grid graph and emit lines.
// Used for "Sea lanes" (AIS tracks) and "Air lanes" (ADS-B samples).
// Copyright (c) 2026 Lixin Yin. MIT License.

import type { LineFeature } from './types';

export interface TrackPoint { lat: number; lon: number; t: number }

const key = (lat: number, lon: number, cell: number) => `${Math.round(lat / cell)}:${Math.round(lon / cell)}`;
const center = (k: string, cell: number): [number, number] => {
  const [a, b] = k.split(':').map(Number);
  return [b * cell, a * cell]; // [lon, lat]
};

/**
 * Snap consecutive points of every track to a grid of `cellDeg`, count how many tracks cross each
 * edge, keep edges used by at least `minCount` tracks, and return them as weighted segments
 * (weight = count / max, 0…1). Segments longer than `maxJumpDeg` (data gaps) are dropped, and
 * segments crossing the antimeridian are skipped so Mercator renderers never streak.
 */
export function buildLanes(tracks: TrackPoint[][], cellDeg: number, minCount: number, maxJumpDeg: number,
                           maxFeatures = 4000): LineFeature[] {
  const edges = new Map<string, number>();
  for (const tr of tracks) {
    const seen = new Set<string>();
    for (let i = 1; i < tr.length; i++) {
      const a = tr[i - 1], b = tr[i];
      if (Math.abs(a.lon - b.lon) > 180) continue;
      if (Math.abs(a.lat - b.lat) > maxJumpDeg || Math.abs(a.lon - b.lon) > maxJumpDeg) continue;
      const ka = key(a.lat, a.lon, cellDeg), kb = key(b.lat, b.lon, cellDeg);
      if (ka === kb) continue;
      const e = ka < kb ? `${ka}|${kb}` : `${kb}|${ka}`;
      if (seen.has(e)) continue; // one vote per track per edge
      seen.add(e);
      edges.set(e, (edges.get(e) ?? 0) + 1);
    }
  }
  let max = 1;
  for (const c of edges.values()) if (c > max) max = c;
  const kept = [...edges.entries()].filter(([, c]) => c >= minCount).sort((x, y) => y[1] - x[1]).slice(0, maxFeatures);
  return kept.map(([e, c], i) => {
    const [ka, kb] = e.split('|');
    return { id: `l${i}`, lines: [[center(ka, cellDeg), center(kb, cellDeg)]], weight: Math.round((c / max) * 100) / 100 };
  });
}
