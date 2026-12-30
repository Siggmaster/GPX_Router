import MapKit

enum BaseMap: String, CaseIterable, Identifiable, Codable {
    case apple, esri, topo
    var id: String { rawValue }
    var title: String {
        switch self { case .apple: return "Apple Karten"; case .esri: return "Straßenkarte (wie V70)"; case .topo: return "Topografisch (OpenTopoMap)" }
    }
    var template: String? {
        switch self {
        case .apple: return nil
        case .esri: return "https://server.arcgisonline.com/ArcGIS/rest/services/World_Street_Map/MapServer/tile/{z}/{y}/{x}"
        case .topo: return "https://tile.opentopomap.org/{z}/{x}/{y}.png"
        }
    }
    var maxZoom: Int { self == .topo ? 17 : 19 }
}

/// Kachel-Ebene mit Plattenspeicher, damit Karten unterwegs auch offline verfügbar sind.
final class CachedTileOverlay: MKTileOverlay {
    let key: String
    init(template: String, key: String, maxZoom: Int = 19) {
        self.key = key
        super.init(urlTemplate: template)
        maximumZ = maxZoom
    }

    static var cacheRoot: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("tiles", isDirectory: true)
    }

    func file(_ p: MKTileOverlayPath) -> URL {
        Self.cacheRoot.appendingPathComponent("\(key)/\(p.z)/\(p.x)/\(p.y).tile")
    }

    override func loadTile(at path: MKTileOverlayPath, result: @escaping (Data?, Error?) -> Void) {
        let f = file(path)
        if let d = try? Data(contentsOf: f) { result(d, nil); return }
        var req = URLRequest(url: url(forTilePath: path), timeoutInterval: 20)
        req.setValue("Grip-Navi/1.0 (iOS)", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: req) { d, r, e in
            if let d, (r as? HTTPURLResponse)?.statusCode == 200 {
                try? FileManager.default.createDirectory(at: f.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? d.write(to: f)
            }
            result(d, e)
        }.resume()
    }

    /// Kacheln entlang der Route laden (Zoom 9–14, 1 Kachel Rand, max. 4000).
    static func download(route: [Coord], base: BaseMap, progress: @escaping @Sendable (Int, Int) -> Void) async -> Int {
        guard let t = base.template else { return 0 }
        let ov = CachedTileOverlay(template: t, key: base.rawValue, maxZoom: base.maxZoom)
        var set = Set<String>()
        var paths: [MKTileOverlayPath] = []
        for z in 9...14 {
            let n = pow(2.0, Double(z))
            for p in Geo.thin(route, minKm: 40_000 / n / 2) + [route.last].compactMap({ $0 }) {
                let x = Int((p.lon + 180) / 360 * n)
                let lr = p.lat * .pi / 180
                let y = Int((1 - log(tan(lr) + 1 / cos(lr)) / .pi) / 2 * n)
                for dx in -1...1 { for dy in -1...1 {
                    let k = "\(z)/\(x + dx)/\(y + dy)"
                    if set.insert(k).inserted { paths.append(MKTileOverlayPath(x: x + dx, y: y + dy, z: z, contentScaleFactor: 2)) }
                } }
            }
        }
        paths = Array(paths.prefix(4000))
        var done = 0
        for chunk in stride(from: 0, to: paths.count, by: 8).map({ Array(paths[$0..<min($0 + 8, paths.count)]) }) {
            await withTaskGroup(of: Void.self) { g in
                for p in chunk {
                    g.addTask {
                        if FileManager.default.fileExists(atPath: ov.file(p).path) { return }
                        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in ov.loadTile(at: p) { _, _ in c.resume() } }
                    }
                }
            }
            done += chunk.count
            progress(done, paths.count)
        }
        return paths.count
    }

    static func cacheSizeMB() -> Double {
        guard let en = FileManager.default.enumerator(at: cacheRoot, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var s = 0
        for case let u as URL in en { s += (try? u.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0 }
        return Double(s) / 1_048_576
    }

    static func clearCache() { try? FileManager.default.removeItem(at: cacheRoot) }
}
