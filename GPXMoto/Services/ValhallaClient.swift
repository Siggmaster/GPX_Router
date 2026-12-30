import Foundation

/// Gleicher Routing-Dienst und gleiche Motorrad-Parameter wie der Web-Planer.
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
    }

    static func costing(_ o: RouteOptions) -> [String: Any] {
        ["motorcycle": [
            "use_highways": o.avoidHighways ? 0 : o.profile.useHighways,
            "use_tolls": o.avoidTolls ? 0 : 0.5,
            "use_ferry": o.avoidFerries ? 0 : 0.5,
            "use_trails": 0.1,
        ]]
    }

    static func route(_ pts: [Coord], options: RouteOptions) async throws -> PlannedRoute {
        guard pts.count >= 2 else { throw AppError("Mindestens Start und Ziel nötig.") }
        let locs = pts.map { ["lat": $0.lat, "lon": $0.lon, "type": "break"] as [String: Any] }
        let body: [String: Any] = [
            "locations": locs, "costing": "motorcycle", "costing_options": costing(options),
            "units": "kilometers", "directions_options": ["language": "de-DE", "units": "kilometers"],
        ]
        let legs = try await post("route", body)
        var acc = Acc()
        acc.append(legs, keepStart: true, keepArrival: true)
        return PlannedRoute(points: acc.points, maneuvers: acc.maneuvers, seconds: acc.seconds, source: .planned)
    }

    /// GPX-Track an Straßen anpassen und Abbiegehinweise erzeugen (wie traceSection im Web).
    static func trace(_ raw: [Coord], options: RouteOptions, name: String) async throws -> PlannedRoute {
        var pts = Geo.thin(raw, minKm: 0.025)
        if pts.count > 6000 { let step = Int(ceil(Double(pts.count) / 6000)); pts = pts.enumerated().filter { $0.offset % step == 0 || $0.offset == pts.count - 1 }.map(\.element) }
        guard pts.count >= 2 else { throw AppError("Der Track hat zu wenige Punkte.") }
        let ch = 400
        var acc = Acc()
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
            let last = k + ch - 1 >= pts.count - 1
            acc.append(legs, keepStart: k == 0, keepArrival: last)
            k += ch - 1
        }
        return PlannedRoute(points: acc.points, maneuvers: acc.maneuvers, seconds: acc.seconds, source: .gpx(name))
    }

    private struct Acc {
        var points: [Coord] = []
        var maneuvers: [Maneuver] = []
        var seconds = 0.0
        mutating func append(_ legs: [Leg], keepStart: Bool, keepArrival: Bool) {
            for (li, leg) in legs.enumerated() {
                let shape = Geo.decodePolyline6(leg.shape)
                guard !shape.isEmpty else { continue }
                let off = points.isEmpty ? 0 : points.count - 1
                points += points.isEmpty ? shape : Array(shape.dropFirst())
                for m in leg.maneuvers {
                    if (0...3).contains(m.type) && !(keepStart && li == 0 && off == 0) { continue }
                    if (4...6).contains(m.type) && !(keepArrival || li < legs.count - 1) { continue }
                    maneuvers.append(Maneuver(type: m.type, text: m.instruction,
                                              voice: Self.voiceText(m.verbalPreTransitionInstruction ?? m.instruction),
                                              index: min(off + m.beginShapeIndex, points.count - 1)))
                }
                seconds += leg.summary.time
            }
        }
        /// „Biegen Sie rechts ab.“ → „biegen Sie rechts ab“ (für „In 200 Metern …“). „Sie …“ bleibt groß.
        static func voiceText(_ s: String) -> String {
            var t = s.trimmingCharacters(in: .whitespaces)
            if t.hasSuffix(".") { t.removeLast() }
            if t.hasPrefix("Sie ") || t.isEmpty { return t }
            return t.prefix(1).lowercased() + t.dropFirst()
        }
    }

    private static func post(_ path: String, _ body: [String: Any]) async throws -> [Leg] {
        var req = URLRequest(url: base.appendingPathComponent(path), timeoutInterval: 45)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, resp) = try await URLSession.shared.data(for: req)
        let dec = JSONDecoder()
        dec.keyDecodingStrategy = .convertFromSnakeCase
        let r = try? dec.decode(Resp.self, from: data)
        if let trip = r?.trip { return trip.legs }
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        throw AppError("Routing fehlgeschlagen (HTTP \(code))\(r?.error.map { ": " + $0 } ?? "")")
    }
}
