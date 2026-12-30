import Foundation

/// Lokale Ablage (Dokumente-Ordner) plus optionaler Abgleich über einen Ordner in iCloud Drive.
enum Store {
    static var docs: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0] }

    static func load<T: Decodable>(_ name: String, as: T.Type) -> T? {
        guard let d = try? Data(contentsOf: docs.appendingPathComponent(name)) else { return nil }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        return try? dec.decode(T.self, from: d)
    }

    static func save<T: Encodable>(_ v: T, _ name: String) {
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601; enc.outputFormatting = [.prettyPrinted]
        if let d = try? enc.encode(v) { try? d.write(to: docs.appendingPathComponent(name), options: .atomic) }
    }

    // MARK: iCloud-Drive-Ordner (kostenlos, ohne CloudKit)

    static let bookmarkKey = "syncFolderBookmark"

    static func setSyncFolder(_ url: URL) throws {
        let ok = url.startAccessingSecurityScopedResource()
        defer { if ok { url.stopAccessingSecurityScopedResource() } }
        let b = try url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        UserDefaults.standard.set(b, forKey: bookmarkKey)
    }

    static func syncFolder() -> URL? {
        guard let b = UserDefaults.standard.data(forKey: bookmarkKey) else { return nil }
        var stale = false
        let u = try? URL(resolvingBookmarkData: b, options: [], relativeTo: nil, bookmarkDataIsStale: &stale)
        if stale, let u { try? setSyncFolder(u) }
        return u
    }

    struct SyncResult { var tracks: [LibTrack]; var tours: [Tour]; var favorites: [Stop]; var message: String }

    /// Abgleich: Neuere Einträge gewinnen (nach Datum), GPX-Dateien im Ordner werden in die Bibliothek übernommen.
    static func sync(tracks: [LibTrack], tours: [Tour], favorites: [Stop]) -> SyncResult {
        guard let folder = syncFolder() else { return SyncResult(tracks: tracks, tours: tours, favorites: favorites, message: "Kein Sync-Ordner gewählt.") }
        let ok = folder.startAccessingSecurityScopedResource()
        defer { if ok { folder.stopAccessingSecurityScopedResource() } }
        let coord = NSFileCoordinator()
        var err: NSError?
        var result = SyncResult(tracks: tracks, tours: tours, favorites: favorites, message: "")
        coord.coordinate(writingItemAt: folder, options: [], error: &err) { dir in
            let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
            let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601; enc.outputFormatting = [.prettyPrinted]
            let fT = dir.appendingPathComponent("gripnavi-tracks.json")
            let fR = dir.appendingPathComponent("gripnavi-touren.json")
            let fF = dir.appendingPathComponent("gripnavi-favoriten.json")
            var t = tracks, r = tours, f = favorites
            var newT = 0, newR = 0
            if let d = try? Data(contentsOf: fT), let remote = try? dec.decode([LibTrack].self, from: d) {
                for x in remote where !t.contains(where: { $0.id == x.id }) { t.append(x); newT += 1 }
            }
            if let d = try? Data(contentsOf: fR), let remote = try? dec.decode([Tour].self, from: d) {
                for x in remote {
                    if let i = r.firstIndex(where: { $0.id == x.id }) { if x.saved > r[i].saved { r[i] = x } }
                    else { r.append(x); newR += 1 }
                }
            }
            if let d = try? Data(contentsOf: fF), let remote = try? dec.decode([Stop].self, from: d) {
                for x in remote where !f.contains(where: { $0.id == x.id }) { f.append(x) }
            }
            // lose GPX-Dateien im Ordner (z. B. aus dem Web-Planer gespeichert)
            let known = Set(t.map { $0.name })
            if let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
                for u in files where u.pathExtension.lowercased() == "gpx" {
                    if let d = try? Data(contentsOf: u), let g = try? GPX.parse(d, fallbackName: u.deletingPathExtension().lastPathComponent), !known.contains(g.name) {
                        t.append(LibTrack(name: g.name, points: g.points)); newT += 1
                    }
                }
            }
            try? enc.encode(t).write(to: fT, options: .atomic)
            try? enc.encode(r).write(to: fR, options: .atomic)
            try? enc.encode(f).write(to: fF, options: .atomic)
            result = SyncResult(tracks: t, tours: r, favorites: f, message: "Abgeglichen: \(newT) neue Tracks, \(newR) neue Touren.")
        }
        if let err { result.message = "Abgleich fehlgeschlagen: \(err.localizedDescription)" }
        return result
    }
}
