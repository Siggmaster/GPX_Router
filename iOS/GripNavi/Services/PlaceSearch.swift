import MapKit

/// Zielsuche: zuerst Apple Maps (MKLocalSearch), bei Fehler oder ohne Treffer Nominatim (wie V70).
enum PlaceSearch {
    static func search(_ q: String, near: Coord?) async throws -> [Stop] {
        let text = q.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count >= 2 else { return [] }
        let req = MKLocalSearch.Request()
        req.naturalLanguageQuery = text
        req.resultTypes = [.address, .pointOfInterest]
        if let near { req.region = MKCoordinateRegion(center: near.cl, latitudinalMeters: 400_000, longitudinalMeters: 400_000) }
        if let r = try? await MKLocalSearch(request: req).start(), !r.mapItems.isEmpty {
            return r.mapItems.prefix(8).map { item in
                // iOS 26: location / addressRepresentations statt placemark
                let parts = [item.name, item.addressRepresentations?.cityWithContext].compactMap { $0 }.reduce(into: [String]()) { a, s in if !a.contains(s) { a.append(s) } }
                return Stop(name: parts.joined(separator: ", "), coord: Coord(item.location.coordinate))
            }
        }
        return try await nominatim(text)
    }

    private struct NR: Decodable { let lat: String; let lon: String; let display_name: String }

    static func nominatim(_ q: String) async throws -> [Stop] {
        var c = URLComponents(string: "https://nominatim.openstreetmap.org/search")!
        c.queryItems = [.init(name: "format", value: "json"), .init(name: "limit", value: "8"),
                        .init(name: "accept-language", value: "de"), .init(name: "q", value: q)]
        var req = URLRequest(url: c.url!, timeoutInterval: 15)
        req.setValue("Grip-Navi/0.3 (iOS)", forHTTPHeaderField: "User-Agent")
        let (data, _) = try await URLSession.shared.data(for: req)
        let rows = try JSONDecoder().decode([NR].self, from: data)
        return rows.compactMap { r in
            guard let la = Double(r.lat), let lo = Double(r.lon) else { return nil }
            return Stop(name: r.display_name.components(separatedBy: ", ").prefix(3).joined(separator: ", "), coord: Coord(la, lo))
        }
    }
}
