import MapKit
import Observation

/// Adresssuche über Apple Maps (MKLocalSearchCompleter): schnell, deutsche Adressen, kein API-Schlüssel.
@Observable
final class SearchModel: NSObject, MKLocalSearchCompleterDelegate {
    var query = "" { didSet { completer.queryFragment = query } }
    var results: [MKLocalSearchCompletion] = []
    @ObservationIgnored private let completer = MKLocalSearchCompleter()

    override init() {
        super.init()
        completer.delegate = self
        completer.resultTypes = [.address, .pointOfInterest]
    }

    func bias(to c: Coord?) {
        guard let c else { return }
        completer.region = MKCoordinateRegion(center: c.cl, latitudinalMeters: 300_000, longitudinalMeters: 300_000)
    }

    func completerDidUpdateResults(_ c: MKLocalSearchCompleter) { results = c.results }
    func completer(_ c: MKLocalSearchCompleter, didFailWithError error: Error) { results = [] }

    func resolve(_ c: MKLocalSearchCompletion) async throws -> Stop {
        let r = try await MKLocalSearch(request: MKLocalSearch.Request(completion: c)).start()
        guard let item = r.mapItems.first else { throw AppError("Ort nicht gefunden.") }
        return Stop(name: c.title, coord: Coord(item.placemark.coordinate))
    }
}
