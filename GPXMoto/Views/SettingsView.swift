import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        @Bindable var model = model
        List {
            Section {
                Toggle("Sprachansagen", isOn: $model.voiceOn)
                LabeledContent("Stimme", value: model.voice.voiceDescription)
                Button("Stimme testen") { model.voice.speak("In 200 Metern biegen Sie rechts ab", interrupt: true) }
            } header: { Text("Sprache") } footer: {
                Text("Bessere Stimmen laden: Einstellungen → Bedienungshilfen → Gesprochene Inhalte → Stimmen → Deutsch, eine Premium- oder Erweitert-Stimme laden. Die App nimmt automatisch die beste.")
            }
            Section("Simulation") {
                Picker("Tempo", selection: $model.simFactor) {
                    Text("1×").tag(1.0); Text("2×").tag(2.0); Text("4×").tag(4.0); Text("8×").tag(8.0)
                }
                .pickerStyle(.segmented)
            }
            Section {
                TextField("https://…", text: $model.webPlannerAddress)
                    .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
            } header: { Text("Web-Planer (Cloudflare)") } footer: { Text("Adresse von „GPX Navigator V70/V71“.") }
            Section {
                LabeledContent("Karte", value: "Apple Maps")
            } header: { Text("Karte") } footer: { Text("Umschaltung auf MapLibre (OpenStreetMap) folgt in Stufe 2.") }
            Section("Info") {
                LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "–")
                Text("Karte: Apple Maps · Routing: Valhalla (OpenStreetMap) · Suche: Apple Maps").font(.footnote).foregroundStyle(.secondary)
            }
        }
        .scrollContentBackground(.hidden)
        .navigationTitle("Einstellungen")
        .navigationBarTitleDisplayMode(.inline)
    }
}
