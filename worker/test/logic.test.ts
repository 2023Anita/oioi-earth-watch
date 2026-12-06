import { describe, expect, it } from 'vitest';
import { parseGdeltRow, parseTLEText, unzipSingle } from '../src/sources/basic';
import { buildLanes } from '../src/lanes';
import { isAllowedImage, CAMERA_SOURCES } from '../src/sources/cameras';
import { inBBox, parseBBox, isSafeHttpUrl, etagOf } from '../src/util';
import { deflateRawSync } from 'node:zlib';

describe('GDELT', () => {
  const row = (lat: string, lon: string, url: string) => {
    const c = Array(61).fill('');
    c[0] = '1'; c[1] = '20261206'; c[28] = '14'; c[29] = '3'; c[33] = '5'; c[52] = 'Athens, Greece';
    c[56] = lat; c[57] = lon; c[59] = '20261206003000'; c[60] = url;
    return c.join('\t');
  };
  it('parses a geocoded row', () => {
    const e = parseGdeltRow(row('37.9', '23.7', 'https://example.org/a'))!;
    expect(e.quad).toBe(3);
    expect(e.date).toBe('2026-12-06T00:30:00Z');
  });
  it('drops null island and unsafe links', () => {
    expect(parseGdeltRow(row('0', '0', 'https://x.org'))).toBeNull();
    expect(parseGdeltRow(row('1', '1', 'javascript:alert(1)'))).toBeNull();
  });
  it('inflates a single-entry zip', async () => {
    const payload = Buffer.from('a\tb\n');
    const comp = deflateRawSync(payload);
    const name = Buffer.from('x.CSV');
    const hdr = Buffer.alloc(30);
    hdr.writeUInt32LE(0x04034b50, 0); hdr.writeUInt16LE(8, 8); hdr.writeUInt32LE(comp.length, 18); hdr.writeUInt16LE(name.length, 26);
    const zip = Buffer.concat([hdr, name, comp]);
    expect(await unzipSingle(zip.buffer.slice(zip.byteOffset, zip.byteOffset + zip.length))).toBe('a\tb\n');
  });
});

describe('TLE text', () => {
  it('reads 3-line sets', () => {
    const t = 'ISS (ZARYA)\n1 25544U 98067A   26339.58527709  .00008098  00000+0  15106-3 0  9996\n2 25544  51.6301 171.8450 0007316  98.1828 261.9991 15.49733092598324\n';
    const s = parseTLEText(t);
    expect(s.length).toBe(1);
    expect(s[0][0]).toBe('ISS (ZARYA)');
  });
});

describe('lanes', () => {
  it('keeps edges used by several tracks and weights them', () => {
    const tr = (o: number) => [{ lat: 0, lon: 0 + o * 1e-4, t: 0 }, { lat: 0, lon: 1, t: 1 }, { lat: 0, lon: 2, t: 2 }];
    const lanes = buildLanes([tr(0), tr(1), tr(2), [{ lat: 10, lon: 10, t: 0 }, { lat: 10, lon: 11, t: 1 }]], 0.5, 2, 3);
    expect(lanes.length).toBe(2);
    expect(lanes.every(l => l.weight === 1)).toBe(true);
  });
  it('skips antimeridian jumps and gaps', () => {
    const lanes = buildLanes([[{ lat: 0, lon: 179.9, t: 0 }, { lat: 0, lon: -179.9, t: 1 }], [{ lat: 0, lon: 0, t: 0 }, { lat: 0, lon: 50, t: 1 }]], 0.5, 1, 3);
    expect(lanes.length).toBe(0);
  });
});

describe('camera whitelist', () => {
  it('only proxies the agency’s own image paths', () => {
    expect(isAllowedImage('tfl', 'https://s3-eu-west-1.amazonaws.com/jamcams.tfl.gov.uk/00001.jpg')).toBe(true);
    expect(isAllowedImage('tfl', 'https://s3-eu-west-1.amazonaws.com/someone-else/x.jpg')).toBe(false);
    expect(isAllowedImage('tfl', 'https://s3-eu-west-1.amazonaws.com/jamcams.tfl.gov.uk/../evil/x.jpg')).toBe(false);
    expect(isAllowedImage('unknown', 'https://tdcctv.data.one.gov.hk/H1.JPG')).toBe(false);
    expect(isAllowedImage('hk-td', 'http://tdcctv.data.one.gov.hk/H1.JPG')).toBe(false);
  });
  it('has no aggregator sources', () => {
    const banned = ['opencctv', 'skyline', 'camstreamer', 'windy', 'webcam'];
    for (const s of CAMERA_SOURCES) for (const b of banned) expect(s.id.includes(b)).toBe(false);
  });
});

describe('util', () => {
  it('bbox across the antimeridian', () => {
    const b = parseBBox('170,-10,-170,10')!;
    expect(inBBox(b, 0, 179)).toBe(true);
    expect(inBBox(b, 0, -175)).toBe(true);
    expect(inBBox(b, 0, 0)).toBe(false);
    expect(parseBBox('1,2,3')).toBeNull();
  });
  it('urls and etags', async () => {
    expect(isSafeHttpUrl('file:///etc/passwd')).toBe(false);
    expect(await etagOf('a')).toBe(await etagOf('a'));
    expect(await etagOf('a')).not.toBe(await etagOf('b'));
  });
});
