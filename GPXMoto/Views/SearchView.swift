import SwiftUI
import MapKit

struct SearchView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var search = SearchModel()
    @State private var error: String?
    @FocusState private var focused: Bool

    var body: some View {
        List {
            Section {
                TextField("Adresse oder Ort", text: $search.query)
                    .focused($focused)
                    .textInputAutocapitalization(.words)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
            }
            if let error { Section { Text(error).foregroundStyle(.red) } }
            Section {
                ForEach(Array(search.results.enumerated()), id: \.offset) { _, c in
                    Button {
                        Task {
                            do { model.addStop(try await search.resolve(c)); model.detent = .medium; dismiss() }
                            catch { self.error = error.localizedDescription }
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(c.title).foregroundStyle(.primary)
                            if !c.subtitle.isEmpty { Text(c.subtitle).font(.caption).foregroundStyle(.secondary) }
                        }
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .navigationTitle("Ziel suchen")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            search.bias(to: model.here)
            // Lehre aus Hypermiler: Bei offener Tastatur muss das Eingabefeld sichtbar bleiben → Sheet ganz öffnen.
            model.detent = .large
            focused = true
        }
    }
}
