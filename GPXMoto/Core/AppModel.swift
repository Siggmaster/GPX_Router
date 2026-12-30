import SwiftUI
import MapKit
import Observation
import UIKit

@MainActor
@Observable
final class AppModel {
    // Planung
    var stops: [Stop] = [] { didSet { save() } }
    var useLocationAsStart = true { didSet { save() } }
    var options = RouteOptions() { didSet { save() } }
    var route: PlannedRoute?
    var routeTitle = ""
    var busy = false
    var message: String?
    var pickMode = false

    // Oberfläche
    var showPlanner = true
    var detent: PresentationDetent = .medium
    var camera: MapCameraPosition = .userLocation(fallback: .automatic)

    // Navigation
    var navActive = false
    var simulating = false
    var nav: NavSnapshot?
    var rerouting = false
    var follow = true
    var voiceOn = true { didSet { voice.enabled = voiceOn; UserDefaults.standard.set(voiceOn, forKey: "voiceOn") } }
    var simFactor = 4.0
    var plannedDeparture: Date?
    /// Adresse des Web-Planers (Cloudflare-Projekt „GPX Navigator V70/V71“), in den Einstellungen änderbar.
    var webPlannerAddress = UserDefaults.standard.string(forKey: "webURL") ?? "https://gpxnav2.990ktm.workers.dev/" {
        didSet { UserDefaults.standard.set(webPlannerAddress, forKey: "webURL") }
    }
    var webPlannerURL: URL? { URL(string: webPlannerAddress) }

    @ObservationIgnored let location = LocationService()
    @ObservationIgnored let voice = VoiceService()
    @ObservationIgnored private var engine: NavigationEngine?
    @ObservationIgnored private var simTask: Task<Void, Never>?
    @ObservationIgnored private var lastReroute = Date.distantPast

    init() {
        load()
        location.onUpdate = { [weak self] loc in
            MainActor.assumeIsolated { self?.handle(loc) }
        }
        location.requestPermission()
    }

    var here: Coord? { location.last.map { Coord($0.coordinate) } }

    // MARK: Planung

    func addStop(_ s: Stop) {
        stops.append(s)
        route = nil
    }

    func removeStops(at o: IndexSet) { stops.remove(atOffsets: o); route = nil }
    func moveStops(from s: IndexSet, to d: Int) { stops.move(fromOffsets: s, toOffset: d); route = nil }

    func clearAll() {
        stops = []
        route = nil
        routeTitle = ""
        message = nil
    }

    func calculate() {
        var pts: [Coord] = []
        if useLocationAsStart {
            guard let h = here else { message = "Kein GPS-Standort. Ortung erlauben oder „Start = mein Standort“ ausschalten."; return }
            pts.append(h)
        }
        pts += stops.map(\.coord)
        guard pts.count >= 2 else { message = useLocationAsStart ? "Bitte ein Ziel hinzufügen." : "Bitte Start und Ziel hinzufügen."; return }
        busy = true
        message = nil
        let opts = options
        Task {
            do {
                let r = try await ValhallaClient.route(pts, options: opts)
                route = r
                routeTitle = stops.last?.name ?? "Route"
                fitRoute()
            } catch { message = error.localizedDescription }
            busy = false
        }
    }

    func importGPX(_ url: URL) {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let track: GPXTrack
        do { track = try GPX.parse(try Data(contentsOf: url), fallbackName: url.deletingPathExtension().lastPathComponent) }
        catch { message = error.localizedDescription; return }
        if navActive { stopNavigation() }
        busy = true
        message = "GPX wird an Straßen angepasst …"
        routeTitle = track.name
        if let p = track.plan {
            if let c = p.curve { options.profile = c }
            options.avoidHighways = p.avoidHighways
            options.avoidTolls = p.avoidTolls
            options.avoidFerries = p.avoidFerries
            plannedDeparture = p.departure
        }
        // Zielpunkte aus dem Web-Planer übernehmen (für „Direkt zum Ziel“); der erste Punkt ist der Start.
        let rs = track.routePoints
        let startIsFirst = rs.count >= 2 && track.points.first.map { Geo.dist($0, rs[0].coord) < 0.3 } == true
        if !rs.isEmpty { stops = startIsFirst ? Array(rs.dropFirst()) : rs; useLocationAsStart = true }
        let opts = options
        Task {
            do {
                route = try await ValhallaClient.trace(track.points, options: opts, name: track.name)
                message = nil
            } catch {
                route = PlannedRoute(points: track.points, maneuvers: [], seconds: track.km / 60 * 3600, source: .gpx(track.name))
                message = "Keine Abbiegehinweise (\(error.localizedDescription)). Die Navigation führt trotzdem entlang des Tracks."
            }
            busy = false
            detent = .medium
            fitRoute()
        }
    }

    func exportURL() -> URL? {
        guard let r = route else { return nil }
        return GPX.exportFile(r, name: routeTitle.isEmpty ? "Route" : routeTitle)
    }

    func fitRoute() {
        guard let r = route, r.points.count > 1 else { return }
        let c = r.points.map(\.cl)
        let rect = MKPolyline(coordinates: c, count: c.count).boundingMapRect
        withAnimation { camera = .rect(rect.insetBy(dx: -rect.width * 0.15 - 500, dy: -rect.height * 0.45 - 500)) }
    }

    func centerOnMe() {
        withAnimation { camera = .userLocation(fallback: .automatic) }
    }

    // MARK: Navigation

    func startNavigation(simulate: Bool) {
        guard let r = route else { return }
        engine = NavigationEngine(route: r)
        nav = nil
        simulating = simulate
        follow = true
        navActive = true
        showPlanner = false
        UIApplication.shared.isIdleTimerDisabled = true
        voice.speak(simulate ? "Simulation gestartet" : "Navigation gestartet")
        if simulate { startSim() } else {
            location.startNavigation()
            if let l = location.last { process(l) }
        }
    }

    func stopNavigation() {
        simTask?.cancel()
        simTask = nil
        location.stopNavigation()
        engine = nil
        nav = nil
        navActive = false
        simulating = false
        rerouting = false
        UIApplication.shared.isIdleTimerDisabled = false
        showPlanner = true
        detent = .medium
        fitRoute()
    }

    func overview() { follow = false; fitRoute() }
    func recenter() { follow = true; if let n = nav { moveCamera(n) } }

    private func handle(_ loc: CLLocation) {
        if navActive && !simulating { process(loc) }
    }

    private func process(_ loc: CLLocation) {
        guard let engine else { return }
        let (s, say) = engine.update(loc)
        nav = s
        for t in say { voice.speak(t) }
        if follow { moveCamera(s) }
        if s.offRoute && !s.arrived && !rerouting && Date().timeIntervalSince(lastReroute) > 12 { reroute(from: s.pos) }
    }

    private func moveCamera(_ s: NavSnapshot) {
        let v = s.speedKmh ?? 0
        let d: Double = v < 50 ? 550 : (v < 90 ? 900 : 1500)
        withAnimation(.linear(duration: 0.9)) {
            camera = .camera(MapCamera(centerCoordinate: s.pos.cl, distance: d, heading: s.heading ?? 0, pitch: 55))
        }
    }

    /// Neuberechnung zurück auf die geplante Strecke (ca. 1 km voraus), danach bleibt die Strecke unverändert.
    /// Wie V70 „🎯 Direkt zum Ziel“: neue Route vom Standort zum letzten Ziel, geplante Strecke wird verworfen.
    func rerouteDirectToGoal() {
        guard navActive, let p = nav?.pos ?? here else { return }
        guard let goal = stops.last?.coord ?? route?.points.last else { return }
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
            } catch {
                message = "Neuberechnung fehlgeschlagen: \(error.localizedDescription)"
            }
        }
    }

    private func startSim() {
        simTask = Task { [weak self] in
            var km = 0.0
            while !Task.isCancelled {
                guard let self, let r = self.route else { return }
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

    // MARK: Speicher (nur aktuelle Planung, keine Tourenverwaltung)

    private struct Saved: Codable { var stops: [Stop]; var useLocationAsStart: Bool; var options: RouteOptions }

    private func save() {
        let s = Saved(stops: stops, useLocationAsStart: useLocationAsStart, options: options)
        if let d = try? JSONEncoder().encode(s) { UserDefaults.standard.set(d, forKey: "plan") }
    }

    private func load() {
        if UserDefaults.standard.object(forKey: "voiceOn") != nil { voiceOn = UserDefaults.standard.bool(forKey: "voiceOn") }
        guard let d = UserDefaults.standard.data(forKey: "plan"), let s = try? JSONDecoder().decode(Saved.self, from: d) else { return }
        stops = s.stops
        useLocationAsStart = s.useLocationAsStart
        options = s.options
    }
}
