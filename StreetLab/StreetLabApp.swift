import SwiftUI

@main
struct StreetLabApp: App {
    @State private var immersionStyle: ImmersionStyle = .mixed
    @StateObject private var sceneStore: SceneStore
    @StateObject private var placementStore: PlacementStore

    init() {
        let sceneStore = SceneStore()
        _sceneStore = StateObject(wrappedValue: sceneStore)
        _placementStore = StateObject(
            wrappedValue: PlacementStore(sceneStore: sceneStore)
        )
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(placementStore)
        }

        WindowGroup("Asset Catalogue", id: "AssetCatalog") {
            AssetCatalogView()
                .environmentObject(placementStore)
        }

        ImmersiveSpace(id: "StreetLabSpace") {
            StreetImmersiveView(sceneStore: sceneStore)
                .environmentObject(placementStore)
        }
        .immersionStyle(selection: $immersionStyle, in: .mixed)
    }
}
