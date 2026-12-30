import SwiftUI

@main
struct GPXMotoApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(model)
                .onOpenURL { url in model.importGPX(url) }
        }
    }
}
