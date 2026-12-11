import Combine
import Foundation
import simd

/// Shared coordinator for catalogue-driven placement.
///
/// AssetCatalogStore owns browsing and filtering. PlacementStore owns the
/// cross-window workflow: which asset is active, whether placement mode is
/// running, and the transient preview session. SceneStore remains the only
/// object that mutates the canonical urban scene.
@MainActor
final class PlacementStore: ObservableObject {
    private let sceneStore: SceneStore
    private let definitionsByID: [String: AssetDefinition]
    private let assetStore: ImportedAssetStore
    private var loadTask: Task<Void, Never>?
    private var pendingDefinitionID: String?

    @Published private(set) var state: PlacementState = .idle
    @Published private(set) var session: PlacementSession?
    @Published private(set) var loadError: String?

    init(
        sceneStore: SceneStore,
        definitions: [AssetDefinition] = AssetCatalog.all,
        assetStore: ImportedAssetStore = ImportedAssetStore()
    ) {
        self.sceneStore = sceneStore
        self.definitionsByID = Dictionary(uniqueKeysWithValues: definitions.map { ($0.id, $0) })
        self.assetStore = assetStore
    }

    var isPlacing: Bool {
        state == .placing && session != nil
    }

    var isLoading: Bool {
        state == .loading
    }

    var activeDefinitionID: String? {
        session?.definitionID ?? pendingDefinitionID
    }

    var activeDefinition: AssetDefinition? {
        guard let activeDefinitionID else { return nil }
        return definitionsByID[activeDefinitionID]
    }

    /// The current catalogue item can be committed as a canonical UrbanObject.
    /// Imported assets retain their catalogue ID so the RealityKit layer can
    /// load the matching resource without changing the portable scene model.
    var canCommitCurrentPlacement: Bool {
        guard let definition = activeDefinition else { return false }

        switch definition.source {
        case .procedural, .proceduralStreet, .usdZ:
            return session?.isValid == true
        }
    }

    /// Starts placement for a new item, or cancels placement when the same
    /// item is selected again.
    func togglePlacement(for definitionID: String) {
        if activeDefinitionID == definitionID {
            cancelPlacement()
        } else {
            beginPlacement(for: definitionID)
        }
    }

    func beginPlacement(
        for definitionID: String,
        at position: SIMD3<Float>? = nil
    ) {
        guard let definition = definitionsByID[definitionID] else {
            cancelPlacement()
            return
        }

        cancelPlacement()
        pendingDefinitionID = definition.id
        loadError = nil

        let startingPosition = position ?? defaultPosition(for: definition)

        guard case .usdZ = definition.source else {
            beginSession(for: definition, at: startingPosition)
            return
        }

        state = .loading
        let assetStore = assetStore

        loadTask = Task { @MainActor [weak self] in
            do {
                guard case .usdZ(let resourceName) = definition.source else { return }
                try await assetStore.preload(resourceName: resourceName)

                guard
                    let self,
                    self.state == .loading,
                    self.pendingDefinitionID == definition.id
                else { return }

                self.beginSession(for: definition, at: startingPosition)
            } catch {
                guard
                    let self,
                    self.state == .loading,
                    self.pendingDefinitionID == definition.id
                else { return }

                self.session = nil
                self.state = .idle
                self.loadError = error.localizedDescription
            }
        }
    }

    /// Allows tests and callers that need deterministic sequencing to await the
    /// current asset load without exposing the internal task itself.
    func waitForCurrentLoad() async {
        await loadTask?.value
    }

    func updatePreviewPosition(_ position: SIMD3<Float>) {
        guard var session, state == .placing else { return }
        session.position = position
        self.session = session
    }

    func updatePreview(
        at point: SIMD3<Float>,
        in layout: StreetLayout
    ) {
        guard var session, state == .placing else { return }

        let resolution = PlacementSolver.resolve(
            point: point,
            in: layout,
            preservingHeight: session.position.y
        )
        session.position = resolution.position
        session.isValid = resolution.isValid
        self.session = session
    }

    func updatePreview(
        at point: SIMD3<Float>,
        in site: SiteScene
    ) {
        guard let road = site.roads.first else {
            updatePreview(at: point, in: site.primaryRoadLayout)
            return
        }

        guard var session, state == .placing else { return }
        let resolution = PlacementSolver.resolve(
            point: point,
            in: road,
            preservingHeight: session.position.y
        )
        session.position = resolution.position
        session.isValid = resolution.isValid
        self.session = session
    }

    func updatePreviewRotation(_ rotation: Float) {
        guard var session, state == .placing else { return }
        session.rotation = rotation
        self.session = session
    }

    func updatePreviewSize(_ size: SIMD3<Float>) {
        guard var session, state == .placing else { return }
        session.size = size
        self.session = session
    }

    func setPreviewValidity(_ isValid: Bool) {
        guard var session, state == .placing else { return }
        session.isValid = isValid
        self.session = session
    }

    func cancelPlacement() {
        loadTask?.cancel()
        loadTask = nil
        session = nil
        pendingDefinitionID = nil
        state = .idle
        loadError = nil
    }

    /// Converts the transient session into a stable scene object when the
    /// selected asset has a renderer-backed representation.
    @discardableResult
    func commitPlacement() -> UUID? {
        guard
            canCommitCurrentPlacement,
            let session,
            let definition = definitionsByID[session.definitionID],
            let object = makeObject(from: definition, session: session)
        else {
            return nil
        }

        sceneStore.addObject(object)
        cancelPlacement()
        return object.id
    }

    private func defaultPosition(for definition: AssetDefinition) -> SIMD3<Float> {
        switch definition.source {
        case .procedural(.building):
            return [0, definition.defaultSize.y / 2, 0]
        case .procedural(.warmMidRise), .procedural(.apartmentBlock), .procedural(.tree), .procedural(.sidewalk), .procedural(.road), .proceduralStreet, .usdZ:
            return .zero
        case .procedural(.bench):
            return [0, definition.defaultSize.y / 2, 0]
        }
    }

    private func beginSession(
        for definition: AssetDefinition,
        at position: SIMD3<Float>
    ) {
        session = PlacementSession(
            definition: definition,
            initialPosition: position
        )
        pendingDefinitionID = nil
        state = .placing
    }

    private func makeObject(
        from definition: AssetDefinition,
        session: PlacementSession
    ) -> UrbanObject? {
        let kind: UrbanObjectKind
        let assetID: String?

        switch definition.source {
        case .procedural(let proceduralKind):
            kind = proceduralKind
            assetID = nil
        case .proceduralStreet(.sidewalk):
            kind = .sidewalk
            assetID = nil
        case .proceduralStreet(.road):
            kind = .road
            assetID = nil
        case .usdZ:
            // Imported building geometry still participates in the same
            // canonical object system. The asset ID selects its renderer.
            kind = .apartmentBlock
            assetID = definition.id
        }

        return UrbanObject(
            kind: kind,
            assetID: assetID,
            position: session.position,
            size: session.size,
            rotation: session.rotation,
            color: definition.defaultColor
        )
    }
}
