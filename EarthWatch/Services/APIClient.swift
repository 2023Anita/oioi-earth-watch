// OiOi Earth Watch · configuration, optional Worker API client and the offline snapshot cache.
// Copyright (c) 2026 Lixin Yin. MIT License.

import Foundation
import EarthWatchCore

/// Values injected from Config/*.xcconfig through Info.plist. Nothing secret is compiled in.
struct AppConfig: Sendable {
    /// Optional Cloudflare Worker (worker/). nil = read every layer straight from the public sources.
    let apiBase: URL?
    /// The linked MapLibre build renders "projection: globe" (pre-release globe builds only).
    let globeEnabled: Bool

    static let current: AppConfig = {
        let info = Bundle.main.infoDictionary ?? [:]
        func str(_ k: String) -> String? {
            guard let s = (info[k] as? String)?.trimmingCharacters(in: .whitespaces), !s.isEmpty,
                  !s.contains("REPLACE_ME"), !s.contains("example"), !s.contains("<"), !s.hasPrefix("$(") else { return nil }
            return s
        }
        let api = str("EWAPIBaseURL").flatMap(URL.init(string:)).flatMap { $0.scheme == "https" && $0.host != nil ? $0 : nil }
        return AppConfig(apiBase: api, globeEnabled: str("EWGlobeEnabled")?.uppercased() == "YES")
    }()

    /// A Worker URL is configured (adds server-only layers such as air lanes).
    var serverEnabled: Bool { apiBase != nil }
}

enum APIError: Error {
    case http(Int)
    case offline
    case decoding(Error)
}

/// Thin async client for worker/src/index.ts. Every endpoint returns an `Envelope`.
/// Uses ETag / If-None-Match so unchanged snapshots cost one tiny 304.
actor APIClient {
    /// nil when no Worker is configured (direct mode).
    static let shared: APIClient? = AppConfig.current.apiBase.map { APIClient(base: $0) }

    private let base: URL
    private let session: URLSession
    private let decoder = APIDecoder.make()
    private var etags: [String: String] = [:]

    init(base: URL) {
        self.base = base
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 15
        cfg.waitsForConnectivity = false
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.httpAdditionalHeaders = ["Accept": "application/json", "Accept-Encoding": "gzip, br"]
        cfg.urlCache = nil
        session = URLSession(configuration: cfg)
    }

    enum Endpoint {
        case ships(GeoBounds?)
        case naval
        case shipTrack(Int)
        case satellites
        case earthquakes
        case incidents
        case channels
        case cameras
        case seaLanes
        case airLanes

        var path: String {
            switch self {
            case .ships: return "v1/ships"
            case .naval: return "v1/ships/naval"
            case .shipTrack(let m): return "v1/ships/\(m)/track"
            case .satellites: return "v1/satellites"
            case .earthquakes: return "v1/earthquakes"
            case .incidents: return "v1/incidents"
            case .channels: return "v1/live-news"
            case .cameras: return "v1/cameras"
            case .seaLanes: return "v1/lanes/sea"
            case .airLanes: return "v1/lanes/air"
            }
        }

        var query: [URLQueryItem] {
            if case .ships(let b?) = self {
                return [URLQueryItem(name: "bbox", value: String(format: "%.3f,%.3f,%.3f,%.3f", b.west, b.south, b.east, b.north))]
            }
            return []
        }
    }

    /// Returns nil when the server answers 304 (nothing new since the last call).
    func fetch<T: Codable & Sendable>(_ e: Endpoint, as: T.Type) async throws -> (Envelope<T>, Data)? {
        var comps = URLComponents(url: base.appendingPathComponent(e.path), resolvingAgainstBaseURL: false)!
        if !e.query.isEmpty { comps.queryItems = e.query }
        var req = URLRequest(url: comps.url!)
        let key = comps.url!.absoluteString
        if let tag = etags[key] { req.setValue(tag, forHTTPHeaderField: "If-None-Match") }
        let (data, resp): (Data, URLResponse)
        do { (data, resp) = try await session.data(for: req) } catch { throw APIError.offline }
        guard let http = resp as? HTTPURLResponse else { throw APIError.offline }
        if http.statusCode == 304 { return nil }
        guard (200..<300).contains(http.statusCode) else { throw APIError.http(http.statusCode) }
        if let tag = http.value(forHTTPHeaderField: "ETag") { etags[key] = tag }
        do { return (try decoder.decode(Envelope<T>.self, from: data), data) } catch { throw APIError.decoding(error) }
    }

    /// Camera still through the Worker's HTTPS proxy (only whitelisted agency hosts).
    func cameraFrameURL(id: String) -> URL {
        base.appendingPathComponent("v1/cameras/\(id)/frame")
    }
}

/// Last good snapshot of every layer on disk, so a cold start draws real data in < 1 s and the
/// app stays useful offline. Files live in Caches (the OS may purge them; that is fine).
actor SnapshotCache {
    static let shared = SnapshotCache()
    private let dir: URL
    private let decoder = APIDecoder.make()

    init() {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        dir = caches.appendingPathComponent("snapshots", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    func store<T: Codable & Sendable>(_ env: Envelope<T>, as name: String) {
        if let data = try? APIDecoder.makeEncoder().encode(env) { store(data, as: name) }
    }

    func store(_ data: Data, as name: String) {
        try? data.write(to: dir.appendingPathComponent(name + ".json"), options: .atomic)
    }

    func load<T: Codable & Sendable>(_ name: String, as: T.Type) -> Envelope<T>? {
        guard let data = try? Data(contentsOf: dir.appendingPathComponent(name + ".json")) else { return nil }
        return try? decoder.decode(Envelope<T>.self, from: data)
    }

    func clear() {
        try? FileManager.default.removeItem(at: dir)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
}
