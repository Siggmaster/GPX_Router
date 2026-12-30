import CoreLocation

struct NavSnapshot {
    var pos: Coord
    var km: Double
    var remKm: Double
    var remSec: Double
    var distToRouteM: Double
    var offRoute: Bool
    var arrived: Bool
    var next: Maneuver?
    var nextDistKm: Double
    var then: Maneuver?
    var speedKmh: Double?
    var heading: Double?
}

/// Portierung von engine.js (GPX Navigator 2.0 v1.6): Fenstersuche, 3 Fixes bis „Route verlassen“,
/// Ansagestufen 800/200/40 m bzw. 1500/400/80 m ab 70 km/h.
final class NavigationEngine {
    let route: PlannedRoute
    private(set) var lastIdx = 0
    private(set) var lastKm = 0.0
    private var offFixes = 0
    private var offSpoken = false
    private var arrivedSent = false
    private var fired = Set<String>()
    private var heading: Double?
    private var lastHeadPos: Coord?

    init(route: PlannedRoute) { self.route = route }

    func update(_ loc: CLLocation) -> (NavSnapshot, [String]) {
        let p = Coord(loc.coordinate), pts = route.points, cum = route.cum
        var say: [String] = []
        var n = Geo.nearest(pts, cum, p, from: lastIdx - 30, to: lastIdx + 600)
        if n.distM > 300 {
            let g = Geo.nearest(pts, cum, p, from: 0, to: pts.count - 2)
            if g.distM < n.distM { n = g }
        }
        let acc = loc.horizontalAccuracy >= 0 ? loc.horizontalAccuracy : 999
        let offNow = n.distM > max(120, acc * 2) && acc <= 80
        if offNow { offFixes += 1 } else { offFixes = 0; offSpoken = false; lastIdx = n.index; lastKm = n.km }
        let off = offFixes >= 3
        if off && !offSpoken { offSpoken = true; say.append("Route verlassen") }

        let speed: Double? = loc.speed >= 0 ? loc.speed * 3.6 : nil
        if loc.course >= 0 && loc.speed > 1.5 { heading = loc.course }
        else if let h = lastHeadPos, Geo.dist(h, p) > 0.012, acc < 40 { heading = Geo.bearing(h, p) }
        if lastHeadPos == nil || Geo.dist(lastHeadPos!, p) > 0.012 { lastHeadPos = p }

        let km = off ? lastKm : n.km
        let total = route.km, remKm = max(0, total - km)
        let remSec = total > 0 ? route.seconds * remKm / total : 0
        let arrived = remKm < 0.03
        if arrived && !arrivedSent { arrivedSent = true; say.append("Sie haben Ihr Ziel erreicht") }

        var next: Maneuver?, then: Maneuver?, nextDist = 0.0
        if !off && !arrived {
            let ms = route.maneuvers
            let at = { (m: Maneuver) in cum[min(m.index, cum.count - 1)] }
            if let i = ms.firstIndex(where: { !$0.isStart && at($0) > km - 0.015 }) {
                let m = ms[i]
                next = m
                nextDist = max(0, at(m) - km)
                then = ms[(i + 1)...].first { !$0.isStart }
                let T: [Double] = (speed ?? 0) > 70 ? [1.5, 0.4, 0.08] : [0.8, 0.2, 0.04]
                var pick = -1
                for k in 0..<T.count where nextDist <= T[k] { pick = k }
                if pick >= 0 && !fired.contains("\(i):\(pick)") {
                    for k in 0...pick { fired.insert("\(i):\(k)") }
                    let now = pick == T.count - 1
                    let isFinal = m.isArrival && i == ms.count - 1
                    if !(isFinal && now) {
                        say.append(now ? "Jetzt \(m.voice)" : "In \(Self.words(nextDist)) \(m.voice)")
                    }
                }
            }
        }
        let s = NavSnapshot(pos: p, km: km, remKm: remKm, remSec: remSec, distToRouteM: n.distM, offRoute: off,
                            arrived: arrived, next: next, nextDistKm: nextDist, then: then, speedKmh: speed, heading: heading)
        return (s, say)
    }

    static func words(_ km: Double) -> String {
        let m = km * 1000
        if m >= 1400 {
            let v = (km * 2).rounded() / 2
            let t = v == v.rounded() ? String(Int(v)) : String(format: "%.1f", v).replacingOccurrences(of: ".", with: ",")
            return "\(t) Kilometern"
        }
        if m >= 900 { return "einem Kilometer" }
        return "\(Int(max(50, (m / 50).rounded() * 50))) Metern"
    }
}
