// Traffic cameras — government / public transport agencies ONLY (whitelist).
// Field mappings adapted from simplifaisoul/osiris (MIT) src/app/api/cctv/*. Aggregators of unknown
// provenance (opencctv, skyline/world webcams, camstreamer, windy, private city sites…) are excluded.
// Full list with reasons: docs/cctv-whitelist.md. Adding a source = add an entry here AND there.
// Copyright (c) 2026 Lixin Yin. MIT License.

import type { TrafficCamera } from '../types';
import { fetchJSON, fetchWithTimeout } from '../util';

export interface CameraSource {
  id: string;
  name: string;            // agency, shown as "Source: …"
  country: string;         // ISO 3166-1 alpha-2
  /** URL prefixes the frame proxy may fetch for this source (prefix match, so a shared host such
   *  as S3 is limited to the agency's own bucket path). */
  imagePrefixes: string[];
  fetch: () => Promise<TrafficCamera[]>;
}

const cam = (c: Omit<TrafficCamera, 'streamType'> & { streamType?: TrafficCamera['streamType'] }): TrafficCamera =>
  ({ streamType: 'jpg', ...c });

const ok = (lat: unknown, lon: unknown): boolean =>
  typeof lat === 'number' && typeof lon === 'number' && Number.isFinite(lat) && Number.isFinite(lon) && !(lat === 0 && lon === 0);

function xmlTag(block: string, name: string): string {
  const m = block.match(new RegExp(`<${name}>([\\s\\S]*?)</${name}>`));
  return m ? m[1].replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&quot;/g, '"').replace(/&apos;/g, "'").replace(/&amp;/g, '&').trim() : '';
}

export const CAMERA_SOURCES: CameraSource[] = [
  {
    id: 'tfl', name: 'Transport for London', country: 'GB',
    imagePrefixes: ['https://s3-eu-west-1.amazonaws.com/jamcams.tfl.gov.uk/'],
    fetch: async () => {
      const data = await fetchJSON<any[]>('https://api.tfl.gov.uk/Place/Type/JamCam');
      return (data ?? []).flatMap(c => {
        const img = c.additionalProperties?.find((p: any) => p.key === 'imageUrl')?.value as string | undefined;
        if (!ok(c.lat, c.lon) || !img) return [];
        return [cam({ id: `tfl-${String(c.id).replace('JamCams_', '')}`, lat: c.lat, lon: c.lon, name: c.commonName ?? 'JamCam',
          city: 'London', country: 'GB', source: 'tfl', sourceName: 'Transport for London', image: img, page: 'https://tfl.gov.uk/traffic/status/' })];
      });
    },
  },
  {
    id: 'lta-sg', name: 'Land Transport Authority (Singapore)', country: 'SG',
    imagePrefixes: ['https://images.data.gov.sg/api/traffic-images/'],
    fetch: async () => {
      const data = await fetchJSON<any>('https://api.data.gov.sg/v1/transport/traffic-images');
      return (data.items?.[0]?.cameras ?? []).flatMap((c: any) =>
        ok(c.location?.latitude, c.location?.longitude) && c.image
          ? [cam({ id: `sg-${c.camera_id}`, lat: c.location.latitude, lon: c.location.longitude, name: `LTA ${c.camera_id}`,
              city: 'Singapore', country: 'SG', source: 'lta-sg', sourceName: 'LTA Singapore', image: c.image,
              page: 'https://onemotoring.lta.gov.sg/content/onemotoring/home/driving/traffic_information/traffic-cameras.html' })]
          : []);
    },
  },
  {
    id: 'hk-td', name: 'Transport Department (Hong Kong)', country: 'HK',
    imagePrefixes: ['https://tdcctv.data.one.gov.hk/'],
    fetch: async () => {
      const r = await fetchWithTimeout('https://static.data.gov.hk/td/traffic-snapshot-images/code/Traffic_Camera_Locations_En.xml');
      if (!r.ok) throw new Error(`hk ${r.status}`);
      const xml = await r.text();
      const out: TrafficCamera[] = [];
      for (const block of xml.split('<image>').slice(1)) {
        const key = xmlTag(block, 'key'), url = xmlTag(block, 'url');
        const lat = parseFloat(xmlTag(block, 'latitude')), lon = parseFloat(xmlTag(block, 'longitude'));
        if (!key || !url || !ok(lat, lon)) continue;
        out.push(cam({ id: `hk-${key}`, lat, lon, name: xmlTag(block, 'description').replace(/\s*\[[^\]]*\]\s*$/, '') || key,
          city: xmlTag(block, 'district') || 'Hong Kong', country: 'HK', source: 'hk-td', sourceName: 'HK Transport Department',
          image: url.replace(/^http:/, 'https:'), page: 'https://www.td.gov.hk/en/transport_in_hong_kong/its/index.html' }));
      }
      return out;
    },
  },
  {
    id: 'digitraffic-fi', name: 'Fintraffic Digitraffic (Finland)', country: 'FI',
    imagePrefixes: ['https://weathercam.digitraffic.fi/'],
    fetch: async () => {
      const data = await fetchJSON<any>('https://tie.digitraffic.fi/api/weathercam/v1/stations', { headers: { 'Digitraffic-User': 'OiOi-EarthWatch' } });
      return (data.features ?? []).flatMap((f: any) => {
        const c = f.geometry?.coordinates, p = f.properties ?? {};
        const preset = (p.presets ?? [])[0];
        if (!Array.isArray(c) || !ok(c[1], c[0]) || !preset) return [];
        return [cam({ id: `fi-${f.id ?? p.id}`, lat: c[1], lon: c[0], name: p.name ?? 'Kelikamera', city: p.municipality, country: 'FI',
          source: 'digitraffic-fi', sourceName: 'Fintraffic Digitraffic', image: preset.imageUrl ?? `https://weathercam.digitraffic.fi/${preset.id}.jpg`,
          page: 'https://liikennetilanne.fintraffic.fi/' })];
      });
    },
  },
  {
    id: 'nzta', name: 'NZ Transport Agency Waka Kotahi', country: 'NZ',
    imagePrefixes: ['https://trafficnz.info/camera/', 'https://www.trafficnz.info/camera/'],
    fetch: async () => {
      const r = await fetchWithTimeout('https://trafficnz.info/service/traffic/rest/4/cameras/all', { headers: { Accept: 'application/xml' } });
      if (!r.ok) throw new Error(`nzta ${r.status}`);
      const xml = await r.text();
      const out: TrafficCamera[] = [];
      for (const raw of xml.split('<camera>').slice(1)) {
        const b = raw.split('</camera>')[0].replace(/<(journey|journeyLeg|region|way)>[\s\S]*?<\/\1>/g, '');
        const id = xmlTag(b, 'id'), img = xmlTag(b, 'imageUrl');
        const lat = parseFloat(xmlTag(b, 'latitude')), lon = parseFloat(xmlTag(b, 'longitude'));
        if (!id || !img || !ok(lat, lon) || xmlTag(b, 'offline') === 'true') continue;
        out.push(cam({ id: `nz-${id}`, lat, lon, name: xmlTag(b, 'name') || `NZTA ${id}`, country: 'NZ', source: 'nzta',
          sourceName: 'NZTA Waka Kotahi', image: img.startsWith('http') ? img.replace(/^http:/, 'https:') : `https://trafficnz.info${img}`,
          page: 'https://www.journeys.nzta.govt.nz/traffic-cameras' }));
      }
      return out;
    },
  },
  {
    id: 'caltrans', name: 'California Department of Transportation', country: 'US',
    imagePrefixes: ['https://cwwp2.dot.ca.gov/data/'],
    fetch: async () => {
      const data = await fetchJSON<any>('https://caltrans-gis.dot.ca.gov/arcgis/rest/services/CHhighway/CCTV/FeatureServer/0/query?where=1%3D1&outFields=*&f=json');
      return (data.features ?? []).flatMap((f: any) => {
        const p = f.attributes ?? {};
        return ok(p.latitude, p.longitude) && p.currentImageURL
          ? [cam({ id: `cal-${p.OBJECTID}`, lat: p.latitude, lon: p.longitude, name: p.locationName ?? 'Caltrans', city: p.nearbyPlace ?? p.county,
              country: 'US', source: 'caltrans', sourceName: 'Caltrans', image: String(p.currentImageURL).replace(/^http:/, 'https:'),
              page: 'https://quickmap.dot.ca.gov/' })]
          : [];
      });
    },
  },
  {
    id: 'drivebc', name: 'BC Ministry of Transportation (DriveBC)', country: 'CA',
    imagePrefixes: ['https://www.drivebc.ca/images/'],
    fetch: async () => {
      const data = await fetchJSON<any[]>('https://www.drivebc.ca/api/webcams/');
      return (data ?? []).flatMap(c => {
        const co = c.location?.coordinates;
        if (!Array.isArray(co) || !ok(co[1], co[0]) || !c.links?.imageDisplay) return [];
        return [cam({ id: `bc-${c.id}`, lat: co[1], lon: co[0], name: c.name ?? c.caption ?? 'DriveBC', city: 'British Columbia', country: 'CA',
          source: 'drivebc', sourceName: 'DriveBC', image: `https://www.drivebc.ca${String(c.links.imageDisplay).split('?')[0]}`, page: 'https://www.drivebc.ca/' })];
      });
    },
  },
];

/** Official government YouTube live embeds. Each entry must be verified first: the oEmbed
 *  author_url must equal the agency's own channel (see docs/cctv-whitelist.md). Empty until verified. */
export const OFFICIAL_YOUTUBE: TrafficCamera[] = [];

export async function fetchAllCameras(): Promise<{ cameras: TrafficCamera[]; failed: string[] }> {
  const res = await Promise.allSettled(CAMERA_SOURCES.map(s => s.fetch()));
  const cameras: TrafficCamera[] = [...OFFICIAL_YOUTUBE];
  const failed: string[] = [];
  res.forEach((r, i) => {
    if (r.status === 'fulfilled') cameras.push(...r.value);
    else failed.push(CAMERA_SOURCES[i].id);
  });
  if (cameras.length === 0) throw new Error('all camera sources failed');
  return { cameras, failed };
}

/** The frame proxy only fetches hosts declared by the camera's own whitelisted source. */
export function isAllowedImage(cameraSource: string, url: string): boolean {
  const s = CAMERA_SOURCES.find(x => x.id === cameraSource);
  if (!s) return false;
  try {
    const u = new URL(url);
    if (u.protocol !== 'https:') return false;
    const normalized = u.origin + u.pathname;
    if (normalized.includes('..')) return false;
    return s.imagePrefixes.some(p => normalized.startsWith(p));
  } catch {
    return false;
  }
}
