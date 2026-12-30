import SwiftUI

@main
struct GripNaviApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(model)
                .onOpenURL { url in model.importGPX(url) }
        }
    }
}
