import SwiftUI
import UniformTypeIdentifiers

struct PlannerSheet: View {
    @Environment(AppModel.self) private var model
    @State private var importing = false

    static let gpxTypes: [UTType] = [UTType(filenameExtension: "gpx") ?? .xml, .xml]

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            List {
                Section { ActionRow() }
                    .listRowBackground(Color.clear)

                if let m = model.message {
                    Section { Label(m, systemImage: "info.circle").font(.footnote) }
                }

                Section("Route") {
                    Toggle(isOn: $model.useLocationAsStart) { Label("Start = mein Standort", systemImage: "location") }
                    ForEach(Array(model.stops.enumerated()), id: \.element.id) { i, s in
                        Label {
                            Text(s.name).lineLimit(1)
                        } icon: {
                            Image(systemName: i == model.stops.count - 1 ? "flag.checkered" : (i == 0 && !model.useLocationAsStart ? "circle.fill" : "\(min(i + 1, 50)).circle"))
                                .foregroundStyle(i == model.stops.count - 1 ? .red : .orange)
                        }
                    }
                    .onDelete { model.removeStops(at: $0) }
                    .onMove { model.moveStops(from: $0, to: $1) }
                    NavigationLink { SearchView() } label: { Label("Ziel oder Zwischenziel suchen", systemImage: "magnifyingglass") }
                    Button { model.pickMode = true; model.detent = .height(150) } label: { Label("Auf der Karte wählen", systemImage: "hand.tap") }
                }

                Section {
                    Picker("Strecke", selection: $model.options.profile) {
                        ForEach(RouteProfile.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    Toggle("Autobahnen vermeiden", isOn: $model.options.avoidHighways)
                    Toggle("Maut vermeiden", isOn: $model.options.avoidTolls)
                    Toggle("Fähren vermeiden", isOn: $model.options.avoidFerries)
                } header: { Text("Strecke") } footer: {
                    Text("Kurvigkeit wie in V70 über die Valhalla-Gewichtung. Touren aus dem Web-Planer (V71: „📲 An App / GPX“) bringen Ziele, Kurvigkeit, Optionen und Abfahrtszeit mit.")
                }

                Section("GPX") {
                    Button { importing = true } label: { Label("GPX öffnen", systemImage: "square.and.arrow.down") }
                    if model.route != nil, let url = model.exportURL() {
                        ShareLink(item: url) { Label("Route als GPX teilen", systemImage: "square.and.arrow.up") }
                    }
                    if let u = model.webPlannerURL { Link(destination: u) { Label("Web-Planer öffnen", systemImage: "safari") } }
                }

                if !model.stops.isEmpty || model.route != nil {
                    Section { Button("Planung leeren", role: .destructive) { model.clearAll() } }
                }
            }
            .scrollContentBackground(.hidden)
            .navigationTitle("GPX Moto")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink { SettingsView() } label: { Image(systemName: "gearshape") }
                }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: Self.gpxTypes) { result in
                if case .success(let url) = result { model.importGPX(url) }
            }
        }
    }
}

/// Oberste Zeile: Zusammenfassung + Berechnen / Starten (sichtbar auch in der kleinen Stufe).
private struct ActionRow: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let r = model.route {
                HStack(alignment: .firstTextBaseline) {
                    Text(Fmt.km(r.km)).font(.title2.bold())
                    Text(Fmt.duration(r.seconds)).font(.title3).foregroundStyle(.secondary)
                    Spacer()
                    if case .gpx = r.source { Label("GPX", systemImage: "point.topleft.down.to.point.bottomright.curvepath").font(.caption).foregroundStyle(.secondary) }
                }
                Text(model.routeTitle).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                if let d = model.plannedDeparture, d > Date().addingTimeInterval(-3600) {
                    Label("Geplante Abfahrt \(d.formatted(date: .abbreviated, time: .shortened))", systemImage: "clock").font(.caption).foregroundStyle(.secondary)
                }
            } else {
                Text(model.stops.isEmpty ? "Wohin geht's?" : "\(model.stops.count) Ziel\(model.stops.count == 1 ? "" : "e") · \(model.options.profile.title)")
                    .font(.headline)
            }
            GlassEffectContainer(spacing: 8) {
                HStack(spacing: 8) {
                    Button { model.calculate() } label: {
                        HStack { if model.busy { ProgressView() }; Text("Berechnen") }.frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glass)
                    .disabled(model.busy)
                    Button { model.startNavigation(simulate: false) } label: {
                        Label("Los", systemImage: "location.north.fill").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glassProminent)
                    .tint(.green)
                    .disabled(model.route == nil || model.busy)
                    Button { model.startNavigation(simulate: true) } label: { Image(systemName: "play.fill") }
                        .buttonStyle(.glass)
                        .disabled(model.route == nil || model.busy)
                        .accessibilityLabel("Simulation")
                }
                .controlSize(.large)
            }
        }
    }
}
