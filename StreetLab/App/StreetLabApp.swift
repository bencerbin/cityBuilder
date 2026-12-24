import SwiftUI

@main
struct StreetLabApp: App {
    @State private var immersionStyle: ImmersionStyle = .mixed
    @Environment(\.scenePhase) private var phase
    @StateObject private var project: ProjectSession
    private var sceneStore: SceneStore { project.scene }
    private var placementStore: PlacementStore { project.placement }
    private var presentationStore: SitePresentationStore { project.presentation }
    private let importedAssetStore: ImportedAssetStore

    init() {
        let sceneStore = SceneStore()
        let importedAssetStore = ImportedAssetStore()
        _project = StateObject(wrappedValue: ProjectSession(scene: sceneStore,
            placement: PlacementStore(sceneStore: sceneStore, assetStore: importedAssetStore),
            presentation: SitePresentationStore()))
        self.importedAssetStore = importedAssetStore
    }

    var body: some Scene {
        WindowGroup {
            ContentView(project: project)
                .environmentObject(placementStore)
        }

        .onChange(of: phase) { _, phase in
            if phase != .active { Task { await project.flush() } }
        }

        WindowGroup("Asset Catalogue", id: "AssetCatalog") {
            AssetCatalogView().disabled(project.switching)
                .environmentObject(placementStore)
        }

        Window("Street Tools", id: "StreetTools") {
            SpatialToolbarView(sceneStore: sceneStore).disabled(project.switching)
        }
        .windowStyle(.plain)
        .windowResizability(.contentSize)

        WindowGroup("Site Plan", id: "SitePlan") {
            SitePlanView(sceneStore: sceneStore).id(project.generation)
                .environmentObject(presentationStore)
                .disabled(project.switching)
        }
        .windowStyle(.plain)
        .windowResizability(.contentSize)

        ImmersiveSpace(id: "StreetLabSpace") {
            StreetImmersiveView(
                sceneStore: sceneStore,
                assetStore: importedAssetStore
            ).id(project.generation)
                .environmentObject(placementStore)
                .environmentObject(presentationStore)
                .disabled(project.switching)
        }
        .immersionStyle(selection: $immersionStyle, in: .mixed)
    }
}
