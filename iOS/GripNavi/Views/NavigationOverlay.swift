import SwiftUI

struct NavigationOverlay: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 10) {
            ManeuverCard()
            if model.nav?.offRoute == true || model.rerouting {
                // Wie V70: automatisch „Zur geplanten Route“, alternativ „Direkt zum Ziel“.
                HStack(spacing: 10) {
                    Label(model.rerouting ? "Neue Route …" : "Zur geplanten Route", systemImage: "arrow.triangle.branch")
                        .font(.subheadline.weight(.semibold))
                    Button("🎯 Direkt zum Ziel") { model.rerouteDirectToGoal() }
                        .buttonStyle(.glass)
                        .disabled(model.rerouting)
                }
                .padding(.leading, 16).padding(.trailing, 6).padding(.vertical, 6)
                .glassEffect(.regular.tint(.orange.opacity(0.5)), in: Capsule())
            }
            if let d = model.navDetour {
                // Regen-USP: Umfahrung wird angeboten, nie automatisch übernommen.
                VStack(alignment: .leading, spacing: 8) {
                    Label("Regen voraus – Umfahrung Richtung \(d.direction)", systemImage: "cloud.rain.fill").font(.headline)
                    Text("\(d.extraMin >= 0 ? "+" : "")\(Int(d.extraMin.rounded())) min · nass nur ca. \(Fmt.km(d.wetKm)) statt \(Fmt.km(d.baseWetKm))").font(.subheadline)
                    HStack {
                        Button("Umfahren") { model.acceptNavDetour() }.buttonStyle(.glassProminent).tint(.green)
                        Button("Nein, weiter") { model.declineNavDetour() }.buttonStyle(.glass)
                    }
                    .controlSize(.large)
                }
                .padding(16).frame(maxWidth: .infinity, alignment: .leading)
                .glassEffect(.regular.tint(.blue.opacity(0.35)), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            } else if let t = model.navRainText {
                Text(t).font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .glassEffect(.regular.tint(.blue.opacity(0.3)), in: Capsule())
            }
            if model.simulating {
                Text("Simulation · \(Int(model.simFactor))×").font(.caption.weight(.semibold))
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .glassEffect(.regular, in: Capsule())
            }
            Spacer()
            HStack {
                Spacer()
                GlassEffectContainer(spacing: 10) {
                    VStack(spacing: 10) {
                        GlassIcon(symbol: model.voiceOn ? "speaker.wave.2.fill" : "speaker.slash.fill", label: "Sprache") { model.voiceOn.toggle() }
                        GlassIcon(symbol: "map", label: "Übersicht") { model.overview() }
                        if !model.follow {
                            GlassIcon(symbol: "location.north.line.fill", label: "Zentrieren", tint: .blue) { model.recenter() }
                        }
                    }
                }
            }
            BottomBar()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .environment(\.colorScheme, model.nightMode ? .dark : .light)
    }
}

private struct ManeuverCard: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let n = model.nav
        HStack(spacing: 14) {
            Image(systemName: n?.arrived == true ? "flag.checkered" : ManeuverIcon.symbol(n?.next?.type))
                .font(.system(size: 44, weight: .bold))
                .frame(width: 62)
            VStack(alignment: .leading, spacing: 2) {
                if n?.arrived == true {
                    Text("Ziel erreicht").font(.title2.bold())
                } else if let m = n?.next {
                    Text(Fmt.km(n?.nextDistKm ?? 0)).font(.largeTitle.bold()).monospacedDigit()
                    Text(m.text).font(.headline).lineLimit(2)
                } else {
                    Text(n == nil ? "GPS wird gesucht …" : "Strecke folgen").font(.title3.bold())
                }
            }
            Spacer(minLength: 0)
            if let t = n?.then, !(n?.arrived ?? false) {
                VStack(spacing: 2) {
                    Text("Dann").font(.caption2).foregroundStyle(.secondary)
                    Image(systemName: ManeuverIcon.symbol(t.type)).font(.title3.bold())
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
    }
}

private struct BottomBar: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let n = model.nav
        HStack(spacing: 0) {
            metric(n.map { Fmt.km($0.remKm) } ?? "–", "Rest")
            metric(n.map { Date().addingTimeInterval($0.remSec).formatted(date: .omitted, time: .shortened) } ?? "–", "Ankunft")
            metric(n?.speedKmh.map { "\(Int($0.rounded()))" } ?? "–", "km/h")
            metric(Fmt.km(model.tripKm), "gefahren")
            Button(role: .destructive) { model.stopNavigation() } label: {
                Image(systemName: "xmark").font(.title3.bold()).frame(width: 30, height: 30)
            }
            .buttonStyle(.glassProminent)
            .tint(.red)
            .accessibilityLabel("Navigation beenden")
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
    }

    private func metric(_ v: String, _ l: String) -> some View {
        VStack(spacing: 2) {
            Text(v).font(.title3.bold()).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
            Text(l).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}

/// Valhalla-Manövertypen → SF Symbols (Zuordnung wie arrowFor() im Web, dort in V65 korrigiert).
enum ManeuverIcon {
    static func symbol(_ type: Int?) -> String {
        switch type ?? 8 {
        case 4, 5, 6: return "flag.checkered"
        case 9, 2, 18, 20, 23, 37: return "arrow.up.right"
        case 10, 11: return "arrow.turn.up.right"
        case 16, 3, 19, 21, 24, 38: return "arrow.up.left"
        case 15, 14: return "arrow.turn.up.left"
        case 12, 13: return "arrow.uturn.down"
        case 26, 27: return "arrow.counterclockwise"
        case 28, 29: return "ferry"
        default: return "arrow.up"
        }
    }
}
