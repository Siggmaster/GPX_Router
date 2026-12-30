import Foundation

/// Routing, Map-Matching und Höhen über Valhalla (gleicher Dienst und Motorrad-Parameter wie V70).
enum ValhallaClient {
    static let base = URL(string: "https://valhalla1.openstreetmap.de")!

    private struct Resp: Decodable { let trip: Trip?; let error: String? }
    private struct Trip: Decodable { let legs: [Leg] }
    private struct Leg: Decodable { let shape: String; let maneuvers: [VM]; let summary: Summary }
    private struct Summary: Decodable { let length: Double; let time: Double }
    private struct VM: Decodable {
        let type: Int
        let instruction: String
        let verbalPreTransitionInstruction: String?
        let beginShapeIndex: Int
        let time: Double?
    }

    static func costing(_ o: RouteOptions) -> [String: Any] {
        ["motorcycle": [
            "use_highways": o.avoidHighways ? 0 : o.profile.useHighways,
            "use_primary": o.avoidMain ? 0.1 : 0.5,
            "use_tolls": o.avoidTolls ? 0 : 0.5,
            "use_ferry": o.avoidFerries ? 0 : 0.5,
            "use_trails": 0.1,
        ]]
    }

    /// Route über Punkte. Typ "break" = Halt mit Ansage, "through" = Shaping Point.
    static func route(_ locs: [(Coord, String)], options: RouteOptions) async throws -> PlannedRoute {
        guard locs.count >= 2 else { throw AppError("Mindestens Start und Ziel nötig.") }
        var parts: [PlannedRoute] = []
        var k = 0
        // Valhalla verarbeitet je Anfrage begrenzt viele Punkte → in Blöcken zu 20
        while k < locs.count - 1 {
            var chunk = Array(locs[k..<min(k + 20, locs.count)])
            chunk[0].1 = "break"; chunk[chunk.count - 1].1 = "break"
            let body: [String: Any] = [
                "locations": chunk.map { ["lat": $0.0.lat, "lon": $0.0.lon, "type": $0.1] as [String: Any] },
                "costing": "motorcycle", "costing_options": costing(options),
                "units": "kilometers", "directions_options": ["language": "de-DE", "units": "kilometers"],
            ]
            let legs = try await post("route", body)
            parts.append(build(legs, keepStart: true, keepArrival: true, source: .planned))
            k += 19
        }
        return parts.count == 1 ? parts[0] : PlannedRoute.concat(parts, source: .planned)
    }

    static func route(_ pts: [Coord], options: RouteOptions) async throws -> PlannedRoute {
        try await route(pts.map { ($0, "break") }, options: options)
    }

    /// GPX-Track an Straßen anpassen und Abbiegehinweise erzeugen.
    static func trace(_ raw: [Coord], options: RouteOptions, name: String) async throws -> PlannedRoute {
        var pts = Geo.thin(raw, minKm: 0.025)
        if pts.count > 6000 { let step = Int(ceil(Double(pts.count) / 6000)); pts = pts.enumerated().filter { $0.offset % step == 0 || $0.offset == pts.count - 1 }.map(\.element) }
        guard pts.count >= 2 else { throw AppError("Der Track hat zu wenige Punkte.") }
        let ch = 400
        var parts: [PlannedRoute] = []
        var k = 0
        while k < pts.count - 1 {
            let part = Array(pts[k..<min(k + ch, pts.count)])
            let shape = part.enumerated().map { i, p in
                ["lat": p.lat, "lon": p.lon, "type": (i == 0 || i == part.count - 1) ? "break" : "via"] as [String: Any]
            }
            let body: [String: Any] = [
                "shape": shape, "costing": "motorcycle", "costing_options": costing(options), "shape_match": "map_snap",
                "units": "kilometers", "directions_options": ["language": "de-DE", "units": "kilometers"],
                "trace_options": ["search_radius": 40, "gps_accuracy": 10, "breakage_distance": 3000],
            ]
            let legs = try await post("trace_route", body)
            parts.append(build(legs, keepStart: k == 0, keepArrival: k + ch - 1 >= pts.count - 1, source: .gpx(name)))
            k += ch - 1
        }
        return PlannedRoute.concat(parts, source: .gpx(name))
    }

    /// Höhen entlang der Route (max. 300 Stützstellen).
    static func profile(for pts: [Coord], cum: [Double]) async throws -> [ProfilePoint] {
        guard pts.count >= 2 else { return [] }
        let n = min(300, pts.count)
        let idx = (0..<n).map { Int((Double($0) / Double(n - 1) * Double(pts.count - 1)).rounded()) }
        let body: [String: Any] = ["shape": idx.map { ["lat": pts[$0].lat, "lon": pts[$0].lon] }, "range": false]
        var req = URLRequest(url: base.appendingPathComponent("height"), timeoutInterval: 30)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, _) = try await URLSession.shared.data(for: req)
        struct H: Decodable { let height: [Double?]? }
        guard let h = try JSONDecoder().decode(H.self, from: data).height else { throw AppError("Keine Höhendaten") }
        return zip(idx, h).enumerated().compactMap { i, e in e.1.map { ProfilePoint(id: i, km: cum[e.0], ele: $0) } }
    }

    private static func build(_ legs: [Leg], keepStart: Bool, keepArrival: Bool, source: PlannedRoute.Source) -> PlannedRoute {
        var points: [Coord] = [], maneuvers: [Maneuver] = [], seconds = 0.0
        for (li, leg) in legs.enumerated() {
            let shape = Geo.decodePolyline6(leg.shape)
            guard !shape.isEmpty else { continue }
            let off = points.isEmpty ? 0 : points.count - 1
            points += points.isEmpty ? shape : Array(shape.dropFirst())
            var t = seconds
            for m in leg.maneuvers {
                defer { t += m.time ?? 0 }
                if (0...3).contains(m.type) && !(keepStart && li == 0) { continue }
                if (4...6).contains(m.type) && !(keepArrival || li < legs.count - 1) { continue }
                maneuvers.append(Maneuver(type: m.type, text: m.instruction,
                                          voice: voiceText(m.verbalPreTransitionInstruction ?? m.instruction),
                                          index: min(off + m.beginShapeIndex, points.count - 1), startSec: t))
            }
            seconds += leg.summary.time
        }
        return PlannedRoute(points: points, maneuvers: maneuvers, seconds: seconds, source: source)
    }

    /// „Biegen Sie rechts ab.“ → „biegen Sie rechts ab“. „Sie …“ bleibt groß.
    static func voiceText(_ s: String) -> String {
        var t = s.trimmingCharacters(in: .whitespaces)
        if t.hasSuffix(".") { t.removeLast() }
        if t.hasPrefix("Sie ") || t.isEmpty { return t }
        return t.prefix(1).lowercased() + t.dropFirst()
    }

    private static func post(_ path: String, _ body: [String: Any]) async throws -> [Leg] {
        var req = URLRequest(url: base.appendingPathComponent(path), timeoutInterval: 45)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let data: Data, resp: URLResponse
        do { (data, resp) = try await URLSession.shared.data(for: req) }
        catch { throw AppError("Routing-Dienst nicht erreichbar. Internetverbindung prüfen.") }
        let dec = JSONDecoder()
        dec.keyDecodingStrategy = .convertFromSnakeCase
        let r = try? dec.decode(Resp.self, from: data)
        if let trip = r?.trip { return trip.legs }
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        throw AppError("Routing fehlgeschlagen (HTTP \(code))\(r?.error.map { ": " + $0 } ?? "")")
    }
}
