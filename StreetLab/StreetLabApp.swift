import SwiftUI

@main
struct StreetLabApp: App {
    @State private var immersionStyle: ImmersionStyle = .mixed
    @StateObject private var sceneStore = SceneStore()

    var body: some Scene {
        WindowGroup {
            ContentView()
        }

        ImmersiveSpace(id: "StreetLabSpace") {
            StreetImmersiveView(sceneStore: sceneStore)
        }
        .immersionStyle(selection: $immersionStyle, in: .mixed)
    }
}
