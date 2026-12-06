// OiOi Earth Watch · dark base style (built at runtime so labels follow the app language and
// the projection can switch between globe and flat).
// Copyright (c) 2026 Lixin Yin. MIT License.
//
// Sources (no API keys):
//  * NASA GIBS "VIIRS Black Marble" night-lights raster (public domain, NASA EOSDIS), z0–8
//  * OpenFreeMap planet vector tiles (OpenMapTiles schema, © OpenMapTiles © OpenStreetMap contributors)
// MapLibre keeps an on-disk ambient tile cache, so the last viewed area works offline.

import Foundation
import EarthWatchCore

enum MapStyle {
    static let gibsNight = "https://gibs.earthdata.nasa.gov/wmts/epsg3857/best/VIIRS_Black_Marble/default/2016-01-01/GoogleMapsCompatible_Level8/{z}/{y}/{x}.png"
    static let openFreeMapTiles = "https://tiles.openfreemap.org/planet"
    static let glyphs = "https://tiles.openfreemap.org/fonts/{fontstack}/{range}.pbf"

    /// OpenMapTiles name field for the UI language (falls back to Latin then local name).
    static func nameField(for languageCode: String) -> String {
        switch languageCode {
        case "zh-Hans": return "name:zh"
        case "zh-Hant": return "name:zh-Hant"
        case "pt-BR": return "name:pt"
        default: return "name:" + (languageCode.split(separator: "-").first.map(String.init) ?? "en")
        }
    }

    static func json(projection: Projection, language: String) -> [String: Any] {
        let name = nameField(for: language)
        // zh-Hant falls back to name:zh (Simplified) before Latin, so Chinese readers keep Chinese labels.
        let raw: [Any] = language == "zh-Hant"
            ? ["coalesce", ["get", name], ["get", "name:zh"], ["get", "name:latin"], ["get", "name"]]
            : ["coalesce", ["get", name], ["get", "name:latin"], ["get", "name"]]
        // OSM sometimes stores variants separated by ";" ("英国;英國"): show only the first one.
        func firstOf(_ sep: String, _ input: Any) -> [Any] {
            ["let", "s", input,
             ["case", [">", ["index-of", sep, ["var", "s"]], 0],
              ["slice", ["var", "s"], 0, ["index-of", sep, ["var", "s"]]],
              ["var", "s"]]]
        }
        let label: [Any] = firstOf(" / ", firstOf(";", ["to-string", raw]))
        return [
            "version": 8,
            "name": "OiOi Earth Watch Night",
            "projection": ["type": projection == .globe ? "globe" : "mercator"],
            // Atmosphere glow around the globe (ignored by renderers without sky support and on Mercator).
            "sky": [
                "sky-color": "#06101E",
                "horizon-color": "#1B4A6E",
                "fog-color": "#03060C",
                "sky-horizon-blend": 0.6,
                "horizon-fog-blend": 0.5,
                "fog-ground-blend": 0.9,
                "atmosphere-blend": ["interpolate", ["linear"], ["zoom"], 0, 0.85, 4, 0.6, 7, 0],
            ],
            "glyphs": glyphs,
            "sources": [
                "night": ["type": "raster", "tiles": [gibsNight], "tileSize": 256, "maxzoom": 8,
                          "attribution": "NASA EOSDIS GIBS · VIIRS Black Marble"],
                "ofm": ["type": "vector", "url": openFreeMapTiles,
                        "attribution": "OpenFreeMap © OpenMapTiles © OpenStreetMap contributors"],
            ],
            "layers": [
                ["id": "bg", "type": "background", "paint": ["background-color": "#03060C"]],
                ["id": "night-lights", "type": "raster", "source": "night",
                 "paint": ["raster-opacity": ["interpolate", ["linear"], ["zoom"], 0, 0.95, 7, 0.55, 9, 0.0],
                           "raster-saturation": -0.15, "raster-contrast": 0.1, "raster-fade-duration": 0]],
                ["id": "land", "type": "fill", "source": "ofm", "source-layer": "landcover", "minzoom": 6,
                 "paint": ["fill-color": "#101824", "fill-opacity": 0.6]],
                ["id": "water", "type": "fill", "source": "ofm", "source-layer": "water", "minzoom": 5,
                 "paint": ["fill-color": "#050B14", "fill-opacity": ["interpolate", ["linear"], ["zoom"], 5, 0, 7, 1]]],
                ["id": "roads", "type": "line", "source": "ofm", "source-layer": "transportation", "minzoom": 8,
                 "filter": ["in", ["get", "class"], ["literal", ["motorway", "trunk", "primary"]]],
                 "paint": ["line-color": "#2A3A52", "line-width": ["interpolate", ["linear"], ["zoom"], 8, 0.4, 14, 2.2]]],
                ["id": "boundaries", "type": "line", "source": "ofm", "source-layer": "boundary",
                 "filter": ["all", ["==", ["get", "admin_level"], 2], ["!=", ["get", "maritime"], 1]],
                 "paint": ["line-color": "#9CC8E6", "line-opacity": 0.28, "line-width": 0.6]],
                ["id": "coast", "type": "line", "source": "ofm", "source-layer": "water", "minzoom": 4,
                 "paint": ["line-color": "#9CC8E6", "line-opacity": 0.32, "line-width": 0.6]],
                ["id": "place-country", "type": "symbol", "source": "ofm", "source-layer": "place", "maxzoom": 6,
                 "filter": ["==", ["get", "class"], "country"],
                 "layout": ["text-field": label, "text-font": ["Noto Sans Regular"], "text-size": 11,
                            "text-transform": "uppercase", "text-letter-spacing": 0.08, "text-max-width": 8],
                 "paint": ["text-color": "rgba(235,242,250,0.45)", "text-halo-color": "rgba(3,6,12,0.8)", "text-halo-width": 1]],
                ["id": "place-city", "type": "symbol", "source": "ofm", "source-layer": "place", "minzoom": 4,
                 "filter": ["in", ["get", "class"], ["literal", ["city", "town"]]],
                 "layout": ["text-field": label, "text-font": ["Noto Sans Regular"],
                            "text-size": ["interpolate", ["linear"], ["zoom"], 4, 10, 10, 14], "text-max-width": 8],
                 "paint": ["text-color": "rgba(242,246,251,0.72)", "text-halo-color": "rgba(3,6,12,0.85)", "text-halo-width": 1.2]],
            ],
        ]
    }

    /// Writes the style to Caches and returns its file URL (MLNMapView loads styles by URL).
    static func fileURL(projection: Projection, language: String) -> URL {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let url = dir.appendingPathComponent("style-\(projection.rawValue)-\(language).json")
        if let data = try? JSONSerialization.data(withJSONObject: json(projection: projection, language: language), options: [.sortedKeys]) {
            try? data.write(to: url, options: .atomic)
        }
        return url
    }
}
