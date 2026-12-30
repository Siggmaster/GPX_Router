import Foundation

/// Baut die Route aus Start, Zielen, Shaping Points und GPX-Abschnitten (wie die Routenreihenfolge in V70).
enum RouteBuilder {
    static func build(start: Coord?, stops: [Stop], tracks: [LibTrack], options: RouteOptions) async throws -> PlannedRoute {
        var pending: [(Coord, String)] = start.map { [($0, "break")] } ?? []
        var parts: [PlannedRoute] = []
        var notes: [String] = []
        func flush() async throws {
            if pending.count >= 2 { parts.append(try await ValhallaClient.route(pending, options: options)) }
        }
        for s in stops {
            switch s.kind {
            case .place: pending.append((s.coord, "break"))
            case .shaping: pending.append((s.coord, "through"))
            case .gpx(let id, let rev):
                guard let t = tracks.first(where: { $0.id == id }), t.points.count >= 2 else {
                    notes.append("GPX „\(s.name)“ nicht mehr in der Bibliothek – übersprungen"); continue
                }
                let pts = rev ? Array(t.points.reversed()) : t.points
                pending.append((pts[0], "break"))
                try await flush()
                do { parts.append(try await ValhallaClient.trace(pts, options: options, name: t.name)) }
                catch {
                    notes.append("GPX „\(t.name)“: Map-Matching fehlgeschlagen, Stützpunkte verwendet")
                    let step = max(1, pts.count / 40)
                    let via = pts.enumerated().filter { $0.offset % step == 0 || $0.offset == pts.count - 1 }.map { ($0.element, "through") }
                    parts.append(try await ValhallaClient.route(via, options: options))
                }
                pending = [(pts[pts.count - 1], "break")]
            }
        }
        if let last = pending.last, last.1 == "through" { pending[pending.count - 1].1 = "break" }
        try await flush()
        guard !parts.isEmpty else { throw AppError("Bitte mindestens ein Ziel hinzufügen.") }
        var r = parts.count == 1 ? parts[0] : PlannedRoute.concat(parts, source: .planned)
        r.notes += notes
        return r
    }
}
