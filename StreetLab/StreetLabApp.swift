import SwiftUI

@main
struct StreetLabApp: App {
    @State private var immersionStyle: ImmersionStyle = .mixed
    @StateObject private var sceneStore: SceneStore
    @StateObject private var placementStore: PlacementStore
    private let importedAssetStore: ImportedAssetStore

    init() {
        let sceneStore = SceneStore()
        let importedAssetStore = ImportedAssetStore()
        _sceneStore = StateObject(wrappedValue: sceneStore)
        _placementStore = StateObject(
            wrappedValue: PlacementStore(
                sceneStore: sceneStore,
                assetStore: importedAssetStore
            )
        )
        self.importedAssetStore = importedAssetStore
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

        Window("Street Tools", id: "StreetTools") {
            SpatialToolbarView(sceneStore: sceneStore)
        }
        .windowStyle(.plain)
        .windowResizability(.contentSize)

        WindowGroup("Site Plan", id: "SitePlan") {
            SitePlanView(sceneStore: sceneStore)
        }
        .windowStyle(.plain)
        .windowResizability(.contentSize)

        ImmersiveSpace(id: "StreetLabSpace") {
            StreetImmersiveView(
                sceneStore: sceneStore,
                assetStore: importedAssetStore
            )
                .environmentObject(placementStore)
        }
        .immersionStyle(selection: $immersionStyle, in: .mixed)
    }
}
