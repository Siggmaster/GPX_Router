# GPX Moto 0.2 – native iPhone-App (SwiftUI, Liquid Glass, iOS 26)

## Öffnen
1. ZIP entpacken, `GPXMoto.xcodeproj` in Xcode öffnen.
2. Target GPXMoto → Signing & Capabilities → Team wählen. Bundle-ID `de.schmidt.gpxmoto` bei Bedarf anpassen.
3. Background Modes (Location updates, Audio) stehen bereits in `Info.plist`.
4. iPhone wählen, ⌘B, dann ▶.

Falls Xcode das Projekt nicht öffnet (die Projektdatei ist von Hand geschrieben):
neues Projekt *iOS → App, SwiftUI, Swift, Storage None* namens `GPXMoto` anlegen, die generierte
`ContentView.swift` und `GPXMotoApp.swift` löschen, den Ordner `GPXMoto/` hineinziehen,
Minimum Deployment iOS 26.0, und die Schlüssel aus `Info.plist` übernehmen.

## Aufbau
- Core/ Modelle, Geometrie, NavigationEngine (Portierung von engine.js aus Web v1.6), AppModel
- Services/ Valhalla (gleiche Motorrad-Parameter wie im Web), GPX, Standort, Sprache, Adresssuche (Apple Maps)
- Views/ Karte, Planungs-Sheet, Suche, Navigation, Einstellungen

## Arbeitsteilung mit dem Web-Planer
Web: planen inkl. echter Kurvensuche → „An App senden“ → GPX → in GPX Moto öffnen.
App: fährt die GPX-Strecke per Valhalla-Map-Matching nach (Abbiegehinweise). Beim Verlassen
wird ca. 1 km voraus auf die geplante Strecke zurückgeführt, die Kurvenstrecke bleibt erhalten.

## Stand
Nicht kompiliert und nicht auf einem Gerät getestet (kein Xcode in der Erstellungsumgebung).

## 0.2 (Stufe 1, Basis V70)
- GPX aus GPX Navigator V71 mit Zusatzdaten: Ziele (rte), Kurvigkeit, Vermeiden-Optionen, Abfahrtszeit.
- Abweichung wie V70: automatisch zur geplanten Route, Knopf „🎯 Direkt zum Ziel“.
- Web-Planer-Adresse in den Einstellungen.
Nicht kompiliert, nicht auf dem Gerät getestet.
