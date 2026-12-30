import Foundation

/// Zusatzdaten aus dem Web-Planer (GPX Navigator V71, Namensraum https://gpxmoto.app/gpx/1).
struct GPXPlan {
    var departure: Date?
    var curve: RouteProfile?
    var avoidHighways = false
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
            p.departure = ISO8601DateFormatter().date(from: d.ext["departure"] ?? "")
            p.curve = d.ext["curve"].flatMap(RouteProfile.init(rawValue:))
            p.avoidHighways = d.ext["avoidhighways"] == "1"
            p.avoidTolls = d.ext["avoidtolls"] == "1"
            p.avoidFerries = d.ext["avoidferries"] == "1"
            t.plan = p
        }
        return t
    }

    static func write(_ r: PlannedRoute, name: String) -> String {
        let esc = name.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
        let pts = r.points.map { "<trkpt lat=\"\($0.lat)\" lon=\"\($0.lon)\"/>" }.joined()
        return "<?xml version=\"1.0\" encoding=\"UTF-8\"?><gpx version=\"1.1\" creator=\"GPX Moto\" xmlns=\"http://www.topografix.com/GPX/1/1\"><metadata><name>\(esc)</name></metadata><trk><name>\(esc)</name><type>motorcycle</type><trkseg>\(pts)</trkseg></trk></gpx>"
    }

    static func exportFile(_ r: PlannedRoute, name: String) -> URL? {
        let safe = name.components(separatedBy: CharacterSet(charactersIn: "/\\:?*\"<>|")).joined(separator: "-")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent((safe.isEmpty ? "Route" : safe) + ".gpx")
        do { try write(r, name: name).write(to: url, atomically: true, encoding: .utf8); return url } catch { return nil }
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
