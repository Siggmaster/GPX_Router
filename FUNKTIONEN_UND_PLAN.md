# Grip-Navi 0.5 – Funktionsstand (Regenlogik aus V71 portiert)

Status: **statisch geprüft, NICHT kompiliert, NICHT auf Gerät getestet** (keine Xcode-Umgebung verfügbar).

| Bereich | Funktion | Stand 0.4 |
|---|---|---|
| Ziel | Inline-Suche (Apple Maps → Nominatim), Favoriten, Verlauf | umgesetzt |
| Ziel | Langer Druck auf Karte setzt Ziel, Marker verschiebbar | umgesetzt |
| Route | Mehrere Ziele, Reihenfolge ziehen, löschen, Start/Ziel tauschen | umgesetzt |
| Route | Shaping Points (Durchfahrtspunkte ohne Halt) | umgesetzt |
| Route | GPX-Abschnitte in der Route (vorwärts/rückwärts), Map-Matching | umgesetzt |
| Route | Kurvigkeit 4 Stufen, Autobahn/Hauptstraßen/Maut/Fähren meiden | umgesetzt (`use_primary` ungeprüft) |
| Route | Höhenprofil, Auf-/Abstieg | umgesetzt |
| Route | Vorherige Route wiederherstellen | umgesetzt |
| **Regen** | Wetter je Abschnitt zur Durchfahrtszeit, Regenband | umgesetzt |
| **Regen** | Abfahrtszeit wählen, Vorschlag „später losfahren“ | umgesetzt |
| **Regen** | Umfahrung suchen, Vorschau auf Karte, übernehmen/verwerfen | umgesetzt |
| **Regen** | Während der Fahrt alle 10 min, Umfahrung **nur mit Nachfrage**, Ablehnen = 20 min Ruhe | umgesetzt |
| Radar | RainViewer-Overlay mit Zeitregler/Animation | umgesetzt |
| Karte | Apple Maps / Esri-Straßenkarte / OpenTopoMap umschaltbar | umgesetzt (Raster, kein MapLibre) |
| Karte | Offline-Kacheln entlang Route (Z9–14, max. 4.000) | umgesetzt, Nutzungsbedingungen prüfen |
| Karte | Nachtmodus auto/Tag/Nacht | umgesetzt |
| GPX | Mehrfachimport, Bibliothek, Pin, Ein-/Ausblenden, Löschen, Teilen | umgesetzt |
| GPX | Track fahren mit Anfahrt, rückwärts | umgesetzt |
| GPX | Export mit Planungsdaten (Namensraum `https://gpxmoto.app/gpx/1`) | umgesetzt |
| Touren | Speichern, laden, löschen | umgesetzt |
| Sync | iCloud-Drive-Ordner (Tracks/Touren/Favoriten als Dateien) | umgesetzt, kein CloudKit |
| Navigation | Abbiegehinweise, Sprache, Route verlassen → zurück/direkt zum Ziel | aus 0.3, erweitert |
| Navigation | Fahrtenrechner (gefahrene km, max. km/h), Simulation 1–8× | umgesetzt |
| Einstellungen | Karte, Einheiten km/mi, Offline, Regen, Stimme, Sync, Web-Planer | umgesetzt |

## Offene Punkte / Risiken
1. Erstes Kompilieren in Xcode: Tippfehler/Typfehler sind zu erwarten – Fehlerliste schicken, ich korrigiere.
2. Regenlogik ist aus V71 portiert (samplesFor, fetchWx, riskAt, evaluate, wetStretch, Abfahrtsverschiebung, findDetour, applyDetour, navRainCheck) – gleiche Formeln und Schwellen; nicht gegen echte Wetterdaten verglichen.
3. Umfahrung während der Navigation gibt es in V71 nicht (nur Warnung) – Grip-Navi-Erweiterung: Umweg nur um das Regengebiet, danach Rest der Route unverändert (Ziele/GPX-Abschnitte bleiben).
4. Esri-/OpenTopoMap-Kacheln: Lizenz-/Rate-Limits vor Verteilung prüfen.
5. Signing: In Xcode unter Signing & Capabilities das eigene Team wählen (Bundle-ID `at.schmidt.gripnavi.app2026`).
