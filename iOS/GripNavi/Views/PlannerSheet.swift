import SwiftUI
import Charts
import UniformTypeIdentifiers

struct PlannerSheet: View {
    @Environment(AppModel.self) private var model
    @State private var importing = false

    static let gpxTypes: [UTType] = [UTType(filenameExtension: "gpx") ?? .xml, .xml]

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            List {
                Section { ActionRow() }.listRowBackground(Color.clear)
                Section {
                    Picker("Bereich", selection: $model.tab) { ForEach(PlannerTab.allCases) { Text($0.rawValue).tag($0) } }
                        .pickerStyle(.segmented)
                }.listRowBackground(Color.clear)
                if let m = model.message {
                    Section { Label(m, systemImage: "info.circle").font(.footnote) }
                }
                switch model.tab {
                case .route: RouteTab(importing: $importing)
                case .tracks: TracksTab(importing: $importing)
                case .tours: ToursTab()
                }
            }
            .scrollContentBackground(.hidden)
            .navigationTitle("Grip-Navi")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { NavigationLink { SettingsView() } label: { Image(systemName: "gearshape") } }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: Self.gpxTypes, allowsMultipleSelection: true) { result in
                if case .success(let urls) = result { model.importGPX(urls) }
            }
        }
    }
}

// MARK: - Kopfzeile

private struct ActionRow: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let r = model.route {
                HStack(alignment: .firstTextBaseline) {
                    Text(Fmt.km(r.km)).font(.title2.bold())
                    Text(Fmt.duration(r.seconds)).font(.title3).foregroundStyle(.secondary)
                    if !model.profile.isEmpty {
                        let a = model.ascent
                        Text("↑\(Int(a.up)) m ↓\(Int(a.down)) m").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if let e = model.rainEval { RainBadge(eval: e) }
                }
                Text(model.routeTitle).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            } else {
                Text(model.stops.isEmpty ? "Wohin geht's?" : "\(model.stops.count) Ziel\(model.stops.count == 1 ? "" : "e") · \(model.options.profile.title)").font(.headline)
            }
            GlassEffectContainer(spacing: 8) {
                HStack(spacing: 8) {
                    Button { model.calculate() } label: {
                        HStack { if model.busy { ProgressView() }; Text("Berechnen") }.frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glass).disabled(model.busy)
                    Button { model.startNavigation(simulate: false) } label: {
                        Label("Los", systemImage: "location.north.fill").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glassProminent).tint(.green)
                    .disabled(model.route == nil || model.busy)
                    Button { model.startNavigation(simulate: true) } label: { Image(systemName: "play.fill") }
                        .buttonStyle(.glass).disabled(model.route == nil || model.busy)
                        .accessibilityLabel("Simulation")
                }
                .controlSize(.large)
            }
        }
    }
}

private struct RainBadge: View {
    let eval: Weather.Eval
    var body: some View {
        if eval.first == nil {
            Label("trocken", systemImage: "sun.max.fill").font(.caption.weight(.semibold)).foregroundStyle(.green)
        } else {
            Label(Fmt.km(eval.wetKm) + " nass", systemImage: "cloud.rain.fill").font(.caption.weight(.semibold)).foregroundStyle(.orange)
        }
    }
}

// MARK: - Route

private struct RouteTab: View {
    @Environment(AppModel.self) private var model
    @Binding var importing: Bool
    @State private var query = ""
    @State private var results: [Stop] = []
    @State private var searching = false
    @State private var searchError: String?
    @State private var tourName = ""
    @State private var askName = false
    @FocusState private var focused: Bool

    var body: some View {
        @Bindable var model = model
        Section {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField(model.stops.isEmpty ? "Wohin? Adresse oder Ort" : "Weiteres Ziel hinzufügen", text: $query)
                    .focused($focused).textInputAutocapitalization(.words).autocorrectionDisabled()
                    .submitLabel(.search).onSubmit { runSearch() }
                if searching { ProgressView() }
                if !query.isEmpty { Button { query = ""; results = [] } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }.buttonStyle(.plain) }
            }
            if let e = searchError { Text(e).font(.footnote).foregroundStyle(.red) }
            ForEach(results) { r in resultRow(r) }
            if query.isEmpty && focused {
                ForEach(model.favorites) { f in resultRow(f, icon: "star.fill") }
                ForEach(model.recents.prefix(6)) { f in resultRow(f, icon: "clock") }
            }
        } footer: { Text("Tipp: Lange auf die Karte drücken setzt ein Ziel. Ziele auf der Karte lassen sich verschieben.") }
        .onChange(of: focused) { _, f in if f { model.detent = .large } }
        .task(id: query) {
            guard query.trimmingCharacters(in: .whitespaces).count >= 3 else { results = []; return }
            try? await Task.sleep(for: .milliseconds(500))
            if !Task.isCancelled { runSearch() }
        }

        Section("Routenreihenfolge") {
            Toggle(isOn: $model.useLocationAsStart) { Label("Start = mein Standort", systemImage: "location") }
            ForEach(Array(model.stops.enumerated()), id: \.element.id) { i, s in
                HStack {
                    Image(systemName: icon(s, i)).foregroundStyle(color(s, i)).frame(width: 24)
                    VStack(alignment: .leading) {
                        Text(s.name).lineLimit(1)
                        if s.isGPX { Text("GPX-Abschnitt").font(.caption2).foregroundStyle(.secondary) }
                        if s.kind == .shaping { Text("Shaping Point").font(.caption2).foregroundStyle(.secondary) }
                    }
                    Spacer()
                    if s.isGPX { Button { model.toggleStopDirection(s) } label: { Image(systemName: "arrow.left.arrow.right") }.buttonStyle(.borderless) }
                    if !s.isGPX { Button { model.toggleFavorite(s) } label: { Image(systemName: model.isFavorite(s) ? "star.fill" : "star") }.buttonStyle(.borderless).tint(.yellow) }
                }
            }
            .onDelete { model.removeStops(at: $0) }
            .onMove { model.moveStops(from: $0, to: $1) }
            HStack {
                Button { model.pickMode = .place; model.detent = .height(170) } label: { Label("Karte", systemImage: "hand.tap") }
                Spacer()
                Button { model.pickMode = .shaping; model.detent = .height(170) } label: { Label("Shaping", systemImage: "smallcircle.filled.circle") }
                Spacer()
                Button { model.swapStartGoal() } label: { Label("Tauschen", systemImage: "arrow.up.arrow.down") }
            }
            .buttonStyle(.borderless).font(.subheadline)
        }

        Section {
            Picker("Strecke", selection: $model.options.profile) { ForEach(RouteProfile.allCases) { Text($0.title).tag($0) } }
                .pickerStyle(.segmented)
            Toggle("Autobahnen meiden", isOn: $model.options.avoidHighways)
            Toggle("Hauptstraßen meiden", isOn: $model.options.avoidMain)
            Toggle("Maut meiden", isOn: $model.options.avoidTolls)
            Toggle("Fähren meiden", isOn: $model.options.avoidFerries)
        } header: { Text("Routenoptionen") }
        .onChange(of: model.options) { _, _ in if model.route != nil { model.calculate() } }

        if model.route != nil {
            RainPanel()
            if !model.profile.isEmpty { ElevationSection() }
        }

        Section("Tour") {
            if model.route != nil {
                Button { tourName = model.routeTitle; askName = true } label: { Label("Tour speichern", systemImage: "star") }
                if let url = model.exportURL() { ShareLink(item: url) { Label("Als GPX teilen", systemImage: "square.and.arrow.up") } }
                Button { model.downloadOffline() } label: { Label("Karten entlang der Route offline laden", systemImage: "arrow.down.circle") }
                if let p = model.offlineProgress { Text(p).font(.caption).foregroundStyle(.secondary) }
            }
            if model.previous != nil { Button { model.restorePrevious() } label: { Label("Vorherige Route", systemImage: "arrow.uturn.backward") } }
            Button { importing = true } label: { Label("GPX öffnen", systemImage: "square.and.arrow.down") }
            if !model.stops.isEmpty { Button("Planung leeren", role: .destructive) { model.clearAll() } }
        }
        .alert("Tour speichern", isPresented: $askName) {
            TextField("Name", text: $tourName)
            Button("Speichern") { model.saveTour(name: tourName) }
            Button("Abbrechen", role: .cancel) {}
        }
    }

    private func resultRow(_ r: Stop, icon: String = "mappin.circle") -> some View {
        Button {
            model.addStop(Stop(name: r.name, coord: r.coord))
            query = ""; results = []; focused = false
            model.detent = .medium
            model.calculate()
        } label: { Label(r.name, systemImage: icon).lineLimit(2) }
    }

    private func icon(_ s: Stop, _ i: Int) -> String {
        if s.isGPX { return "point.topleft.down.to.point.bottomright.curvepath" }
        if s.kind == .shaping { return "smallcircle.filled.circle" }
        if i == model.stops.count - 1 { return "flag.checkered" }
        if i == 0 && !model.useLocationAsStart { return "circle.fill" }
        return "\(min(i + 1, 50)).circle"
    }
    private func color(_ s: Stop, _ i: Int) -> Color {
        if s.isGPX { return .purple }
        if s.kind == .shaping { return .gray }
        return i == model.stops.count - 1 ? .red : .orange
    }

    private func runSearch() {
        let q = query
        searching = true; searchError = nil
        Task {
            do {
                let r = try await PlaceSearch.search(q, near: model.here)
                if q == query { results = r; searchError = r.isEmpty ? "Nichts gefunden." : nil }
            } catch { searchError = "Suche fehlgeschlagen: \(error.localizedDescription)" }
            searching = false
        }
    }
}

// MARK: - Regen-Check (Planung)

private struct RainPanel: View {
    @Environment(AppModel.self) private var model
    @State private var custom = Date().addingTimeInterval(3600)
    @State private var showCustom = false

    private static func tomorrow(_ h: Int) -> Date {
        let d = Calendar.current.date(byAdding: .day, value: 1, to: Date())!
        return Calendar.current.date(bySettingHour: h, minute: 0, second: 0, of: d)!
    }
    private var departTag: Int {
        guard let d = model.customDeparture else { return model.departureOffsetMin }
        if showCustom { return -1 }
        for h in [8, 9, 10] where d == Self.tomorrow(h) { return 1000 + h }
        return -1
    }
    private func setDepart(_ v: Int) {
        if v == -1 {
            showCustom = true
            var d = Date().addingTimeInterval(3600); d = Calendar.current.date(bySetting: .minute, value: 0, of: d) ?? d
            custom = model.customDeparture ?? d
            model.customDeparture = custom
        } else if v >= 1000 {
            showCustom = false; model.customDeparture = Self.tomorrow(v - 1000)
        } else {
            showCustom = false; model.customDeparture = nil; model.departureOffsetMin = v
        }
        model.runRainCheck()
    }

    var body: some View {
        Section {
            Picker("Abfahrt", selection: Binding(get: { departTag }, set: { setDepart($0) })) {
                Text("jetzt").tag(0); Text("in 30 min").tag(30); Text("in 1 h").tag(60); Text("in 1,5 h").tag(90)
                Text("in 2 h").tag(120); Text("in 3 h").tag(180)
                Text("morgen 8 Uhr").tag(1008); Text("morgen 9 Uhr").tag(1009); Text("morgen 10 Uhr").tag(1010)
                Text("Uhrzeit wählen …").tag(-1)
            }
            if showCustom {
                DatePicker("Uhrzeit", selection: $custom, in: Date()...Date().addingTimeInterval(15 * 86400))
                    .onChange(of: custom) { _, d in model.customDeparture = d; model.runRainCheck() }
            }
            if model.rainBusy { HStack { ProgressView(); Text("Wetter wird geladen …") } }
            if let e = model.rainEval {
                RainBar(eval: e).frame(height: 10)
                Text("Start \(Fmt.time(e.departure)) · Ankunft ca. \(Fmt.time(e.departure.addingTimeInterval(model.route?.seconds ?? 0)))").font(.caption).foregroundStyle(.secondary)
                if e.knownKm < (model.route?.km ?? 0) * 0.5 {
                    Text("⚠ Für diesen Zeitraum gibt es noch keine vollständige Vorhersage.").font(.footnote)
                } else if let f = e.first {
                    Text("🌧 Regen wahrscheinlich ab \(Fmt.km(f.km)) gegen \(Fmt.time(f.t)) (\(f.pct) %). Etwa \(Fmt.km(e.wetKm)) im Nassen.").font(.footnote)
                } else {
                    Text("☀ Voraussichtlich trocken." + (e.max.map { " Höchste Regenwahrscheinlichkeit \($0.pct) % bei \(Fmt.km($0.km)) gegen \(Fmt.time($0.t))." } ?? "")).font(.footnote)
                }
                if let s = model.rainShift {
                    HStack {
                        Text("⏱ Später losfahren (+\(s.min) min): nur ca. \(Fmt.km(s.eval.wetKm)) nass").font(.footnote)
                        Spacer()
                        Button("Übernehmen") { model.applyShift() }.buttonStyle(.glass)
                    }
                }
                if e.first != nil && e.wetKm >= 3 && model.detourOffer == nil {
                    Button { model.findDetour() } label: {
                        HStack { if model.detourBusy { ProgressView() }; Label("Umfahrung suchen", systemImage: "arrow.triangle.branch") }
                    }.disabled(model.detourBusy)
                }
                if let d = model.detourOffer {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("🔀 Umfahrung Richtung \(d.direction): \(d.extraMin >= 0 ? "+" : "")\(Int(d.extraMin.rounded())) min. Nass nur ca. \(Fmt.km(d.wetKm)) statt \(Fmt.km(d.baseWetKm)).").font(.footnote)
                        HStack {
                            Button("Übernehmen") { model.applyDetour() }.buttonStyle(.glassProminent).tint(.green)
                            Button("Verwerfen") { model.dropDetour() }.buttonStyle(.glass)
                        }
                    }
                }
            }
            if let m = model.rainMessage { Text(m).font(.footnote).foregroundStyle(.secondary) }
            Button { model.runRainCheck() } label: { Label("Prüfen", systemImage: "arrow.clockwise") }.disabled(model.rainBusy)
        } header: { Text("🌧 Regen-Check") } footer: { Text("Vorhersage: Open-Meteo · Positionen aus der geplanten Fahrzeit geschätzt (Logik wie V71)") }
    }
}

struct RainBar: View {
    let eval: Weather.Eval
    var body: some View {
        // V71 renderBar(): Breite ∝ Abschnittslänge, Farbe aus max(r) beider Stützstellen
        let rows = eval.rows
        GeometryReader { g in
            HStack(spacing: 0) {
                ForEach(rows.indices.dropFirst(), id: \.self) { k in
                    Rectangle().fill(color(Weather.segmentRisk(rows[k - 1], rows[k])))
                        .frame(width: g.size.width * CGFloat(max(0.0001, rows[k].km - rows[k - 1].km) / max(0.1, eval.total)))
                }
            }
        }
        .clipShape(Capsule())
    }
    func color(_ r: Double?) -> Color { guard let r else { return Color(red: 0.80, green: 0.84, blue: 0.88) }; return r >= 0.6 ? .red : (r >= 0.3 ? .orange : .green) }
}

private struct ElevationSection: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        Section("Höhenprofil") {
            Chart(model.profile) { p in
                AreaMark(x: .value("km", p.km), y: .value("m", p.ele)).foregroundStyle(.blue.opacity(0.25))
                LineMark(x: .value("km", p.km), y: .value("m", p.ele)).foregroundStyle(.blue)
            }
            .chartYScale(domain: .automatic(includesZero: false))
            .frame(height: 110)
        }
    }
}

// MARK: - Tracks

private struct TracksTab: View {
    @Environment(AppModel.self) private var model
    @Binding var importing: Bool
    @State private var onlyPinned = false

    var body: some View {
        Section {
            Button { importing = true } label: { Label("GPX importieren", systemImage: "square.and.arrow.down") }
            Toggle("Nur angepinnte", isOn: $onlyPinned)
        }
        Section("Bibliothek (\(model.tracks.count))") {
            if model.tracks.isEmpty { Text("Noch keine Tracks. GPX-Dateien importieren oder aus „Dateien“ mit Grip-Navi öffnen.").font(.footnote).foregroundStyle(.secondary) }
            ForEach(model.tracks.filter { !onlyPinned || $0.pinned }) { t in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        if t.pinned { Image(systemName: "pin.fill").foregroundStyle(.purple) }
                        Text(t.name).font(.headline).lineLimit(1)
                        Spacer()
                        Text(Fmt.km(t.km)).font(.caption).foregroundStyle(.secondary)
                    }
                    HStack(spacing: 14) {
                        Button { model.toggleVisible(t) } label: { Image(systemName: t.visible ? "eye" : "eye.slash") }
                        Button { model.togglePin(t) } label: { Image(systemName: t.pinned ? "pin.slash" : "pin") }
                        Button { model.showTrack(t) } label: { Image(systemName: "scope") }
                        Spacer()
                        Menu {
                            Button { model.driveTrack(t, reversed: false) } label: { Label("Fahren (mit Anfahrt)", systemImage: "location.north.fill") }
                            Button { model.driveTrack(t, reversed: true) } label: { Label("Rückwärts fahren", systemImage: "arrow.uturn.backward") }
                            Button { model.addTrackToRoute(t, reversed: false) } label: { Label("Zur Route hinzufügen", systemImage: "plus") }
                            Button { model.addTrackToRoute(t, reversed: true) } label: { Label("Rückwärts zur Route", systemImage: "plus.circle") }
                            if let u = GPX.exportFile(points: t.points, name: t.name) { ShareLink(item: u) { Label("Teilen", systemImage: "square.and.arrow.up") } }
                            Button(role: .destructive) { model.deleteTrack(t) } label: { Label("Löschen", systemImage: "trash") }
                        } label: { Label("Aktionen", systemImage: "ellipsis.circle") }
                    }
                    .buttonStyle(.borderless)
                }
            }
        }
    }
}

// MARK: - Touren

private struct ToursTab: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        Section("Meine Touren") {
            if model.tours.isEmpty { Text("Noch keine Touren. Route berechnen und unter „Tour“ speichern.").font(.footnote).foregroundStyle(.secondary) }
            ForEach(model.tours) { t in
                Button { model.loadTour(t) } label: {
                    VStack(alignment: .leading) {
                        Text(t.name).font(.headline)
                        Text("\(t.saved.formatted(date: .abbreviated, time: .omitted)) · \(Fmt.km(t.km)) · \(Fmt.duration(t.seconds))").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .onDelete { idx in idx.map { model.tours[$0] }.forEach(model.deleteTour) }
        }
        Section("Favoriten") {
            ForEach(model.favorites) { f in
                Button { model.addStop(Stop(name: f.name, coord: f.coord)); model.tab = .route; model.calculate() } label: { Label(f.name, systemImage: "star.fill") }
            }
            .onDelete { model.favorites.remove(atOffsets: $0) }
        }
    }
}
