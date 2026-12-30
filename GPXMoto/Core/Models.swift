import Foundation
import CoreLocation

struct Coord: Codable, Hashable {
    var lat: Double
    var lon: Double
    init(_ lat: Double, _ lon: Double) { self.lat = lat; self.lon = lon }
    init(_ c: CLLocationCoordinate2D) { lat = c.latitude; lon = c.longitude }
    var cl: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: lat, longitude: lon) }
}

/// Gleiche Stufen und Valhalla-Werte wie der Web-Planer (routing.js → costingOptions).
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
    var avoidTolls = false
    var avoidFerries = false
}

struct Stop: Identifiable, Codable, Hashable {
    var id = UUID()
    var name: String
    var coord: Coord
}

struct Maneuver: Codable, Hashable {
    var type: Int
    var text: String
    /// Ansagetext ohne Großschreibung am Anfang, z. B. „biegen Sie rechts ab“.
    var voice: String
    /// Index in PlannedRoute.points
    var index: Int
    var isArrival: Bool { (4...6).contains(type) }
    var isStart: Bool { (0...3).contains(type) }
}

struct PlannedRoute {
    enum Source: Equatable { case planned, gpx(String) }
    var points: [Coord]
    var maneuvers: [Maneuver]
    var seconds: Double
    var source: Source
    let cum: [Double]

    init(points: [Coord], maneuvers: [Maneuver], seconds: Double, source: Source) {
        self.points = points
        self.maneuvers = maneuvers
        self.seconds = seconds
        self.source = source
        self.cum = Geo.cumulative(points)
    }

    var km: Double { cum.last ?? 0 }

    /// Umleitung bis Punkt j der alten Route, danach unverändert weiter (geplante Kurvenstrecke bleibt erhalten).
    static func splice(detour d: PlannedRoute, into r: PlannedRoute, at j: Int) -> PlannedRoute {
        let atEnd = j >= r.points.count - 1
        let tail = atEnd ? [] : Array(r.points[(j + 1)...])
        let pts = d.points + tail
        let off = d.points.count - 1 - j
        var ms = d.maneuvers.filter { atEnd || !$0.isArrival }
        ms += r.maneuvers.filter { $0.index > j }.map { m in var x = m; x.index += off; return x }
        let remFrac = r.km > 0 ? max(0, 1 - r.cum[min(j, r.cum.count - 1)] / r.km) : 0
        return PlannedRoute(points: pts, maneuvers: ms, seconds: d.seconds + r.seconds * remFrac, source: r.source)
    }
}

struct AppError: LocalizedError {
    let message: String
    init(_ m: String) { message = m }
    var errorDescription: String? { message }
}

enum Fmt {
    static func km(_ km: Double) -> String {
        if km < 1 { return "\(Int((km * 1000 / 10).rounded() * 10)) m" }
        return km.formatted(.number.precision(.fractionLength(km < 10 ? 1 : 0)).locale(Locale(identifier: "de_DE"))) + " km"
    }
    static func duration(_ s: Double) -> String {
        let m = Int((s / 60).rounded())
        return m >= 60 ? "\(m / 60) h \(m % 60) min" : "\(m) min"
    }
}
