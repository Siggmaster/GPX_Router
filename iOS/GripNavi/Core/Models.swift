import Foundation
import CoreLocation

struct Coord: Codable, Hashable {
    var lat: Double
    var lon: Double
    init(_ lat: Double, _ lon: Double) { self.lat = lat; self.lon = lon }
    init(_ c: CLLocationCoordinate2D) { lat = c.latitude; lon = c.longitude }
    var cl: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: lat, longitude: lon) }
}

/// Gleiche Stufen und Valhalla-Werte wie V70.
enum RouteProfile: String, Codable, CaseIterable, Identifiable {
    case fast, balanced, curvy, verycurvy
    var id: String { rawValue }
    var title: String {
        switch self {
        case .fast: return "Schnell"
        case .balanced: return "Ausgewogen"
        case .curvy: return "Kurvig"
        case .verycurvy: return "Sehr kurvig"
        }
    }
    var useHighways: Double {
        switch self {
        case .fast: return 1
        case .balanced: return 0.5
        case .curvy: return 0.1
        case .verycurvy: return 0
        }
    }
}

struct RouteOptions: Codable, Equatable {
    var profile: RouteProfile = .balanced
    var avoidHighways = false
    var avoidMain = false
    var avoidTolls = false
    var avoidFerries = false
}

/// Art eines Routenpunkts: Ziel, Shaping Point (Durchfahrt ohne Halt) oder GPX-Abschnitt aus der Bibliothek.
enum StopKind: Codable, Hashable {
    case place
    case shaping
    case gpx(UUID, Bool)   // Track-ID, umgekehrt
}

struct Stop: Identifiable, Codable, Hashable {
    var id = UUID()
    var name: String
    var coord: Coord
    var kind: StopKind = .place
    var isGPX: Bool { if case .gpx = kind { return true }; return false }
}

struct Maneuver: Codable, Hashable {
    var type: Int
    var text: String
    var voice: String
    var index: Int
    /// Geplante Fahrzeit in Sekunden ab Routenstart bis zu diesem Manöver (echte Ankunftszeiten für den Regen-Check).
    var startSec: Double = 0
    var isArrival: Bool { (4...6).contains(type) }
    var isStart: Bool { (0...3).contains(type) }
}

struct ProfilePoint: Identifiable, Hashable {
    var id: Int
    var km: Double
    var ele: Double
}

struct PlannedRoute {
    enum Source: Equatable { case planned, gpx(String) }
    var points: [Coord]
    var maneuvers: [Maneuver]
    var seconds: Double
    var source: Source
    var notes: [String] = []
    var profile: [ProfilePoint] = []
    let cum: [Double]

    init(points: [Coord], maneuvers: [Maneuver], seconds: Double, source: Source) {
        self.points = points
        self.maneuvers = maneuvers
        self.seconds = seconds
        self.source = source
        self.cum = Geo.cumulative(points)
    }

    var km: Double { cum.last ?? 0 }

    var ascent: (up: Double, down: Double) {
        var up = 0.0, down = 0.0
        var last: Double?
        for p in profile {
            guard let l = last else { last = p.ele; continue }
            let d = p.ele - l
            if abs(d) >= 4 { if d > 0 { up += d } else { down -= d }; last = p.ele }
        }
        return (up, down)
    }

    /// Geplante Fahrzeit bis km (über Manöverzeiten, sonst anteilig).
    func secAt(km k: Double) -> Double {
        guard km > 0 else { return 0 }
        let ms = maneuvers.filter { $0.index < cum.count }
        guard ms.count >= 2 else { return seconds * min(1, max(0, k / km)) }
        var prev = (km: 0.0, sec: 0.0)
        for m in ms {
            let mk = cum[m.index]
            if mk >= k {
                let span = mk - prev.km
                let t = span > 0 ? (k - prev.km) / span : 0
                return prev.sec + (m.startSec - prev.sec) * t
            }
            prev = (mk, m.startSec)
        }
        let span = km - prev.km
        let t = span > 0 ? (k - prev.km) / span : 1
        return prev.sec + (seconds - prev.sec) * min(1, t)
    }

    /// Teile zu einer Route verbinden (Anschlusspunkt nicht doppelt).
    static func concat(_ parts: [PlannedRoute], source: Source) -> PlannedRoute {
        var pts: [Coord] = [], ms: [Maneuver] = [], secs = 0.0
        for (i, p) in parts.enumerated() where !p.points.isEmpty {
            let off = pts.isEmpty ? 0 : pts.count - 1
            pts += pts.isEmpty ? p.points : Array(p.points.dropFirst())
            for m in p.maneuvers {
                if m.isStart && i > 0 { continue }
                if m.isArrival && i < parts.count - 1 { continue }
                var x = m; x.index = min(m.index + off, pts.count - 1); x.startSec += secs
                ms.append(x)
            }
            secs += p.seconds
        }
        var r = PlannedRoute(points: pts, maneuvers: ms, seconds: secs, source: source)
        r.notes = parts.flatMap(\.notes)
        return r
    }

    /// Umleitung bis Punkt j der alten Route, danach unverändert weiter (geplante Kurvenstrecke bleibt erhalten).
    static func splice(detour d: PlannedRoute, into r: PlannedRoute, at j: Int) -> PlannedRoute {
        let atEnd = j >= r.points.count - 1
        let tail = atEnd ? [] : Array(r.points[(j + 1)...])
        let pts = d.points + tail
        let off = d.points.count - 1 - j
        let base = r.secAt(km: r.cum[min(j, r.cum.count - 1)])
        var ms = d.maneuvers.filter { atEnd || !$0.isArrival }
        ms += r.maneuvers.filter { $0.index > j }.map { m in var x = m; x.index += off; x.startSec = m.startSec - base + d.seconds; return x }
        let remFrac = r.km > 0 ? max(0, 1 - r.cum[min(j, r.cum.count - 1)] / r.km) : 0
        return PlannedRoute(points: pts, maneuvers: ms, seconds: d.seconds + r.seconds * remFrac, source: r.source)
    }
}

struct LibTrack: Identifiable, Codable, Hashable {
    var id = UUID()
    var name: String
    var points: [Coord]
    var visible = true
    var pinned = false
    var added = Date()
    var km: Double { Geo.cumulative(points).last ?? 0 }
}

struct Tour: Identifiable, Codable, Hashable {
    var id = UUID()
    var name: String
    var saved = Date()
    var stops: [Stop]
    var useLocationAsStart: Bool
    var options: RouteOptions
    var km: Double
    var seconds: Double
}

struct AppError: LocalizedError {
    let message: String
    init(_ m: String) { message = m }
    var errorDescription: String? { message }
}

enum Fmt {
    static var miles = false
    static func km(_ km: Double) -> String {
        if miles {
            let mi = km / 1.609344
            if mi < 0.2 { return "\(Int((km * 3280.84 / 50).rounded() * 50)) ft" }
            return mi.formatted(.number.precision(.fractionLength(mi < 10 ? 1 : 0)).locale(Locale(identifier: "de_DE"))) + " mi"
        }
        if km < 1 { return "\(Int((km * 1000 / 10).rounded() * 10)) m" }
        return km.formatted(.number.precision(.fractionLength(km < 10 ? 1 : 0)).locale(Locale(identifier: "de_DE"))) + " km"
    }
    static func duration(_ s: Double) -> String {
        let m = Int((s / 60).rounded())
        return m >= 60 ? "\(m / 60) h \(m % 60) min" : "\(m) min"
    }
    static func time(_ d: Date) -> String { d.formatted(date: .omitted, time: .shortened) }
}
