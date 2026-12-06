// Live smoke test against the real upstreams (not part of `npm test`; run: npx vitest run test/smoke.live.test.ts)
import { it, expect } from 'vitest';
import { fetchEarthquakes, fetchIncidents, fetchTLEs } from '../src/sources/basic';
import { CAMERA_SOURCES } from '../src/sources/cameras';
it('upstreams answer', async () => {
  const q = await fetchEarthquakes(); console.log('quakes', q.length, q[0]?.mag, q[0]?.place);
  expect(q.length).toBeGreaterThan(0);
  const inc = await fetchIncidents(300); console.log('gdelt', inc.window, inc.events.length);
  const t = await fetchTLEs(); console.log('tle', t.map(g => `${g.group}:${g.sets.length}`).join(' '));
  for (const s of CAMERA_SOURCES) {
    try { const c = await s.fetch(); console.log('cam', s.id, c.length, c[0]?.image); } catch (e) { console.log('cam FAIL', s.id, String(e)); }
  }
}, 110000);
