import SwiftUI
import MapKit
import Observation
import UIKit

enum PickMode { case off, place, shaping }
enum PlannerTab: String, CaseIterable, Identifiable { case route = "Route", tracks = "Tracks", tours = "Touren"; var id: String { rawValue } }
enum NightSetting: String, CaseIterable, Identifiable { case auto = "Automatisch", day = "Immer Tag", night = "Immer Nacht"; var id: String { rawValue } }

struct WetSegment { var coords: [Coord]; var risk: Double }
struct DetourOffer {
    var route: PlannedRoute
    var via: Coord              // Kandidatenpunkt
    var insertAt: Int           // Position in `stops` (nur Planung)
    var extraMin: Double
    var wetKm: Double
    var baseWetKm: Double
    var direction: String
}

@MainActor
@Observable
final class AppModel {
    // MARK: Planung
    var stops: [Stop] = [] { didSet { savePlan() } }
    var useLocationAsStart = true { didSet { savePlan() } }
    var options = RouteOptions() { didSet { savePlan() } }
    var route: PlannedRoute? { didSet { routeVersion += 1; profile = []; wetSegments = []; wetVersion += 1; if !navActive { rainEval = nil; rainShift = nil; detourOffer = nil; preview = nil } } }
    var routeVersion = 0
    var profile: [ProfilePoint] = []
    var ascent: (up: Double, down: Double) { var r = PlannedRoute(points: [], maneuvers: [], seconds: 0, source: .planned); r.profile = profile; return r.ascent }
    var routeTitle = ""
    var busy = false
    var message: String?
    var pickMode: PickMode = .off
    var previous: (stops: [Stop], options: RouteOptions, useLoc: Bool)?

    // MARK: Bibliothek
    var tracks: [LibTrack] = Store.load("tracks.json", as: [LibTrack].self) ?? [] { didSet { Store.save(tracks, "tracks.json") } }
    var tours: [Tour] = Store.load("tours.json", as: [Tour].self) ?? [] { didSet { Store.save(tours, "tours.json") } }
    var favorites: [Stop] = Store.load("favorites.json", as: [Stop].self) ?? [] { didSet { Store.save(favorites, "favorites.json") } }
    var recents: [Stop] = Store.load("recents.json", as: [Stop].self) ?? [] { didSet { Store.save(recents, "recents.json") } }

    // MARK: Oberfläche und Karte
    var showPlanner = true
    var detent: PresentationDetent = .medium
    var tab: PlannerTab = .route
    var fitToken = 0
    var locateToken = 0
    var baseMap: BaseMap = BaseMap(rawValue: UserDefaults.standard.string(forKey: "baseMap") ?? "") ?? .apple { didSet { UserDefaults.standard.set(baseMap.rawValue, forKey: "baseMap") } }
    var nightSetting: NightSetting = NightSetting(rawValue: UserDefaults.standard.string(forKey: "night") ?? "") ?? .auto { didSet { UserDefaults.standard.set(nightSetting.rawValue, forKey: "night") } }
    var miles = UserDefaults.standard.bool(forKey: "miles") { didSet { UserDefaults.standard.set(miles, forKey: "miles"); Fmt.miles = miles } }
    var nightMode: Bool {
        switch nightSetting {
        case .day: return false
        case .night: return true
        case .auto: let h = Calendar.current.component(.hour, from: Date()); return h < 7 || h >= 18
        }
    }

    // MARK: Regen
    var departureOffsetMin = 0
    var customDeparture: Date?
    var departure: Date { customDeparture ?? Date().addingTimeInterval(Double(departureOffsetMin) * 60) }
    var rainEval: Weather.Eval?
    var rainShift: (min: Int, eval: Weather.Eval)?
    var rainBusy = false
    var rainMessage: String?
    var detourOffer: DetourOffer?
    var detourBusy = false
    var preview: PlannedRoute? { didSet { previewVersion += 1 } }
    var previewVersion = 0
    var wetSegments: [WetSegment] = []
    var wetVersion = 0
    var radarOn = false
    var radarFrames: [Radar.Frame] = []
    var radarHost = ""
    var radarIndex = 0
    var radarPlaying = false
    var radarTemplate: String? { radarFrames.indices.contains(radarIndex) ? Radar.template(host: radarHost, frame: radarFrames[radarIndex]) : nil }

    // MARK: Navigation
    var navActive = false
    var simulating = false
    var nav: NavSnapshot?
    var rerouting = false
    var follow = true
    var voiceOn = true { didSet { voice.enabled = voiceOn; UserDefaults.standard.set(voiceOn, forKey: "voiceOn") } }
    var simFactor = 4.0
    var navRainText: String?
    var navDetour: DetourOffer?
    var rainCheckWhileDriving = UserDefaults.standard.object(forKey: "rainDrive") as? Bool ?? true { didSet { UserDefaults.standard.set(rainCheckWhileDriving, forKey: "rainDrive") } }
    var tripKm = 0.0
    var tripStart = Date()
    var tripMaxKmh = 0.0
    var plannedDeparture: Date?

    // MARK: Sonstiges
    var offlineProgress: String?
    var syncMessage: String?
    var webPlannerAddress = UserDefaults.standard.string(forKey: "webURL") ?? "https://gpxnav2.990ktm.workers.dev/" { didSet { UserDefaults.standard.set(webPlannerAddress, forKey: "webURL") } }
    var webPlannerURL: URL? { URL(string: webPlannerAddress) }

    @ObservationIgnored let location = LocationService()
    @ObservationIgnored let voice = VoiceService()
    @ObservationIgnored private var engine: NavigationEngine?
    @ObservationIgnored private var simTask: Task<Void, Never>?
    @ObservationIgnored private var radarTask: Task<Void, Never>?
    @ObservationIgnored private var lastReroute = Date.distantPast
    @ObservationIgnored private var lastNavRain = Date.distantPast
    @ObservationIgnored private var detourSnoozeUntil = Date.distantPast
    @ObservationIgnored private var detourSnoozeWet = 0.0
    @ObservationIgnored private var rainSpoken: Int?
    @ObservationIgnored private var lastTripPos: CLLocation?
    @ObservationIgnored private var calcTask: Task<Void, Never>?

    init() {
        Fmt.miles = miles
        loadPlan()
        location.onUpdate = { [weak self] loc in MainActor.assumeIsolated { self?.handle(loc) } }
        location.requestPermission()
        if Store.syncFolder() != nil { sync() }
    }

    var here: Coord? { location.last.map { Coord($0.coordinate) } }

    // MARK: - Ziele

    func addStop(_ s: Stop) {
        stops.append(s)
        if !s.isGPX && s.kind == .place {
            recents.removeAll { Geo.dist($0.coord, s.coord) < 0.05 }
            recents.insert(s, at: 0)
            if recents.count > 12 { recents.removeLast(recents.count - 12) }
        }
    }

    func addMapPoint(_ c: Coord, shaping: Bool) {
        let s = Stop(name: shaping ? "Shaping Point" : "Kartenpunkt", coord: c, kind: shaping ? .shaping : .place)
        stops.append(s)
        detent = .medium
        Task {
            if let n = await Self.placeName(c), let i = stops.firstIndex(where: { $0.id == s.id }) { stops[i].name = shaping ? "Über \(n)" : n }
        }
        calculate()
    }

    static func placeName(_ c: Coord) async -> String? {
        // iOS 26: MKReverseGeocodingRequest statt CLGeocoder
        guard let req = MKReverseGeocodingRequest(location: CLLocation(latitude: c.lat, longitude: c.lon)),
              let item = try? await req.mapItems.first else { return nil }
        if let s = item.address?.shortAddress, !s.isEmpty { return s }
        return item.addressRepresentations?.cityWithContext ?? item.name
    }

    func moveStop(_ id: UUID, to c: Coord) {
        guard let i = stops.firstIndex(where: { $0.id == id }) else { return }
        stops[i].coord = c
        calculate()
    }

    func removeStops(at o: IndexSet) { stops.remove(atOffsets: o); if stops.isEmpty { route = nil } else { calculate() } }
    func moveStops(from s: IndexSet, to d: Int) { stops.move(fromOffsets: s, toOffset: d); calculate() }

    func swapStartGoal() {
        if useLocationAsStart, let h = here {
            stops = Array(stops.reversed()) + [Stop(name: "Mein Standort (vorher)", coord: h)]
            useLocationAsStart = false
        } else { stops.reverse() }
        stops = stops.map { s in var x = s; if case .gpx(let id, let rev) = s.kind { x.kind = .gpx(id, !rev) }; return x }
        calculate()
    }

    func isFavorite(_ s: Stop) -> Bool { favorites.contains { Geo.dist($0.coord, s.coord) < 0.05 } }
    func toggleFavorite(_ s: Stop) {
        if isFavorite(s) { favorites.removeAll { Geo.dist($0.coord, s.coord) < 0.05 } }
        else { var x = s; x.id = UUID(); x.kind = .place; favorites.append(x) }
    }

    func clearAll() { stops = []; route = nil; routeTitle = ""; message = nil }

    // MARK: - Berechnen

    func calculate() {
        var start: Coord?
        if useLocationAsStart {
            guard let h = here else {
                message = location.authorization == .denied || location.authorization == .restricted
                    ? "Ortung ist nicht erlaubt: Einstellungen → Grip-Navi → Standort. Oder „Start = mein Standort“ ausschalten."
                    : "Warte auf GPS-Standort … danach „Berechnen“."
                return
            }
            start = h
        }
        let items = stops
        guard (start == nil ? items.count >= 2 : items.count >= 1) || items.contains(where: \.isGPX) else {
            message = useLocationAsStart ? "Bitte ein Ziel suchen oder auf der Karte lange drücken." : "Bitte Start und Ziel hinzufügen."
            return
        }
        if route != nil { previous = (stops, options, useLocationAsStart) }
        busy = true
        message = nil
        let opts = options, lib = tracks
        calcTask?.cancel()
        calcTask = Task {
            defer { busy = false }
            do {
                let r = try await RouteBuilder.build(start: start, stops: items, tracks: lib, options: opts)
                guard !Task.isCancelled else { return }
                route = r
                routeTitle = items.last?.name ?? "Route"
                if !r.notes.isEmpty { message = r.notes.joined(separator: "\n") }
                fitToken += 1
                loadProfile()
                runRainCheck()
            } catch { if !Task.isCancelled { message = error.localizedDescription } }
        }
    }

    func restorePrevious() {
        guard let p = previous else { return }
        stops = p.stops; options = p.options; useLocationAsStart = p.useLoc
        previous = nil
        calculate()
    }

    private func loadProfile() {
        guard let r = route else { return }
        let v = routeVersion
        Task {
            if let p = try? await ValhallaClient.profile(for: r.points, cum: r.cum), v == routeVersion { profile = p }
        }
    }

    // MARK: - GPX

    func importGPX(_ url: URL) { importGPX([url]) }

    func importGPX(_ urls: [URL]) {
        var imported: [GPXTrack] = []
        var errors: [String] = []
        for url in urls {
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            do { imported.append(try GPX.parse(try Data(contentsOf: url), fallbackName: url.deletingPathExtension().lastPathComponent)) }
            catch { errors.append("\(url.lastPathComponent): \(error.localizedDescription)") }
        }
        for t in imported { tracks.insert(LibTrack(name: t.name, points: t.points), at: 0) }
        message = errors.isEmpty ? nil : "Nicht importiert: " + errors.joined(separator: "; ")
        if imported.count == 1, let t = imported.first, t.plan != nil || !t.routePoints.isEmpty {
            openPlannedGPX(t)       // Tour aus dem Web-Planer: direkt fahrbereit machen
        } else if !imported.isEmpty {
            tab = .tracks
            message = (message.map { $0 + "\n" } ?? "") + "\(imported.count) Track\(imported.count == 1 ? "" : "s") in der Bibliothek."
            fitToken += 1
        }
    }

    /// GPX aus GPX Navigator V71 (mit Zusatzdaten): Optionen übernehmen, Strecke exakt nachfahren.
    private func openPlannedGPX(_ t: GPXTrack) {
        if navActive { stopNavigation() }
        if let p = t.plan {
            if let c = p.curve { options.profile = c }
            options.avoidHighways = p.avoidHighways
            options.avoidMain = p.avoidMain
            options.avoidTolls = p.avoidTolls
            options.avoidFerries = p.avoidFerries
            plannedDeparture = p.departure
            if let d = p.departure, d > Date() { customDeparture = d }
        }
        guard let lib = tracks.first(where: { $0.name == t.name }) else { return }
        stops = [Stop(name: t.name, coord: t.points[0], kind: .gpx(lib.id, false))]
        useLocationAsStart = here != nil && Geo.dist(here!, t.points[0]) > 0.3
        tab = .route
        calculate()
    }

    func toggleVisible(_ t: LibTrack) { if let i = tracks.firstIndex(where: { $0.id == t.id }) { tracks[i].visible.toggle() } }
    func togglePin(_ t: LibTrack) { if let i = tracks.firstIndex(where: { $0.id == t.id }) { tracks[i].pinned.toggle(); tracks.sort { $0.pinned && !$1.pinned } } }
    func deleteTrack(_ t: LibTrack) { tracks.removeAll { $0.id == t.id }; stops.removeAll { if case .gpx(let id, _) = $0.kind { return id == t.id }; return false } }
    func showTrack(_ t: LibTrack) { if let i = tracks.firstIndex(where: { $0.id == t.id }) { tracks[i].visible = true }; preview = PlannedRoute(points: t.points, maneuvers: [], seconds: 0, source: .gpx(t.name)); fitToken += 1; detent = .height(170) }

    func addTrackToRoute(_ t: LibTrack, reversed: Bool) {
        let p = reversed ? t.points.last! : t.points[0]
        addStop(Stop(name: t.name + (reversed ? " (rückwärts)" : ""), coord: p, kind: .gpx(t.id, reversed)))
        tab = .route
        calculate()
    }

    /// V70 „GPX-Track fahren“: Anfahrt vom Standort, dann der Track.
    func driveTrack(_ t: LibTrack, reversed: Bool) {
        stops = []
        useLocationAsStart = true
        addTrackToRoute(t, reversed: reversed)
    }

    func toggleStopDirection(_ s: Stop) {
        guard let i = stops.firstIndex(where: { $0.id == s.id }), case .gpx(let id, let rev) = s.kind else { return }
        stops[i].kind = .gpx(id, !rev)
        calculate()
    }

    func exportURL() -> URL? {
        guard let r = route else { return nil }
        return GPX.exportPlanFile(r, name: routeTitle.isEmpty ? "Route" : routeTitle, stops: stops, options: options, departure: customDeparture)
    }

    // MARK: - Touren

    func saveTour(name: String) {
        let n = name.trimmingCharacters(in: .whitespaces)
        tours.insert(Tour(name: n.isEmpty ? (routeTitle.isEmpty ? "Tour" : routeTitle) : n, stops: stops, useLocationAsStart: useLocationAsStart,
                          options: options, km: route?.km ?? 0, seconds: route?.seconds ?? 0), at: 0)
        message = "Tour gespeichert."
    }

    func loadTour(_ t: Tour) {
        stops = t.stops; options = t.options; useLocationAsStart = t.useLocationAsStart
        routeTitle = t.name; tab = .route
        calculate()
    }

    func deleteTour(_ t: Tour) { tours.removeAll { $0.id == t.id } }

    // MARK: - Regen (Planung) – Logik aus V71 runCheck()

    func runRainCheck() {
        guard let r = route, r.seconds > 0, r.points.count >= 2 else { return }
        rainBusy = true; rainMessage = nil; detourOffer = nil; preview = nil
        let v = routeVersion, dep = departure, dur = r.seconds, total = r.km
        Task {
            defer { rainBusy = false }
            let s = Weather.samples(r)
            do {
                // V71: Vorhersage bis Ankunft + 4 h (für „später losfahren“)
                let wx = try await Weather.fetch(s, until: dep.addingTimeInterval(dur + 4 * 3600))
                guard v == routeVersion else { return }
                let e = Weather.evaluate(s, wx, departure: dep, duration: dur, total: total)
                rainEval = e
                rainShift = Weather.bestShift(s, wx, departure: dep, duration: dur, total: total, base: e)
                wetSegments = Self.segments(r, e); wetVersion += 1
            } catch { if v == routeVersion { rainMessage = "Regen-Check nicht möglich: \(error.localizedDescription)" } }
        }
    }

    /// V71 drawRain(): Abschnitt einfärben, wenn max(r) der beiden Stützstellen ≥ 0,3.
    static func segments(_ r: PlannedRoute, _ e: Weather.Eval) -> [WetSegment] {
        guard e.rows.count >= 2 else { return [] }
        var out: [WetSegment] = []
        for k in 1..<e.rows.count {
            let a = e.rows[k - 1], b = e.rows[k]
            guard let m = Weather.segmentRisk(a, b), m >= 0.3, b.idx > a.idx, b.idx < r.points.count else { continue }
            out.append(WetSegment(coords: Array(r.points[a.idx...b.idx]), risk: m))
        }
        return out
    }

    func applyShift() {
        guard let s = rainShift else { return }
        customDeparture = departure.addingTimeInterval(Double(s.min) * 60)
        runRainCheck()
    }

    /// V71 findDetour(): 4 Kandidaten, je neu geroutet und neu bewertet; Score = nasse km + 0,3 × Mehrminuten.
    func findDetour() {
        guard let r = route, let base = rainEval, let st = Weather.wetStretch(base.rows) else { return }
        detourBusy = true; detourOffer = nil; preview = nil; rainMessage = nil
        let (mid, cands) = Weather.detourCandidates(r.points, rows: base.rows, stretch: st)
        let start: Coord? = useLocationAsStart ? here : nil
        let items = stops, opts = options, lib = tracks, dep = base.departure
        let pos = Self.insertPosition(items, route: r, targetIdx: mid)
        let v = routeVersion
        Task {
            defer { detourBusy = false }
            var best: (offer: DetourOffer, score: Double)?
            for (n, c) in cands.enumerated() {
                rainMessage = "Prüfe Umfahrung \(n + 1)/\(cands.count) …"
                var s2 = items
                s2.insert(Stop(name: "Umfahrung (Regen)", coord: c.point, kind: .shaping), at: pos)
                guard let r2 = try? await RouteBuilder.build(start: start, stops: s2, tracks: lib, options: opts), r2.points.count >= 2, r2.seconds > 0 else { continue }
                let sm = Weather.samples(r2)
                guard let wx = try? await Weather.fetch(sm, until: dep.addingTimeInterval(r2.seconds + 4 * 3600)) else { continue }
                let e2 = Weather.evaluate(sm, wx, departure: dep, duration: r2.seconds, total: r2.km)
                let extra = (r2.seconds - r.seconds) / 60
                let score = e2.wetKm + max(0, extra) * 0.3
                if best == nil || score < best!.score {
                    best = (DetourOffer(route: r2, via: c.point, insertAt: pos, extraMin: extra, wetKm: e2.wetKm, baseWetKm: base.wetKm, direction: Geo.directionName(c.dir)), score)
                }
                try? await Task.sleep(for: .milliseconds(300))
            }
            guard v == routeVersion else { return }
            let baseMin = r.seconds / 60
            if let b = best, b.offer.wetKm < base.wetKm * 0.7, b.offer.extraMin <= max(25, baseMin * 0.35) {
                detourOffer = b.offer; preview = b.offer.route; rainMessage = nil; fitToken += 1
            } else {
                rainMessage = "Keine sinnvolle Umfahrung gefunden. Das Regengebiet ist zu groß oder die Umwege wären zu lang."
                    + (best.map { " Beste Variante: +\(Int($0.offer.extraMin.rounded())) min, ca. \(Fmt.km($0.offer.wetKm)) nass." } ?? "")
            }
        }
    }

    /// Einfügeposition: vor dem ersten Ziel, das auf der Route hinter `targetIdx` liegt (V71 posOf/findIndex).
    static func insertPosition(_ items: [Stop], route r: PlannedRoute, targetIdx: Int) -> Int {
        for (i, s) in items.enumerated() {
            let n = Geo.nearest(r.points, r.cum, s.coord, from: 0, to: r.points.count - 2)
            if n.index > targetIdx { return i }
        }
        return items.count
    }

    /// V71 applyDetour(): Shaping Point auf den Punkt der Umfahrungsroute setzen, der dem Kandidaten
    /// am nächsten liegt (liegt damit sicher auf einer Straße), dann normal neu berechnen.
    func applyDetour() {
        guard let d = detourOffer else { return }
        let n = Geo.nearest(d.route.points, d.route.cum, d.via, from: 0, to: d.route.points.count - 2)
        let sp = d.route.points[min(n.index, d.route.points.count - 1)]
        previous = (stops, options, useLocationAsStart)
        var s = stops
        s.insert(Stop(name: "Umfahrung (Regen)", coord: sp, kind: .shaping), at: min(d.insertAt, s.count))
        detourOffer = nil; preview = nil
        stops = s
        rainMessage = "Umfahrung als Shaping Point eingefügt, Route wird neu berechnet …"
        calculate()   // calculate() startet danach automatisch den Regen-Check
    }

    func dropDetour() { detourOffer = nil; preview = nil }

    // MARK: - Radar

    func toggleRadar() {
        radarOn.toggle()
        if radarOn {
            Task {
                if let f = try? await Radar.frames() {
                    radarHost = f.host; radarFrames = f.frames
                    radarIndex = max(0, f.frames.lastIndex { !$0.forecast } ?? f.frames.count - 1)
                } else { message = "Regenradar nicht erreichbar."; radarOn = false }
            }
        } else { radarPlaying = false; radarTask?.cancel() }
    }

    func toggleRadarPlay() {
        radarPlaying.toggle()
        radarTask?.cancel()
        guard radarPlaying else { return }
        radarTask = Task {
            while !Task.isCancelled && radarPlaying && !radarFrames.isEmpty {
                radarIndex = (radarIndex + 1) % radarFrames.count
                try? await Task.sleep(for: .milliseconds(700))
            }
        }
    }

    // MARK: - Navigation

    func startNavigation(simulate: Bool) {
        guard let r = route else { return }
        preview = nil; detourOffer = nil
        engine = NavigationEngine(route: r)
        nav = nil; navRainText = nil; navDetour = nil
        simulating = simulate
        follow = true
        navActive = true
        showPlanner = false
        tripKm = 0; tripMaxKmh = 0; tripStart = Date(); lastTripPos = nil
        lastNavRain = Date().addingTimeInterval(-596)   // V71: erste Regenprüfung nach ca. 4 s, dann alle 10 min
        rainSpoken = nil
        UIApplication.shared.isIdleTimerDisabled = true
        voice.speak(simulate ? "Simulation gestartet" : "Navigation gestartet. \(Fmt.km(r.km)) bis zum Ziel.")
        if simulate { startSim() } else {
            location.startNavigation()
            if let l = location.last { process(l) }
        }
    }

    func stopNavigation() {
        simTask?.cancel(); simTask = nil
        location.stopNavigation()
        engine = nil; nav = nil
        navActive = false; simulating = false; rerouting = false
        navDetour = nil; navRainText = nil
        UIApplication.shared.isIdleTimerDisabled = false
        showPlanner = true
        detent = .medium
        fitToken += 1
    }

    func overview() { follow = false; fitToken += 1 }
    func recenter() { follow = true }
    func locateMe() { locateToken += 1 }

    private func handle(_ loc: CLLocation) { if navActive && !simulating { process(loc) } }

    private func process(_ loc: CLLocation) {
        guard let engine else { return }
        let (s, say) = engine.update(loc)
        nav = s
        for t in say { voice.speak(t) }
        if let l = lastTripPos, loc.horizontalAccuracy < 40 {
            let d = loc.distance(from: l) / 1000
            if d < 2 { tripKm += d }
        }
        if loc.horizontalAccuracy < 40 { lastTripPos = loc }
        if let v = s.speedKmh, v < 300 { tripMaxKmh = max(tripMaxKmh, v) }
        if s.offRoute && !s.arrived && !rerouting && Date().timeIntervalSince(lastReroute) > 12 { reroute(from: s.pos) }
        if rainCheckWhileDriving && Date().timeIntervalSince(lastNavRain) > 600 { navRainCheck() }
    }

    /// Wie V70 „🎯 Direkt zum Ziel“.
    func rerouteDirectToGoal() {
        guard navActive, let p = nav?.pos ?? here else { return }
        guard let goal = stops.last(where: { $0.kind == .place })?.coord ?? route?.points.last else { return }
        rerouting = true
        lastReroute = Date()
        let opts = options
        Task {
            defer { rerouting = false }
            do {
                let r = try await ValhallaClient.route([p, goal], options: opts)
                guard navActive else { return }
                route = r
                engine = NavigationEngine(route: r)
                voice.speak("Route direkt zum Ziel")
            } catch { message = "Neuberechnung fehlgeschlagen: \(error.localizedDescription)" }
        }
    }

    /// Zurück auf die geplante Strecke ca. 1 km voraus; die Kurvenstrecke bleibt erhalten.
    private func reroute(from p: Coord) {
        guard let engine, let r = route else { return }
        rerouting = true
        lastReroute = Date()
        let j = r.cum.firstIndex { $0 >= engine.lastKm + 1.0 } ?? (r.points.count - 1)
        let opts = options
        Task {
            defer { rerouting = false }
            do {
                let d = try await ValhallaClient.route([p, r.points[j]], options: opts)
                guard navActive else { return }
                let s = PlannedRoute.splice(detour: d, into: r, at: j)
                route = s
                self.engine = NavigationEngine(route: s)
                voice.speak("Neue Route")
            } catch { message = "Neuberechnung fehlgeschlagen: \(error.localizedDescription)" }
        }
    }

    // MARK: - Regen unterwegs (USP) – Warnung aus V71 navRainCheck(), Umfahrungsangebot Grip-Navi

    private func navRainCheck() {
        guard let r = route, r.seconds > 0, let engine else { return }
        lastNavRain = Date()
        let idx = min(engine.lastIdx, r.points.count - 2)
        let total = r.km, remKm = total - r.cum[idx]
        guard remKm >= 2 else { navRainText = nil; return }
        let remDur = r.seconds * remKm / max(0.001, total)       // V71: Restfahrzeit anteilig
        let v = routeVersion, pos = nav?.pos ?? r.points[idx]
        Task {
            let s = Weather.samples(r, fromIdx: idx)
            guard s.count >= 2, let wx = try? await Weather.fetch(s, until: Date().addingTimeInterval(remDur + 3600)),
                  v == routeVersion, navActive else { return }
            let e = Weather.evaluate(s, wx, departure: Date(), duration: remDur, total: remKm)
            wetSegments = Self.segments(r, e); wetVersion += 1
            // V71: nur Regen in den nächsten 2 h melden; Ansage einmal, erneut wenn ≤ 10 min
            guard let f = e.rows.first(where: { ($0.r ?? 0) >= 0.5 && $0.t.timeIntervalSinceNow <= 7200 }) else {
                navRainText = nil; rainSpoken = nil; return
            }
            let mins = max(0, Int((f.t.timeIntervalSinceNow / 60).rounded()))
            navRainText = "🌧 " + (mins <= 5 ? "Regen voraus" : "Regen in ca. \(mins) min") + " · in \(Fmt.km(f.km)) · \(f.pct) %"
            if rainSpoken == nil || (mins <= 10 && (rainSpoken ?? 0) > 10) {
                rainSpoken = mins
                voice.speak(mins <= 5 ? "Achtung, Regen voraus" : "Achtung, Regen in etwa \(mins) Minuten")
            }
            // Grip-Navi-Erweiterung: Umfahrung anbieten (immer mit Nachfrage), V71-Schwellen
            guard e.wetKm >= 3, navDetour == nil, !rerouting,
                  Date() > detourSnoozeUntil || e.wetKm > detourSnoozeWet * 1.5,
                  let st = Weather.wetStretch(e.rows) else { return }
            await offerNavDetour(r, eval: e, stretch: st, from: pos, remDur: remDur)
        }
    }

    /// Umweg nur um das Regengebiet: Position → Kandidat → Wiedereinstieg hinter dem nassen Abschnitt,
    /// danach unveränderter Rest der geplanten Route (weitere Ziele und GPX-Abschnitte bleiben erhalten).
    private func offerNavDetour(_ r: PlannedRoute, eval e: Weather.Eval, stretch st: (a: Int, b: Int), from pos: Coord, remDur: Double) async {
        let (_, cands) = Weather.detourCandidates(r.points, rows: e.rows, stretch: st)
        let rejoin = min(r.points.count - 1, e.rows[st.b].idx)
        let v = routeVersion
        var best: (DetourOffer, Double)?
        for c in cands {
            guard navActive, v == routeVersion,
                  let d = try? await ValhallaClient.route([(pos, "break"), (c.point, "through"), (r.points[rejoin], "break")], options: options) else { continue }
            let full = PlannedRoute.splice(detour: d, into: r, at: rejoin)
            let sm = Weather.samples(full)
            guard let wx = try? await Weather.fetch(sm, until: Date().addingTimeInterval(full.seconds + 3600)) else { continue }
            let e2 = Weather.evaluate(sm, wx, departure: Date(), duration: full.seconds, total: full.km)
            let extra = (full.seconds - remDur) / 60
            let score = e2.wetKm + max(0, extra) * 0.3
            if best == nil || score < best!.1 {
                best = (DetourOffer(route: full, via: c.point, insertAt: 0, extraMin: extra, wetKm: e2.wetKm, baseWetKm: e.wetKm, direction: Geo.directionName(c.dir)), score)
            }
            try? await Task.sleep(for: .milliseconds(300))
        }
        guard navActive, v == routeVersion, let b = best?.0, b.wetKm < e.wetKm * 0.7, b.extraMin <= max(25, remDur / 60 * 0.35) else { return }
        navDetour = b
        preview = b.route
        voice.speak("Regenumfahrung möglich. \(Int(b.extraMin.rounded())) Minuten länger, \(Int((e.wetKm - b.wetKm).rounded())) Kilometer weniger im Regen.")
    }

    func acceptNavDetour() {
        guard let d = navDetour else { return }
        navDetour = nil; preview = nil
        route = d.route
        engine = NavigationEngine(route: d.route)
        rainSpoken = nil
        lastNavRain = Date().addingTimeInterval(-596)   // neue Route kurz danach erneut prüfen
        voice.speak("Umfahrung übernommen")
    }

    func declineNavDetour() {
        guard let d = navDetour else { return }
        detourSnoozeUntil = Date().addingTimeInterval(20 * 60)
        detourSnoozeWet = d.baseWetKm
        navDetour = nil; preview = nil
    }

    private func startSim() {
        simTask = Task { [weak self] in
            var km = 0.0
            var ver = self?.routeVersion ?? 0
            while !Task.isCancelled {
                guard let self, let r = self.route else { return }
                if self.routeVersion != ver { ver = self.routeVersion; km = 0 }   // neue Route beginnt an der aktuellen Position
                let (c, brg) = Geo.point(atKm: km, r.points, r.cum)
                let loc = CLLocation(coordinate: c.cl, altitude: 0, horizontalAccuracy: 5, verticalAccuracy: 5,
                                     course: brg, speed: 60 / 3.6, timestamp: Date())
                self.process(loc)
                if km >= r.km { break }
                km += 60 * self.simFactor / 3600
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    // MARK: - Offline und Abgleich

    func downloadOffline() {
        guard let r = route else { return }
        let base = baseMap == .apple ? BaseMap.esri : baseMap
        offlineProgress = "Starte …"
        Task {
            let n = await CachedTileOverlay.download(route: r.points, base: base) { d, t in
                Task { @MainActor in self.offlineProgress = "Karten \(d)/\(t)" }
            }
            offlineProgress = "\(n) Kacheln gespeichert (\(base.title)). Offline bitte diese Karte wählen."
        }
    }

    func setSyncFolder(_ url: URL) {
        do { try Store.setSyncFolder(url); sync() } catch { syncMessage = "Ordner nicht nutzbar: \(error.localizedDescription)" }
    }

    func sync() {
        let r = Store.sync(tracks: tracks, tours: tours, favorites: favorites)
        if r.tracks.count != tracks.count { tracks = r.tracks }
        tours = r.tours; favorites = r.favorites
        syncMessage = r.message
    }

    // MARK: - Speicher

    private struct Saved: Codable { var stops: [Stop]; var useLocationAsStart: Bool; var options: RouteOptions }
    private func savePlan() {
        if let d = try? JSONEncoder().encode(Saved(stops: stops, useLocationAsStart: useLocationAsStart, options: options)) { UserDefaults.standard.set(d, forKey: "plan2") }
    }
    private func loadPlan() {
        if UserDefaults.standard.object(forKey: "voiceOn") != nil { voiceOn = UserDefaults.standard.bool(forKey: "voiceOn") }
        guard let d = UserDefaults.standard.data(forKey: "plan2"), let s = try? JSONDecoder().decode(Saved.self, from: d) else { return }
        stops = s.stops; useLocationAsStart = s.useLocationAsStart; options = s.options
    }
}

extension String { var nilIfEmpty: String? { isEmpty ? nil : self } }
