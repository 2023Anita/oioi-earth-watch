// OiOi Earth Watch API contract. Mirrors ios-app/Packages/EarthWatchCore/Sources/EarthWatchCore/Models.swift.
// Copyright (c) 2026 Lixin Yin. MIT License.

export interface Env {
  SNAPSHOTS: KVNamespace;
  AIS_HUB: DurableObjectNamespace;
  AIR_HUB: DurableObjectNamespace;
  AISSTREAM_API_KEY?: string;
  /** "true" to use aisstream.io (off in 1.0). */
  AISSTREAM_ENABLED?: string;
  DIGITRAFFIC_USER?: string;
  APP_NAME?: string;
  ALLOWED_ORIGINS?: string;
}

export interface Envelope<T> {
  updatedAt: string; // ISO-8601
  source: string;
  data: T;
}

export interface Vessel {
  mmsi: number;
  name?: string;
  lat: number;
  lon: number;
  sog?: number;
  cog?: number;
  hdg?: number;
  nav?: number;
  type?: number;
  ts: number; // epoch ms
  dest?: string;
  call?: string;
  imo?: number;
  len?: number;
  beam?: number;
  draught?: number; // metres
  eta?: number; // AIS bit-field
}

export interface TLEGroup {
  group: string;
  sets: [string, string, string][];
}

export interface Earthquake {
  id: string;
  lat: number;
  lon: number;
  depth?: number;
  mag?: number;
  place?: string;
  time: number;
  url?: string;
  tsunami?: number;
  alert?: string;
}

export interface Incident {
  id: string;
  lat: number;
  lon: number;
  name: string;
  country?: string;
  root?: string;
  quad: number;
  goldstein?: number;
  tone?: number;
  articles: number;
  url: string;
  date: string;
}

export interface LiveChannel {
  id: string;
  name: string;
  city: string;
  country: string;
  lat: number;
  lon: number;
  url: string;
  language: string;
}

export interface TrafficCamera {
  id: string;
  lat: number;
  lon: number;
  name: string;
  city?: string;
  country: string;
  source: string; // whitelist id
  sourceName?: string;
  image?: string; // upstream still (the app loads it through /v1/cameras/:id/frame)
  stream?: string;
  streamType: 'jpg' | 'youtube';
  page?: string;
}

export interface LineFeature {
  id: string;
  name?: string;
  lines: number[][][]; // [[[lon, lat], ...], ...]
  weight?: number;
  color?: string;
}

export type BBox = { west: number; south: number; east: number; north: number };
