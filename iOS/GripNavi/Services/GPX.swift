import Foundation

/// Zusatzdaten aus dem Web-Planer (GPX Navigator V71, Namensraum https://gpxmoto.app/gpx/1).
struct GPXPlan {
    var departure: Date?
    var curve: RouteProfile?
    var avoidHighways = false
    var avoidMain = false
    var avoidTolls = false
    var avoidFerries = false
}

struct GPXTrack {
    var name: String
    var points: [Coord]
    var routePoints: [Stop] = []
    var plan: GPXPlan?
    var km: Double { Geo.cumulative(points).last ?? 0 }
}

enum GPX {
    static func parse(_ data: Data, fallbackName: String) throws -> GPXTrack {
        let d = ParserDelegate()
        let p = XMLParser(data: data)
        p.delegate = d
        guard p.parse() else { throw AppError("GPX-Datei nicht lesbar.") }
        let pts = !d.trk.isEmpty ? d.trk : (!d.rte.isEmpty ? d.rte : d.wpt)
        guard pts.count >= 2 else { throw AppError("Die GPX-Datei enthält keinen Track und keine Route.") }
        let n = d.name.trimmingCharacters(in: .whitespacesAndNewlines)
        var t = GPXTrack(name: n.isEmpty ? fallbackName : n, points: pts)
        t.routePoints = d.rteStops
        if d.hasPlan {
            var p = GPXPlan()
            let iso = ISO8601DateFormatter(); iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            p.departure = iso.date(from: d.ext["departure"] ?? "") ?? ISO8601DateFormatter().date(from: d.ext["departure"] ?? "")
            p.avoidMain = d.ext["avoidmain"] == "1"
            p.curve = d.ext["curve"].flatMap(RouteProfile.init(rawValue:))
            p.avoidHighways = d.ext["avoidhighways"] == "1"
            p.avoidTolls = d.ext["avoidtolls"] == "1"
            p.avoidFerries = d.ext["avoidferries"] == "1"
            t.plan = p
        }
        return t
    }

    static func write(_ r: PlannedRoute, name: String) -> String { write(points: r.points, name: name) }

    static func write(points: [Coord], name: String) -> String {
        let esc = name.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
        let pts = points.map { "<trkpt lat=\"\($0.lat)\" lon=\"\($0.lon)\"/>" }.joined()
        return "<?xml version=\"1.0\" encoding=\"UTF-8\"?><gpx version=\"1.1\" creator=\"Grip-Navi\" xmlns=\"http://www.topografix.com/GPX/1/1\"><metadata><name>\(esc)</name></metadata><trk><name>\(esc)</name><type>motorcycle</type><trkseg>\(pts)</trkseg></trk></gpx>"
    }

    static func exportFile(_ r: PlannedRoute, name: String) -> URL? { exportFile(points: r.points, name: name) }

    /// Export mit Planungsdaten (Ziele als <rte>, Optionen im Namensraum https://gpxmoto.app/gpx/1 – kompatibel zur Web-App).
    static func writePlan(_ r: PlannedRoute, name: String, stops: [Stop], options o: RouteOptions, departure: Date?) -> String {
        func esc(_ x: String) -> String { x.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: "\"", with: "&quot;") }
        let iso = ISO8601DateFormatter(); iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var ext = "<gm:plan><gm:curve>\(o.profile.rawValue)</gm:curve><gm:avoidhighways>\(o.avoidHighways ? 1 : 0)</gm:avoidhighways><gm:avoidmain>\(o.avoidMain ? 1 : 0)</gm:avoidmain><gm:avoidtolls>\(o.avoidTolls ? 1 : 0)</gm:avoidtolls><gm:avoidferries>\(o.avoidFerries ? 1 : 0)</gm:avoidferries>"
        if let d = departure { ext += "<gm:departure>\(iso.string(from: d))</gm:departure>" }
        ext += "</gm:plan>"
        let rte = stops.filter { !$0.isGPX }.map { "<rtept lat=\"\($0.coord.lat)\" lon=\"\($0.coord.lon)\"><name>\(esc($0.name))</name>\($0.kind == .shaping ? "<type>shaping</type>" : "")</rtept>" }.joined()
        let pts = r.points.map { "<trkpt lat=\"\($0.lat)\" lon=\"\($0.lon)\"/>" }.joined()
        let n = esc(name)
        return "<?xml version=\"1.0\" encoding=\"UTF-8\"?><gpx version=\"1.1\" creator=\"Grip-Navi\" xmlns=\"http://www.topografix.com/GPX/1/1\" xmlns:gm=\"https://gpxmoto.app/gpx/1\"><metadata><name>\(n)</name><extensions>\(ext)</extensions></metadata>" + (rte.isEmpty ? "" : "<rte><name>\(n)</name>\(rte)</rte>") + "<trk><name>\(n)</name><type>motorcycle</type><trkseg>\(pts)</trkseg></trk></gpx>"
    }

    static func exportPlanFile(_ r: PlannedRoute, name: String, stops: [Stop], options: RouteOptions, departure: Date?) -> URL? {
        let safe = name.components(separatedBy: CharacterSet(charactersIn: "/\\:?*\"<>|")).joined(separator: "-")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent((safe.isEmpty ? "Route" : safe) + ".gpx")
        do { try writePlan(r, name: name, stops: stops, options: options, departure: departure).write(to: url, atomically: true, encoding: .utf8); return url } catch { return nil }
    }

    static func exportFile(points: [Coord], name: String) -> URL? {
        let safe = name.components(separatedBy: CharacterSet(charactersIn: "/\\:?*\"<>|")).joined(separator: "-")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent((safe.isEmpty ? "Route" : safe) + ".gpx")
        do { try write(points: points, name: name).write(to: url, atomically: true, encoding: .utf8); return url } catch { return nil }
    }

    private final class ParserDelegate: NSObject, XMLParserDelegate {
        var trk: [Coord] = [], rte: [Coord] = [], wpt: [Coord] = []
        var name = ""
        var rteStops: [Stop] = []
        var ext: [String: String] = [:]
        var hasPlan = false
        private var rtePending: Coord?
        private var path: [String] = []
        private var text = ""

        func parser(_ parser: XMLParser, didStartElement el: String, namespaceURI: String?, qualifiedName: String?, attributes a: [String: String] = [:]) {
            let e = el.lowercased()
            path.append(e)
            text = ""
            guard let la = a["lat"].flatMap(Double.init), let lo = a["lon"].flatMap(Double.init) else { return }
            switch e {
            case "trkpt": trk.append(Coord(la, lo))
            case "rtept": rte.append(Coord(la, lo)); rtePending = Coord(la, lo)
            case "wpt": wpt.append(Coord(la, lo))
            default: break
            }
        }
        func parser(_ parser: XMLParser, foundCharacters s: String) { text += s }
        func parser(_ parser: XMLParser, didEndElement el: String, namespaceURI: String?, qualifiedName: String?) {
            let e = el.lowercased()
            let local = e.split(separator: ":").last.map(String.init) ?? e
            if e.hasPrefix("gm:") || namespaceURI == "https://gpxmoto.app/gpx/1" {
                if local == "plan" { hasPlan = true } else { ext[local] = text.trimmingCharacters(in: .whitespacesAndNewlines) }
            }
            if e == "name", path.count >= 2, path[path.count - 2] == "rtept", let c = rtePending {
                rteStops.append(Stop(name: text.trimmingCharacters(in: .whitespacesAndNewlines), coord: c)); rtePending = nil
            }
            if e == "rtept", let c = rtePending { rteStops.append(Stop(name: "Punkt", coord: c)); rtePending = nil }
            if e == "name", name.isEmpty, path.count >= 2, ["metadata", "trk", "rte"].contains(path[path.count - 2]) { name = text }
            if !path.isEmpty { path.removeLast() }
        }
    }
}
