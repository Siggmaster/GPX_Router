import SwiftUI
import MapKit

struct ContentView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        MapReader { proxy in
            Map(position: $model.camera) {
                if let r = model.route {
                    MapPolyline(coordinates: r.points.map(\.cl))
                        .stroke(.blue.opacity(0.9), style: StrokeStyle(lineWidth: 7, lineCap: .round, lineJoin: .round))
                }
                if !model.navActive {
                    ForEach(model.stops) { s in
                        Marker(s.name, systemImage: s.id == model.stops.last?.id ? "flag.checkered" : "mappin",
                               coordinate: s.coord.cl)
                            .tint(s.id == model.stops.last?.id ? .red : .orange)
                    }
                }
                if model.simulating, let p = model.nav?.pos {
                    Annotation("Position", coordinate: p.cl) { Puck() }
                } else {
                    UserAnnotation()
                }
            }
            .mapStyle(.standard(elevation: .realistic, pointsOfInterest: .excludingAll))
            .mapControls { MapCompass(); MapScaleView() }
            .onTapGesture(coordinateSpace: .local) { pt in
                guard model.pickMode, let c = proxy.convert(pt, from: .local) else { return }
                model.pickMode = false
                model.addStop(Stop(name: String(format: "Punkt %.4f, %.4f", c.latitude, c.longitude), coord: Coord(c)))
                model.detent = .medium
            }
        }
        .ignoresSafeArea()
        .overlay(alignment: .topTrailing) {
            if !model.navActive { MapButtons().padding(.trailing, 12).padding(.top, 8) }
        }
        .overlay(alignment: .top) {
            if model.pickMode { PickBanner().padding(.top, 8) }
        }
        .overlay {
            if model.navActive { NavigationOverlay() }
        }
        .sheet(isPresented: $model.showPlanner) {
            PlannerSheet()
                .presentationDetents([.height(150), .medium, .large], selection: $model.detent)
                .presentationBackgroundInteraction(.enabled(upThrough: .medium))
                .presentationDragIndicator(.visible)
                .interactiveDismissDisabled()
        }
    }
}

private struct Puck: View {
    var body: some View {
        Image(systemName: "location.north.fill")
            .font(.system(size: 22, weight: .bold))
            .foregroundStyle(.white)
            .padding(10)
            .background(Circle().fill(.blue))
            .overlay(Circle().stroke(.white, lineWidth: 3))
            .shadow(radius: 4)
    }
}

/// Runde Glas-Buttons rechts oben (Liquid Glass, iOS 26).
private struct MapButtons: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        GlassEffectContainer(spacing: 10) {
            VStack(spacing: 10) {
                GlassIcon(symbol: "location.fill", label: "Mein Standort") { model.centerOnMe() }
                if model.route != nil {
                    GlassIcon(symbol: "arrow.up.left.and.arrow.down.right", label: "Route einpassen") { model.fitRoute() }
                }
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
            Image(systemName: symbol)
                .font(.system(size: 19, weight: .semibold))
                .frame(width: 50, height: 50)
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
            Text("Ziel auf der Karte antippen").font(.subheadline.weight(.semibold))
            Button("Abbrechen") { model.pickMode = false; model.detent = .medium }
                .buttonStyle(.glass)
        }
        .padding(.leading, 16).padding(.trailing, 6).padding(.vertical, 6)
        .glassEffect(.regular, in: Capsule())
    }
}
