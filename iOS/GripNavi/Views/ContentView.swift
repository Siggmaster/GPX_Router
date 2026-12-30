import SwiftUI

struct ContentView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        MapView()
            .ignoresSafeArea()
            .overlay(alignment: .topTrailing) {
                if !model.navActive { MapButtons().padding(.trailing, 12).padding(.top, 8) }
            }
            .overlay(alignment: .top) {
                VStack(spacing: 8) {
                    if model.pickMode != .off { PickBanner() }
                    if model.radarOn && !model.radarFrames.isEmpty && !model.navActive { RadarBar() }
                }
                .padding(.top, 8).padding(.horizontal, 70)
            }
            .overlay { if model.navActive { NavigationOverlay() } }
            .sheet(isPresented: $model.showPlanner) {
                PlannerSheet()
                    .presentationDetents([.height(170), .medium, .large], selection: $model.detent)
                    .presentationBackgroundInteraction(.enabled(upThrough: .medium))
                    .presentationDragIndicator(.visible)
                    .interactiveDismissDisabled()
            }
    }
}

/// Runde Glas-Buttons rechts oben (Liquid Glass, iOS 26).
private struct MapButtons: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        GlassEffectContainer(spacing: 10) {
            VStack(spacing: 10) {
                GlassIcon(symbol: "location.fill", label: "Mein Standort") { model.locateMe() }
                GlassIcon(symbol: "arrow.up.left.and.arrow.down.right", label: "Alles einpassen") { model.fitToken += 1 }
                GlassIcon(symbol: model.radarOn ? "cloud.rain.fill" : "cloud.rain", label: "Regenradar", tint: model.radarOn ? .blue : nil) { model.toggleRadar() }
                Menu {
                    Picker("Karte", selection: Binding(get: { model.baseMap }, set: { model.baseMap = $0 })) {
                        ForEach(BaseMap.allCases) { Text($0.title).tag($0) }
                    }
                } label: {
                    Image(systemName: "map").font(.system(size: 19, weight: .semibold)).frame(width: 50, height: 50)
                }
                .foregroundStyle(.primary)
                .glassEffect(.regular.interactive(), in: Circle())
            }
        }
    }
}

struct GlassIcon: View {
    let symbol: String
    let label: String
    var tint: Color? = nil
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 19, weight: .semibold)).frame(width: 50, height: 50)
        }
        .buttonStyle(.plain)
        .foregroundStyle(tint ?? .primary)
        .glassEffect(.regular.interactive(), in: Circle())
        .accessibilityLabel(label)
    }
}

private struct PickBanner: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "hand.tap")
            Text(model.pickMode == .shaping ? "Shaping Point antippen" : "Ziel auf der Karte antippen").font(.subheadline.weight(.semibold))
            Button("Abbrechen") { model.pickMode = .off; model.detent = .medium }.buttonStyle(.glass)
        }
        .padding(.leading, 16).padding(.trailing, 6).padding(.vertical, 6)
        .glassEffect(.regular, in: Capsule())
    }
}

/// Zeitregler für das Regenradar.
private struct RadarBar: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let f = model.radarFrames
        let i = min(model.radarIndex, max(0, f.count - 1))
        HStack(spacing: 10) {
            Button { model.toggleRadarPlay() } label: { Image(systemName: model.radarPlaying ? "pause.fill" : "play.fill") }
                .buttonStyle(.plain)
            Slider(value: Binding(get: { Double(i) }, set: { model.radarIndex = Int($0.rounded()) }), in: 0...Double(max(1, f.count - 1)), step: 1)
            if f.indices.contains(i) {
                Text(Fmt.time(Date(timeIntervalSince1970: f[i].time)) + (f[i].forecast ? " ▸" : ""))
                    .font(.caption.monospacedDigit())
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .glassEffect(.regular, in: Capsule())
    }
}
