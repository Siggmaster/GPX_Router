import Foundation

/// Regenlogik – 1:1-Portierung aus GPX Navigator V71 (index.html: samplesFor, fetchWx, riskAt,
/// evaluate, wetStretch, Abfahrtsverschiebung, findDetour, navRainCheck). Schwellen und Formeln
/// identisch, damit Web-Planer und iPhone dieselbe Route gleich bewerten.
enum Weather {
    struct Sample { var idx: Int; var km: Double; var coord: Coord }
    struct Series { var time: [Double]; var values: [Double?] }
    struct Point { var hourlyTime: [Double]; var prob: [Double?]; var precip: [Double?]; var m15Time: [Double]; var m15: [Double?] }
    struct Row: Identifiable {
        var id: Int; var idx: Int; var km: Double; var coord: Coord; var t: Date
        var r: Double?; var p: Double?; var rate: Double?
        /// V71 pct(): Wahrscheinlichkeit, sonst Risiko in %.
        var pct: Int { p.map { Int($0.rounded()) } ?? Int(((r ?? 0) * 100).rounded()) }
    }
    struct Eval {
        var rows: [Row]
        var wetKm: Double      // erwartete km im Nassen = Σ Abschnitt × mittleres Risiko
        var knownKm: Double
        var total: Double
        var first: Row?        // erste Stützstelle mit r ≥ 0,5
        var max: Row?
        var departure: Date
    }

    // MARK: samplesFor – alle ca. 8 km eine Stützstelle (2…40), auf echten Routenpunkten, ab Index `from`
    static func samples(_ pts: [Coord], cum: [Double], from: Int = 0) -> [Sample] {
        guard pts.count >= 2, cum.count == pts.count else { return [] }
        let f = Swift.min(Swift.max(0, from), cum.count - 1)
        let base = cum[f], total = cum[cum.count - 1] - base
        let n = Swift.max(2, Swift.min(40, Int((total / 8).rounded(.up)) + 1))
        let step = total / Double(n - 1)
        var out: [Sample] = []
        var j = f
        for k in 0..<n {
            let target = base + Double(k) * step
            while j < cum.count - 1 && cum[j] < target { j += 1 }
            if let l = out.last, l.idx == j { continue }
            out.append(Sample(idx: j, km: cum[j] - base, coord: pts[j]))
        }
        return out
    }
    static func samples(_ r: PlannedRoute, fromIdx: Int = 0) -> [Sample] { samples(r.points, cum: r.cum, from: fromIdx) }

    // MARK: fetchWx – Open-Meteo stündlich + 15-Minuten-Niederschlag, Cache 10 min
    private final class Cache: @unchecked Sendable {
        let lock = NSLock(); var map: [String: [Point]] = [:]; var order: [String] = []
        func get(_ k: String) -> [Point]? { lock.lock(); defer { lock.unlock() }; return map[k] }
        func put(_ k: String, _ v: [Point]) { lock.lock(); defer { lock.unlock() }; map[k] = v; order.append(k); if order.count > 30 { map[order.removeFirst()] = nil } }
    }
    private static let cache = Cache()

    static func fetch(_ s: [Sample], until end: Date) async throws -> [Point] {
        guard !s.isEmpty else { return [] }
        let days = Swift.max(1, Swift.min(16, Int((end.timeIntervalSinceNow / 86400).rounded(.up)) + 1))
        let key = s.map { String(format: "%.2f,%.2f", $0.coord.lat, $0.coord.lon) }.joined(separator: ";") + "|\(days)|\(Int(Date().timeIntervalSince1970 / 600))"
        if let c = cache.get(key) { return c }
        var c = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        c.queryItems = [
            .init(name: "latitude", value: s.map { String(format: "%.3f", $0.coord.lat) }.joined(separator: ",")),
            .init(name: "longitude", value: s.map { String(format: "%.3f", $0.coord.lon) }.joined(separator: ",")),
            .init(name: "hourly", value: "precipitation_probability,precipitation"),
            .init(name: "minutely_15", value: "precipitation"),
            .init(name: "timeformat", value: "unixtime"), .init(name: "timezone", value: "GMT"),
            .init(name: "forecast_days", value: String(days)),
        ]
        let data: Data, resp: URLResponse
        do { (data, resp) = try await URLSession.shared.data(from: c.url!) }
        catch { throw AppError("Wetterdienst nicht erreichbar.") }
        if let h = resp as? HTTPURLResponse, h.statusCode != 200 {
            let reason = (try? JSONDecoder().decode([String: String].self, from: data))?["reason"]
            throw AppError("Wetterdienst HTTP \(h.statusCode)" + (reason.map { " · " + $0 } ?? ""))
        }
        struct H: Decodable { let time: [Double]; let precipitation_probability: [Double?]?; let precipitation: [Double?]? }
        struct M: Decodable { let time: [Double]; let precipitation: [Double?]? }
        struct L: Decodable { let hourly: H?; let minutely_15: M? }
        let list: [L]
        if let a = try? JSONDecoder().decode([L].self, from: data) { list = a } else { list = [try JSONDecoder().decode(L.self, from: data)] }
        guard list.count == s.count else { throw AppError("Unvollständige Wetterdaten") }
        let out = list.map { Point(hourlyTime: $0.hourly?.time ?? [], prob: $0.hourly?.precipitation_probability ?? [], precip: $0.hourly?.precipitation ?? [],
                                   m15Time: $0.minutely_15?.time ?? [], m15: $0.minutely_15?.precipitation ?? []) }
        cache.put(key, out)
        return out
    }

    // MARK: riskAt
    static func idxCeil(_ a: [Double], _ t: Double) -> Int? {
        guard let last = a.last, t <= last else { return nil }
        var lo = 0, hi = a.count - 1
        while lo < hi { let m = (lo + hi) >> 1; if a[m] < t { lo = m + 1 } else { hi = m } }
        return lo
    }

    static func risk(_ w: Point?, at t: Double) -> (r: Double?, p: Double?, rate: Double?) {
        guard let w else { return (nil, nil, nil) }
        var p: Double?, rate: Double?
        if let h = idxCeil(w.hourlyTime, t), w.hourlyTime[h] - t <= 3600 {
            if h < w.prob.count, let pp = w.prob[h] { p = pp }
            if h < w.precip.count, let rr = w.precip[h] { rate = rr }
        }
        if let q = idxCeil(w.m15Time, t), w.m15Time[q] - t <= 900, q < w.m15.count, let v = w.m15[q] { rate = v * 4 }
        if p == nil && rate == nil { return (nil, nil, nil) }
        var r = p.map { $0 / 100 } ?? ((rate ?? 0) >= 0.1 ? 0.7 : 0.05)
        if let rate { if rate >= 1 { r = Swift.max(r, 0.9) } else if rate >= 0.3 { r = Swift.max(r, 0.75) } }
        return (r, p, rate)
    }

    // MARK: evaluate – Zeitpunkt je Stützstelle linear aus Fahrzeit × km-Anteil (wie V71)
    static func evaluate(_ s: [Sample], _ wx: [Point], departure: Date, duration dur: Double, total: Double) -> Eval {
        let t0 = departure.timeIntervalSince1970
        let rows: [Row] = s.enumerated().map { k, smp in
            let t = t0 + dur * (total > 0 ? smp.km / total : 0)
            let rk = risk(k < wx.count ? wx[k] : nil, at: t)
            return Row(id: k, idx: smp.idx, km: smp.km, coord: smp.coord, t: Date(timeIntervalSince1970: t), r: rk.r, p: rk.p, rate: rk.rate)
        }
        var wet = 0.0, known = 0.0
        for k in rows.indices.dropFirst() {
            guard let a = rows[k - 1].r, let b = rows[k].r else { continue }
            let dk = rows[k].km - rows[k - 1].km
            known += dk; wet += dk * (a + b) / 2
        }
        var mx: Row?
        for x in rows { if let r = x.r, mx == nil || r > (mx!.r ?? 0) { mx = x } }
        let first = rows.first { ($0.r ?? 0) >= 0.5 }
        return Eval(rows: rows, wetKm: wet, knownKm: known, total: total, first: first, max: mx, departure: departure)
    }

    /// Später losfahren: +30/60/90/120/180 min, nur wenn ≥ 90 % bekannt; Vorschlag ab 40 % und ≥ 3 km weniger Nässe.
    static func bestShift(_ s: [Sample], _ wx: [Point], departure: Date, duration: Double, total: Double, base: Eval) -> (min: Int, eval: Eval)? {
        var best: (min: Int, eval: Eval)?
        for m in [30, 60, 90, 120, 180] {
            let e = evaluate(s, wx, departure: departure.addingTimeInterval(Double(m) * 60), duration: duration, total: total)
            guard e.knownKm >= total * 0.9 else { continue }
            if best == nil || e.wetKm < best!.eval.wetKm - 0.5 { best = (m, e) }
        }
        if let b = best, base.first != nil, b.eval.wetKm < base.wetKm * 0.6, base.wetKm - b.eval.wetKm >= 3 { return b }
        return nil
    }

    /// Längster zusammenhängender Abschnitt mit r ≥ 0,5 (Zeilenindizes, um je 1 erweitert).
    static func wetStretch(_ rows: [Row]) -> (a: Int, b: Int)? {
        var best: (a: Int, b: Int)?, cur: (a: Int, b: Int)?
        func len(_ s: (a: Int, b: Int)) -> Double { rows[s.b].km - rows[s.a].km }
        for (k, x) in rows.enumerated() {
            if let r = x.r, r >= 0.5 { if cur == nil { cur = (k, k) } else { cur!.b = k } }
            else if let c = cur { if best == nil || len(c) > len(best!) { best = c }; cur = nil }
        }
        if let c = cur, best == nil || len(c) > len(best!) { best = c }
        guard let b = best else { return nil }
        return (Swift.max(0, b.a - 1), Swift.min(rows.count - 1, b.b + 1))
    }

    struct Candidate { var point: Coord; var dir: Double; var km: Double }

    /// 4 Ausweichpunkte: rechtwinklig zur Richtung P[ia]→P[ib], ausgehend von P[mid].
    static func detourCandidates(_ pts: [Coord], rows: [Row], stretch: (a: Int, b: Int)) -> (mid: Int, cands: [Candidate]) {
        let ia = rows[stretch.a].idx, ib = rows[stretch.b].idx
        let mid = Int((Double(ia + ib) / 2).rounded())
        let span = Swift.max(5, rows[stretch.b].km - rows[stretch.a].km)
        let brg = Geo.bearing(pts[ia], pts[ib])
        var out: [Candidate] = []
        for dk in [Swift.min(45, Swift.max(12, span * 0.6)), Swift.min(90, Swift.max(25, span * 1.2))] {
            for sd in [-90.0, 90.0] {
                let d = brg + sd
                out.append(Candidate(point: Geo.destination(pts[mid], bearing: d, km: dk), dir: d, km: dk))
            }
        }
        return (mid, out)
    }

    /// Kartenfarbe/Band: Abschnitt = max(r) der beiden Stützstellen; erst ab 0,3 eingefärbt.
    static func segmentRisk(_ a: Row, _ b: Row) -> Double? { guard let x = a.r, let y = b.r else { return nil }; return Swift.max(x, y) }
}

/// Regenradar von RainViewer (vergangene Aufnahmen + Kurzfristprognose).
enum Radar {
    struct Frame: Identifiable, Hashable { var id: Double { time }; var time: Double; var path: String; var forecast: Bool }
    static func frames() async throws -> (host: String, frames: [Frame]) {
        struct F: Decodable { let time: Double; let path: String }
        struct R: Decodable { let past: [F]?; let nowcast: [F]? }
        struct M: Decodable { let host: String; let radar: R }
        let (d, _) = try await URLSession.shared.data(from: URL(string: "https://api.rainviewer.com/public/weather-maps.json")!)
        let m = try JSONDecoder().decode(M.self, from: d)
        let f = (m.radar.past ?? []).map { Frame(time: $0.time, path: $0.path, forecast: false) } + (m.radar.nowcast ?? []).map { Frame(time: $0.time, path: $0.path, forecast: true) }
        return (m.host, f)
    }
    static func template(host: String, frame: Frame) -> String { host + frame.path + "/256/{z}/{x}/{y}/2/1_1.png" }
}
