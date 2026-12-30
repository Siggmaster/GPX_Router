import Foundation

enum Geo {
    /// Entfernung in km (Haversine)
    static func dist(_ a: Coord, _ b: Coord) -> Double {
        let r = 6371.0, d2r = Double.pi / 180
        let dLat = (b.lat - a.lat) * d2r, dLon = (b.lon - a.lon) * d2r
        let h = sin(dLat / 2) * sin(dLat / 2) + cos(a.lat * d2r) * cos(b.lat * d2r) * sin(dLon / 2) * sin(dLon / 2)
        return 2 * r * asin(min(1, sqrt(h)))
    }

    static func cumulative(_ p: [Coord]) -> [Double] {
        var out = [Double](repeating: 0, count: p.count)
        if p.count > 1 { for i in 1..<p.count { out[i] = out[i - 1] + dist(p[i - 1], p[i]) } }
        return out
    }

    static func bearing(_ a: Coord, _ b: Coord) -> Double {
        let d2r = Double.pi / 180
        let y = sin((b.lon - a.lon) * d2r) * cos(b.lat * d2r)
        let x = cos(a.lat * d2r) * sin(b.lat * d2r) - sin(a.lat * d2r) * cos(b.lat * d2r) * cos((b.lon - a.lon) * d2r)
        return (atan2(y, x) / d2r + 360).truncatingRemainder(dividingBy: 360)
    }

    struct Hit { var index: Int; var distM: Double; var km: Double }

    /// Nächster Punkt auf der Linie zwischen Segment `from` und `to` (lokal eben gerechnet).
    static func nearest(_ pts: [Coord], _ cum: [Double], _ p: Coord, from: Int, to: Int) -> Hit {
        guard pts.count >= 2 else { return Hit(index: 0, distM: pts.first.map { dist($0, p) * 1000 } ?? .infinity, km: 0) }
        let lo = max(0, min(from, pts.count - 2)), hi = max(lo, min(to, pts.count - 2))
        let kx = 111.320 * cos(p.lat * .pi / 180), ky = 110.574
        var best = Hit(index: lo, distM: .infinity, km: cum[lo])
        for i in lo...hi {
            let a = pts[i], b = pts[i + 1]
            let ax = (a.lon - p.lon) * kx, ay = (a.lat - p.lat) * ky
            let bx = (b.lon - p.lon) * kx, by = (b.lat - p.lat) * ky
            let dx = bx - ax, dy = by - ay, len2 = dx * dx + dy * dy
            let t = len2 > 0 ? max(0, min(1, -(ax * dx + ay * dy) / len2)) : 0
            let x = ax + t * dx, y = ay + t * dy
            let d = sqrt(x * x + y * y) * 1000
            if d < best.distM { best = Hit(index: i, distM: d, km: cum[i] + t * (cum[i + 1] - cum[i])) }
        }
        return best
    }

    /// Punkt und Fahrtrichtung bei km auf der Linie.
    static func point(atKm km: Double, _ pts: [Coord], _ cum: [Double]) -> (Coord, Double) {
        guard pts.count >= 2 else { return (pts.first ?? Coord(0, 0), 0) }
        var i = 0
        while i < pts.count - 2 && cum[i + 1] < km { i += 1 }
        let seg = cum[i + 1] - cum[i]
        let t = seg > 0 ? max(0, min(1, (km - cum[i]) / seg)) : 0
        let a = pts[i], b = pts[i + 1]
        return (Coord(a.lat + (b.lat - a.lat) * t, a.lon + (b.lon - a.lon) * t), bearing(a, b))
    }

    /// Ausdünnen nach Abstand (für Map-Matching langer GPX-Tracks).
    static func thin(_ pts: [Coord], minKm: Double) -> [Coord] {
        guard var last = pts.first else { return [] }
        var out = [last]
        for p in pts.dropFirst() where dist(last, p) >= minKm { out.append(p); last = p }
        if let e = pts.last, out.last != e { out.append(e) }
        return out
    }

    /// Zielpunkt bei Entfernung (km) und Richtung (Grad).
    static func destination(_ a: Coord, bearing: Double, km: Double) -> Coord {
        let r = 6371.0, d2r = Double.pi / 180, d = km / r, b = bearing * d2r
        let la1 = a.lat * d2r, lo1 = a.lon * d2r
        let la2 = asin(sin(la1) * cos(d) + cos(la1) * sin(d) * cos(b))
        let lo2 = lo1 + atan2(sin(b) * sin(d) * cos(la1), cos(d) - sin(la1) * sin(la2))
        return Coord(la2 / d2r, lo2 / d2r)
    }

    static func directionName(_ b: Double) -> String {
        let n = ["Norden", "Nordosten", "Osten", "Südosten", "Süden", "Südwesten", "Westen", "Nordwesten"]
        return n[Int((((b.truncatingRemainder(dividingBy: 360)) + 360).truncatingRemainder(dividingBy: 360) / 45).rounded()) % 8]
    }

    /// Valhalla-Polyline mit 6 Nachkommastellen
    static func decodePolyline6(_ s: String) -> [Coord] {
        var out: [Coord] = []
        let bytes = Array(s.utf8)
        var idx = 0, lat = 0, lon = 0
        func next() -> Int? {
            var result = 0, shift = 0
            while idx < bytes.count {
                let b = Int(bytes[idx]) - 63
                idx += 1
                result |= (b & 0x1f) << shift
                shift += 5
                if b < 0x20 { return (result & 1) != 0 ? ~(result >> 1) : (result >> 1) }
            }
            return nil
        }
        while idx < bytes.count {
            guard let dLat = next(), let dLon = next() else { break }
            lat += dLat; lon += dLon
            out.append(Coord(Double(lat) / 1e6, Double(lon) / 1e6))
        }
        return out
    }
}
