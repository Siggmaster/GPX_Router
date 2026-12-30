import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var pickFolder = false
    @State private var cacheMB = CachedTileOverlay.cacheSizeMB()

    var body: some View {
        @Bindable var model = model
        List {
            Section {
                Picker("Kartenbasis", selection: $model.baseMap) { ForEach(BaseMap.allCases) { Text($0.title).tag($0) } }
                Picker("Darstellung", selection: $model.nightSetting) { ForEach(NightSetting.allCases) { Text($0.rawValue).tag($0) } }
                Toggle("Meilen statt Kilometer", isOn: $model.miles)
            } header: { Text("Karte") } footer: { Text("Apple Maps oder OpenStreetMap-basierte Kacheln (Esri-Straßenkarte, OpenTopoMap). Geladene Kacheln werden zwischengespeichert.") }

            Section {
                Button { model.downloadOffline() } label: { Label("Karten entlang der aktuellen Route laden", systemImage: "arrow.down.circle") }
                    .disabled(model.route == nil)
                if let p = model.offlineProgress { Text(p).font(.caption) }
                LabeledContent("Cache", value: String(format: "%.0f MB", cacheMB))
                Button("Cache löschen", role: .destructive) { CachedTileOverlay.clearCache(); cacheMB = 0 }
            } header: { Text("Offline-Karten") } footer: { Text("Zoomstufen 9–14 entlang der Route, max. 4.000 Kacheln. Gilt für die OSM-Kartenbasen; Apple Maps verwaltet den eigenen Cache.") }

            Section {
                Toggle("Regen während der Fahrt prüfen", isOn: $model.rainCheckWhileDriving)
            } header: { Text("Regen") } footer: { Text("Alle 10 Minuten. Bei Regen voraus wird eine Umfahrung angeboten – sie wird nie ohne Rückfrage übernommen.") }

            Section {
                Toggle("Sprachansagen", isOn: $model.voiceOn)
                LabeledContent("Stimme", value: model.voice.voiceDescription)
                Button("Stimme testen") { model.voice.speak("In 200 Metern biegen Sie rechts ab", interrupt: true) }
            } header: { Text("Sprache") } footer: {
                Text("Bessere Stimmen: Einstellungen → Bedienungshilfen → Gesprochene Inhalte → Stimmen → Deutsch → Premium/Erweitert laden.")
            }

            Section {
                Button { pickFolder = true } label: { Label("iCloud-Drive-Ordner wählen", systemImage: "icloud") }
                Button { model.sync() } label: { Label("Jetzt abgleichen", systemImage: "arrow.triangle.2.circlepath") }
                if let m = model.syncMessage { Text(m).font(.caption) }
            } header: { Text("iCloud-Abgleich") } footer: { Text("Tracks, Touren und Favoriten werden als Dateien im gewählten Ordner abgelegt – so auch für die Web-Version erreichbar.") }
            .fileImporter(isPresented: $pickFolder, allowedContentTypes: [.folder]) { r in
                if case .success(let u) = r { model.setSyncFolder(u) }
            }

            Section("Simulation") {
                Picker("Tempo", selection: $model.simFactor) { Text("1×").tag(1.0); Text("2×").tag(2.0); Text("4×").tag(4.0); Text("8×").tag(8.0) }
                    .pickerStyle(.segmented)
            }

            Section {
                TextField("https://…", text: $model.webPlannerAddress)
                    .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                if let u = model.webPlannerURL { Link(destination: u) { Label("Web-Planer öffnen", systemImage: "safari") } }
            } header: { Text("Web-Planer (Cloudflare)") }

            Section("Info") {
                LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "–")
                Text("Routing: Valhalla (OSM) · Wetter: Open-Meteo · Radar: RainViewer · Höhen: Valhalla").font(.footnote).foregroundStyle(.secondary)
            }
        }
        .scrollContentBackground(.hidden)
        .navigationTitle("Einstellungen")
        .navigationBarTitleDisplayMode(.inline)
    }
}
