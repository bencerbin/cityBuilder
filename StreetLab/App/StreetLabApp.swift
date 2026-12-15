import SwiftUI

@main
struct StreetLabApp: App {
    @State private var immersionStyle: ImmersionStyle = .mixed
    @StateObject private var sceneStore: SceneStore
    @StateObject private var placementStore: PlacementStore
    @StateObject private var presentationStore: SitePresentationStore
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
        _presentationStore = StateObject(
            wrappedValue: SitePresentationStore(
                state: SitePresentationState(
                    planViewport: SitePlanViewport(
                        bounds: SitePlanProjection.make(
                            from: sceneStore.proposedScene
                        ).bounds
                    )
                )
            )
        )
        self.importedAssetStore = importedAssetStore
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(placementStore)
                .environmentObject(presentationStore)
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
                .environmentObject(presentationStore)
        }
        .windowStyle(.plain)
        .windowResizability(.contentSize)

        ImmersiveSpace(id: "StreetLabSpace") {
            StreetImmersiveView(
                sceneStore: sceneStore,
                assetStore: importedAssetStore
            )
                .environmentObject(placementStore)
                .environmentObject(presentationStore)
        }
        .immersionStyle(selection: $immersionStyle, in: .mixed)
    }
}
