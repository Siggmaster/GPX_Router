import SwiftUI
import MapKit

/// Karte auf Basis MKMapView: Grundkarte umschaltbar (Apple / Straßenkarte / Topo), Regenradar,
/// Route mit Regenabschnitten, verschiebbare Ziele, Bibliotheks-Tracks, Navigationskamera.
struct MapView: UIViewRepresentable {
    @Environment(AppModel.self) private var model

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    func makeUIView(context: Context) -> MKMapView {
        let m = MKMapView()
        m.delegate = context.coordinator
        m.showsUserLocation = true
        m.showsCompass = true
        m.pointOfInterestFilter = .excludingAll
        m.preferredConfiguration = MKStandardMapConfiguration(elevationStyle: .realistic)
        let lp = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.longPress(_:)))
        lp.minimumPressDuration = 0.5
        m.addGestureRecognizer(lp)
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tap(_:)))
        tap.cancelsTouchesInView = false
        m.addGestureRecognizer(tap)
        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.userPan(_:)))
        pan.delegate = context.coordinator
        m.addGestureRecognizer(pan)
        context.coordinator.map = m
        return m
    }

    func updateUIView(_ m: MKMapView, context: Context) {
        let c = context.coordinator
        c.model = model
        m.overrideUserInterfaceStyle = model.nightMode ? .dark : .unspecified
        c.syncBase(model.baseMap)
        c.syncRadar(model.radarOn ? model.radarTemplate : nil)
        c.syncRoute()
        c.syncTracks()
        c.syncStops()
        c.syncSim()
        if model.fitToken != c.fitToken { c.fitToken = model.fitToken; c.fit() }
        if model.navActive, model.follow, let n = model.nav, n.pos != c.lastCamPos {
            c.lastCamPos = n.pos
            let v = n.speedKmh ?? 0
            let d: Double = v < 50 ? 600 : (v < 90 ? 1000 : 1600)
            let cam = MKMapCamera(lookingAtCenter: n.pos.cl, fromDistance: d, pitch: 50, heading: n.heading ?? m.camera.heading)
            UIView.animate(withDuration: 0.9) { m.setCamera(cam, animated: false) }
        }
        if model.locateToken != c.locateToken {
            c.locateToken = model.locateToken
            if let l = m.userLocation.location { m.setRegion(MKCoordinateRegion(center: l.coordinate, latitudinalMeters: 8000, longitudinalMeters: 8000), animated: true) }
        }
    }

    final class StopAnnotation: MKPointAnnotation { var stopID = UUID(); var isLast = false; var kind: StopKind = .place }
    final class SimAnnotation: MKPointAnnotation {}

    @MainActor
    final class Coordinator: NSObject, MKMapViewDelegate, UIGestureRecognizerDelegate {
        var model: AppModel
        weak var map: MKMapView?
        var base: BaseMap?
        var baseOverlay: MKTileOverlay?
        var radarKey: String?
        var radarOverlay: MKTileOverlay?
        var routeKey = ""
        var routeOverlays: [MKOverlay] = []
        var trackKey = ""
        var trackOverlays: [MKOverlay] = []
        var stopKey = ""
        var fitToken = -1
        var locateToken = 0
        var lastCamPos: Coord?
        var sim: SimAnnotation?

        init(model: AppModel) { self.model = model }

        func syncBase(_ b: BaseMap) {
            guard b != base, let m = map else { return }
            base = b
            if let o = baseOverlay { m.removeOverlay(o); baseOverlay = nil }
            if let t = b.template {
                let o = CachedTileOverlay(template: t, key: b.rawValue, maxZoom: b.maxZoom)
                o.canReplaceMapContent = true
                m.addOverlay(o, level: .aboveRoads)
                baseOverlay = o
            }
        }

        func syncRadar(_ t: String?) {
            guard t != radarKey, let m = map else { return }
            radarKey = t
            if let o = radarOverlay { m.removeOverlay(o); radarOverlay = nil }
            if let t {
                let o = MKTileOverlay(urlTemplate: t)
                o.maximumZ = 12
                m.addOverlay(o, level: .aboveLabels)
                radarOverlay = o
            }
        }

        func syncRoute() {
            guard let m = map else { return }
            let key = "\(model.routeVersion)-\(model.wetVersion)-\(model.previewVersion)"
            guard key != routeKey else { return }
            routeKey = key
            m.removeOverlays(routeOverlays)
            routeOverlays = []
            if let r = model.route, r.points.count > 1 {
                let c = r.points.map(\.cl)
                let casing = MKPolyline(coordinates: c, count: c.count); casing.title = "casing"
                let line = MKPolyline(coordinates: c, count: c.count); line.title = "route"
                routeOverlays += [casing, line]
                for seg in model.wetSegments where seg.coords.count > 1 {
                    let w = MKPolyline(coordinates: seg.coords.map(\.cl), count: seg.coords.count)
                    w.title = "wet:\(seg.risk)"
                    routeOverlays.append(w)
                }
            }
            if let p = model.preview, p.points.count > 1 {
                let c = p.points.map(\.cl)
                let pl = MKPolyline(coordinates: c, count: c.count); pl.title = "preview"
                routeOverlays.append(pl)
            }
            for o in routeOverlays { m.addOverlay(o, level: .aboveLabels) }
        }

        func syncTracks() {
            guard let m = map else { return }
            let vis = model.navActive ? [] : model.tracks.filter(\.visible)
            let key = vis.map { $0.id.uuidString }.joined()
            guard key != trackKey else { return }
            trackKey = key
            m.removeOverlays(trackOverlays)
            trackOverlays = vis.map { t in
                let pl = MKPolyline(coordinates: t.points.map(\.cl), count: t.points.count)
                pl.title = t.pinned ? "trackPinned" : "track"
                pl.subtitle = t.name
                return pl
            }
            m.addOverlays(trackOverlays, level: .aboveRoads)
        }

        func syncStops() {
            guard let m = map else { return }
            let stops = model.navActive ? [] : model.stops
            let key = stops.map { "\($0.id)\($0.coord.lat)\($0.coord.lon)" }.joined()
            guard key != stopKey else { return }
            stopKey = key
            m.removeAnnotations(m.annotations.filter { $0 is StopAnnotation })
            for (i, s) in stops.enumerated() where !s.isGPX {
                let a = StopAnnotation()
                a.coordinate = s.coord.cl
                a.title = s.name
                a.stopID = s.id
                a.isLast = i == stops.count - 1
                a.kind = s.kind
                m.addAnnotation(a)
            }
        }

        func syncSim() {
            guard let m = map else { return }
            if model.simulating, let p = model.nav?.pos {
                if sim == nil { let a = SimAnnotation(); a.title = "Simulation"; m.addAnnotation(a); sim = a }
                sim?.coordinate = p.cl
            } else if let s = sim { m.removeAnnotation(s); sim = nil }
        }

        func fit() {
            guard let m = map else { return }
            var pts: [Coord] = model.preview?.points ?? model.route?.points ?? []
            if pts.count < 2 { pts = model.stops.map(\.coord) + model.tracks.filter(\.visible).flatMap { [$0.points.first, $0.points.last].compactMap { $0 } } }
            guard !pts.isEmpty else { return }
            let pl = MKPolyline(coordinates: pts.map(\.cl), count: pts.count)
            var r = pl.boundingMapRect
            if r.size.width < 2000 { r = r.insetBy(dx: -2000, dy: -2000) }
            m.setVisibleMapRect(r, edgePadding: UIEdgeInsets(top: 90, left: 40, bottom: model.navActive ? 200 : 380, right: 70), animated: true)
        }

        @objc func longPress(_ g: UILongPressGestureRecognizer) {
            guard g.state == .began, let m = map, !model.navActive else { return }
            let c = m.convert(g.location(in: m), toCoordinateFrom: m)
            Task { @MainActor in self.model.addMapPoint(Coord(c), shaping: false) }
        }

        @objc func tap(_ g: UITapGestureRecognizer) {
            guard let m = map, model.pickMode != .off else { return }
            let c = m.convert(g.location(in: m), toCoordinateFrom: m)
            let shaping = model.pickMode == .shaping
            Task { @MainActor in self.model.pickMode = .off; self.model.addMapPoint(Coord(c), shaping: shaping) }
        }

        @objc func userPan(_ g: UIPanGestureRecognizer) {
            if g.state == .began && model.navActive { Task { @MainActor in self.model.follow = false } }
        }

        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith o: UIGestureRecognizer) -> Bool { true }

        func mapView(_ m: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            if let t = overlay as? MKTileOverlay {
                let r = MKTileOverlayRenderer(tileOverlay: t)
                if t === radarOverlay { r.alpha = 0.6 }
                return r
            }
            guard let pl = overlay as? MKPolyline else { return MKOverlayRenderer(overlay: overlay) }
            let r = MKPolylineRenderer(polyline: pl)
            r.lineCap = .round; r.lineJoin = .round
            let t = pl.title ?? ""
            switch t {
            case "casing": r.strokeColor = .white; r.lineWidth = 10
            case "route": r.strokeColor = UIColor.systemBlue; r.lineWidth = 6
            case "preview": r.strokeColor = UIColor.systemGreen; r.lineWidth = 5; r.lineDashPattern = [8, 6]
            case "track": r.strokeColor = UIColor.systemOrange.withAlphaComponent(0.75); r.lineWidth = 3
            case "trackPinned": r.strokeColor = UIColor.systemPurple; r.lineWidth = 4
            default:
                if t.hasPrefix("wet:"), let v = Double(t.dropFirst(4)) {
                    r.strokeColor = v >= 0.6 ? UIColor.systemRed : (v >= 0.3 ? UIColor.systemOrange : UIColor.systemGreen)
                    r.lineWidth = 6
                } else { r.strokeColor = .systemBlue; r.lineWidth = 4 }
            }
            return r
        }

        func mapView(_ m: MKMapView, viewFor a: MKAnnotation) -> MKAnnotationView? {
            if a is MKUserLocation { return nil }
            if a is SimAnnotation {
                let v = MKMarkerAnnotationView(annotation: a, reuseIdentifier: "sim")
                v.markerTintColor = .systemBlue; v.glyphImage = UIImage(systemName: "location.north.fill")
                return v
            }
            guard let s = a as? StopAnnotation else { return nil }
            let v = m.dequeueReusableAnnotationView(withIdentifier: "stop") as? MKMarkerAnnotationView ?? MKMarkerAnnotationView(annotation: a, reuseIdentifier: "stop")
            v.annotation = a
            v.isDraggable = true
            v.canShowCallout = true
            if case .shaping = s.kind { v.markerTintColor = .systemGray; v.glyphImage = UIImage(systemName: "smallcircle.filled.circle") }
            else { v.markerTintColor = s.isLast ? .systemRed : .systemOrange; v.glyphImage = UIImage(systemName: s.isLast ? "flag.checkered" : "mappin") }
            return v
        }

        func mapView(_ m: MKMapView, annotationView v: MKAnnotationView, didChange new: MKAnnotationView.DragState, fromOldState old: MKAnnotationView.DragState) {
            guard new == .ending || new == .canceling, let s = v.annotation as? StopAnnotation else { return }
            v.dragState = .none
            if new == .ending { let c = Coord(s.coordinate); let id = s.stopID; Task { @MainActor in self.model.moveStop(id, to: c) } }
        }
    }
}
