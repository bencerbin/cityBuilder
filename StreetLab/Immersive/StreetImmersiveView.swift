import RealityKit
import SwiftUI

struct StreetImmersiveView: View {
    @ObservedObject var sceneStore: SceneStore
    @EnvironmentObject private var placementStore: PlacementStore
    @EnvironmentObject private var presentationStore: SitePresentationStore
    @Environment(\.openWindow) private var openWindow
    @StateObject private var runtime: SceneRuntime
    @State private var manipulationSession: ManipulationSession?

    init(sceneStore: SceneStore, assetStore: ImportedAssetStore) {
        self.sceneStore = sceneStore
        _runtime = StateObject(wrappedValue: SceneRuntime(assetStore: assetStore))
    }

    var body: some View {
        RealityView { content in
            content.add(
                runtime.buildScene(
                    from: sceneStore.proposedScene
                )
            )
        } update: { _ in
            runtime.synchronize(with: sceneStore.proposedScene)
            runtime.updatePresentationScale(
                presentationStore.viewingScale
            )
            runtime.synchronizePlacementPreview(
                definition: placementStore.activeDefinition,
                session: placementStore.session
            )
            runtime.updateScaleHandles(
                for: sceneStore.selectedObjectID,
                objectSize: sceneStore.selectedObjectID.flatMap {
                    sceneStore.object(with: $0)?.size
                },
                objectRotation: sceneStore.selectedObjectID.flatMap {
                    sceneStore.object(with: $0)?.rotation
                }
            )
        }
        .overlay {
            if let error = runtime.terrainError {
                Text("Terrain could not be updated. " + error).padding().glassBackgroundEffect()
            }
        }
        .gesture(
            SpatialTapGesture(coordinateSpace: .global)
                .targetedToAnyEntity()
                .onEnded { value in
                    if runtime.isBackgroundSurface(value.entity) {
                        if placementStore.isPlacing {
                            guard let root = runtime.rootEntity else {
                                placementStore.cancelPlacement()
                                return
                            }

                            let convertedPoint = value.convert(
                                value.location3D,
                                from: .global,
                                to: root
                            )
                            let tappedPoint = SIMD3<Float>(
                                Float(convertedPoint.x),
                                Float(convertedPoint.y),
                                Float(convertedPoint.z)
                            )

                            placementStore.updatePreview(
                                at: tappedPoint,
                                in: sceneStore.proposedScene
                            )

                            if placementStore.session?.isValid == true {
                                placementStore.commitPlacement()
                            } else {
                                placementStore.cancelPlacement()
                            }
                            sceneStore.selectedObjectID = nil
                            return
                        }

                        sceneStore.selectedObjectID = nil
                        return
                    }

                    if placementStore.isPlacing {
                        placementStore.cancelPlacement()
                        sceneStore.selectedObjectID = nil
                        return
                    }

                    if let axisHandle = runtime.axisHandle(for: value.entity) {
                        sceneStore.selectedObjectID = axisHandle.objectID
                        return
                    }

                    if let scaleHandle = runtime.scaleHandle(for: value.entity) {
                        sceneStore.selectedObjectID = scaleHandle.objectID
                        return
                    }

                    if let rotationHandle = runtime.rotationHandle(for: value.entity) {
                        sceneStore.selectedObjectID = rotationHandle.objectID
                        return
                    }

                    let objectID = runtime.objectID(for: value.entity)
                    guard let objectID else { return }

                    sceneStore.selectedObjectID = objectID
                }
        )
        .onChange(of: sceneStore.selection) { _, selection in
            let objectID: UUID?
            if case .object(let selectedID) = selection {
                objectID = selectedID
            } else {
                objectID = nil
            }

            runtime.updateSelection(to: objectID)
            runtime.updateAxisGizmo(
                for: objectID,
                objectSize: objectID.flatMap { sceneStore.object(with: $0)?.size },
                objectRotation: objectID.flatMap { sceneStore.object(with: $0)?.rotation }
            )

            if case .object = selection {
                openWindow(id: "StreetTools")
            }
        }
        .simultaneousGesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .global)
                .targetedToAnyEntity()
                .onChanged { value in
                    if placementStore.isPlacing {
                        guard
                            runtime.isBackgroundSurface(value.entity),
                            let root = runtime.rootEntity
                        else { return }

                        let convertedPoint = value.convert(
                            value.location3D,
                            from: .global,
                            to: root
                        )
                        let draggedPoint = SIMD3<Float>(
                            Float(convertedPoint.x),
                            Float(convertedPoint.y),
                            Float(convertedPoint.z)
                        )

                        placementStore.updatePreview(
                            at: draggedPoint,
                            in: sceneStore.proposedScene
                        )
                        return
                    }

                    let axisHandle = runtime.axisHandle(for: value.entity)
                    let scaleHandle = runtime.scaleHandle(for: value.entity)
                    let rotationHandle = runtime.rotationHandle(for: value.entity)
                    let objectID = scaleHandle?.objectID
                        ?? rotationHandle?.objectID
                        ?? axisHandle?.objectID
                        ?? runtime.objectID(for: value.entity)

                    guard
                        let objectID,
                        let object = sceneStore.object(with: objectID),
                        let objectEntity = runtime.entity(for: objectID),
                        let parent = objectEntity.parent
                    else { return }

                    if let scaleHandle {
                        if manipulationSession == nil {
                            manipulationSession = ManipulationSession(
                                objectID: objectID,
                                mode: .resize,
                                handle: .scale(scaleHandle.handle),
                                initialPosition: object.position,
                                initialRotation: object.rotation,
                                initialSize: object.size
                            )
                            sceneStore.beginHistoryTransaction("Resize object")
                            sceneStore.selectedObjectID = objectID
                            runtime.updateSelection(to: objectID)
                        }

                        guard var session = manipulationSession,
                              session.objectID == objectID
                        else { return }

                        let dragDelta = value.convert(
                            value.translation3D,
                            from: .global,
                            to: parent
                        )
                        let resolution = session.updateScale(
                            worldDragDelta: SIMD3<Float>(
                                Float(dragDelta.x),
                                Float(dragDelta.y),
                                Float(dragDelta.z)
                            )
                        )
                        manipulationSession = session

                        if let resolution {
                            sceneStore.resizeObject(
                                id: objectID,
                                to: resolution.size,
                                position: session.currentPosition
                            )
                        }
                        return
                    }

                    if rotationHandle != nil {
                        let convertedPoint = value.convert(
                            value.location3D,
                            from: .global,
                            to: parent
                        )
                        let currentPoint = SIMD3<Float>(
                            Float(convertedPoint.x),
                            Float(convertedPoint.y),
                            Float(convertedPoint.z)
                        )

                        if manipulationSession == nil {
                            manipulationSession = ManipulationSession(
                                objectID: objectID,
                                mode: .rotate,
                                handle: .rotationY,
                                initialPosition: object.position,
                                initialRotation: object.rotation,
                                initialSize: object.size,
                                startPoint: currentPoint
                            )
                            sceneStore.beginHistoryTransaction("Rotate object")
                            sceneStore.selectedObjectID = objectID
                            runtime.updateSelection(to: objectID)
                        }

                        guard var session = manipulationSession,
                              session.objectID == objectID
                        else { return }

                        let targetRotation = session.updateRotation(
                            currentPoint: currentPoint
                        )
                        manipulationSession = session
                        sceneStore.rotateObject(
                            id: objectID,
                            to: targetRotation
                        )
                        return
                    }
                    if manipulationSession == nil {
                        manipulationSession = ManipulationSession(
                            objectID: objectID,
                            mode: .move,
                            handle: axisHandle.map { .axis($0.axis) },
                            initialPosition: object.position,
                            initialRotation: object.rotation,
                            initialSize: object.size
                        )
                        sceneStore.beginHistoryTransaction("Move object")
                        manipulationSession?.lockedAxis = axisHandle?.axis
                        sceneStore.selectedObjectID = objectID
                        runtime.updateSelection(to: objectID)
                        runtime.setActiveAxis(axisHandle?.axis)
                    }

                    guard manipulationSession?.objectID == objectID else { return }

                    let movement = value.convert(value.translation3D, from: .global, to: parent)
                    guard var session = manipulationSession else { return }

                    let rawPosition = session.initialPosition + movement
                    let targetPosition = session.updateMovePosition(
                        rawPosition: rawPosition,
                        preservingHeight: session.initialPosition.y
                    )
                    manipulationSession = session

                    sceneStore.moveObject(
                        id: objectID,
                        to: targetPosition
                    )
                }
                .onEnded { _ in
                    if placementStore.isPlacing {
                        // Dragging only updates the transient preview. A later
                        // spatial tap is still required to commit it.
                        return
                    }

                    if manipulationSession != nil {
                        sceneStore.endHistoryTransaction()
                    }
                    manipulationSession = nil
                    runtime.setActiveAxis(nil)
                }
        )
    }
}

@MainActor
final class SceneRuntime: ObservableObject {
    private let assetStore: ImportedAssetStore
    private let registry = EntityRegistry()
    private var root: Entity?
    private var selectedObjectID: UUID?
    private var axisGizmo: Entity?
    private var axisGizmoObjectID: UUID?
    private var placementPreview: Entity?
    private var placementPreviewSessionID: UUID?
    private var placementPreviewDefinitionID: String?
    private var placementPreviewSize: SIMD3<Float>?
    private var loadingImportedModelKeys = Set<String>()
    private var baseSizes: [UUID: SIMD3<Float>] = [:]
    private var renderedNetwork = RoadNetwork()
    private var renderedRoads: [RoadSegment] = []
    private var installedTerrain: (field: TerrainHeightfield, bounds: SiteBounds)?
    private var requestedField: TerrainHeightfield?
    private var terrainTask: Task<Void,Never>?
    @Published private(set) var terrainError: String?

    func waitForTerrain() async { await terrainTask?.value }

    private func updateTerrain(_ site: SiteScene, root: Entity) {
        terrainTask?.cancel()
        requestedField = site.terrain.heightfield
        renderedBoundary = site.boundary
        terrainError = nil
        guard let field = requestedField, field.heights.contains(where: { $0 != 0 }) else {
            StreetSceneBuilder(registry: registry).replaceBasePlate(in: root,boundary: site.boundary)
            installedTerrain = nil
            terrainTask = nil
            return
        }
        let bounds = site.boundary.bounds
        terrainTask = Task { [weak self,weak root] in
            do {
                let installed = self?.installedTerrain
                let terrain = try await TerrainRenderer.build(field,bounds: bounds,
                    previous: installed?.bounds == bounds ? installed?.field : nil,
                    plate: root?.findEntity(named: "BasePlate"))
                try Task.checkCancellation()
                guard let root, self != nil else { return }
                root.findEntity(named: "BasePlate")?.removeFromParent()
                root.findEntity(named: "SelectionSurface")?.removeFromParent()
                root.addChild(terrain)
                self?.installedTerrain = (field,bounds)
            } catch {
                if !Task.isCancelled { self?.terrainError = error.localizedDescription }
            }
        }
    }

    private var renderedBoundary: SiteBoundary = .empty
    init(assetStore: ImportedAssetStore) {
        self.assetStore = assetStore
    }

    var rootEntity: Entity? {
        root
    }

    func buildScene(from site: SiteScene) -> Entity {
        if let root {
            return root
        }

        let root = StreetSceneBuilder(registry: registry).makeScene(from: site)

        for object in site.urbanSceneProjection.objects {
            baseSizes[object.id] = VisualSizingPolicy.baseSize(for: object)
        }
        renderedRoads = site.roads
        renderedNetwork = site.roadNetwork
        renderedBoundary = site.boundary

        // The model remains in real-world metres. This transform is only for the
        // initial simulator presentation so the whole neighbourhood fits in view.
        root.scale = SitePresentationScaleSolver.rootScale(for: .standard)
        root.position = [0, 0.75, -1.6]

        self.root = root
        if site.terrain.heightfield != nil { updateTerrain(site,root: root) }
        return root
    }

    func updatePresentationScale(_ viewingScale: SiteViewingScale) {
        guard let root else { return }
        root.scale = SitePresentationScaleSolver.rootScale(for: viewingScale)
    }

    func synchronize(with site: SiteScene) {
        let model = site.urbanSceneProjection
        let liveObjectIDs = Set(model.objects.map(\.id))

        if renderedRoads != site.roads || renderedNetwork != site.roadNetwork, let root {
            StreetSceneBuilder(registry: registry).replaceRoads(
                in: root,
                site: site
            )
            renderedRoads = site.roads
            renderedNetwork = site.roadNetwork
        }

        if let root, renderedBoundary != site.boundary || requestedField != site.terrain.heightfield {
            updateTerrain(site,root: root)
        }

        for objectID in Array(registry.entities.keys)
        where !liveObjectIDs.contains(objectID) {
            registry.entity(for: objectID)?.removeFromParent()
            registry.remove(objectID: objectID)
            baseSizes.removeValue(forKey: objectID)

            if axisGizmoObjectID == objectID {
                hideAxisGizmo()
            }
        }

        for object in model.objects {
            let entity: Entity

            if let registeredEntity = registry.entity(for: object.id) {
                entity = registeredEntity
            } else {
                guard let root else { continue }
                entity = StreetSceneBuilder(registry: registry).add(object, to: root)
                baseSizes[object.id] = VisualSizingPolicy.baseSize(for: object)
            }

            entity.position = object.position
            entity.orientation = simd_quatf(angle: object.rotation, axis: [0, 1, 0])
            entity.scale = VisualSizingPolicy.scale(
                for: object.size,
                relativeTo: baseSizes[object.id] ?? object.size
            )
            loadImportedModelIfNeeded(for: object, into: entity)
        }

        if
            let axisGizmo,
            let axisGizmoObjectID,
            let objectEntity = registry.entity(for: axisGizmoObjectID)
        {
            axisGizmo.position = objectEntity.position
        }
    }

    func synchronizePlacementPreview(
        definition: AssetDefinition?,
        session: PlacementSession?
    ) {
        guard let root, let definition, let session else {
            removePlacementPreview()
            return
        }

        let needsRebuild = placementPreview == nil
            || placementPreviewSessionID != session.id
            || placementPreviewDefinitionID != definition.id
            || placementPreviewSize != session.size

        if needsRebuild {
            removePlacementPreview()

            guard let preview = StreetSceneBuilder(registry: registry)
                .makePlacementPreview(for: definition, session: session)
            else { return }

            root.addChild(preview)
            placementPreview = preview
            placementPreviewSessionID = session.id
            placementPreviewDefinitionID = definition.id
            placementPreviewSize = session.size

            if case .usdZ(let resourceName) = definition.source {
                loadImportedModel(
                    resourceName: resourceName,
                    into: preview,
                    scale: .one,
                    key: "preview-\(session.id.uuidString)",
                    opacity: 0.42
                )
            }
        } else {
            placementPreview?.position = session.position
            placementPreview?.orientation = simd_quatf(
                angle: session.rotation,
                axis: [0, 1, 0]
            )
        }
    }

    private func removePlacementPreview() {
        placementPreview?.removeFromParent()
        placementPreview = nil
        placementPreviewSessionID = nil
        placementPreviewDefinitionID = nil
        placementPreviewSize = nil
    }

    private func loadImportedModelIfNeeded(for object: UrbanObject, into entity: Entity) {
        guard
            let assetID = object.assetID,
            let definition = AssetCatalog.definition(withID: assetID),
            case .usdZ(let resourceName) = definition.source,
            entity.findEntity(named: "ImportedModel") == nil
        else { return }

        loadImportedModel(
            resourceName: resourceName,
            into: entity,
            scale: .one,
            key: "object-\(object.id.uuidString)"
        )
    }

    private func loadImportedModel(
        resourceName: String,
        into parent: Entity,
        scale: SIMD3<Float>,
        key: String,
        opacity: Float? = nil
    ) {
        guard loadingImportedModelKeys.insert(key).inserted else { return }
        let assetStore = assetStore

        Task { @MainActor [weak self, weak parent] in
            defer { self?.loadingImportedModelKeys.remove(key) }

            do {
                let imported = try await assetStore.instance(named: resourceName)
                imported.name = "ImportedModel"
                imported.scale = scale
                if let opacity {
                    self?.applyOpacity(opacity, recursivelyTo: imported)
                }
                parent?.addChild(imported)
            } catch {
                // PlacementStore preloads imported assets before placement can
                // begin, so a failed preview load should remain empty rather
                // than showing a misleading procedural stand-in.
                print("StreetLab could not load \(resourceName): \(error)")
            }
        }
    }

    /// Imported USDZ files can contain ModelComponents several levels below
    /// their root entity. Walk the whole hierarchy so every mesh receives the
    /// same preview blending mode while preserving its original textures.
    private func applyOpacity(_ opacity: Float, recursivelyTo entity: Entity) {
        if var model = entity.components[ModelComponent.self] {
            model.materials = model.materials.map { material in
                if var material = material as? UnlitMaterial {
                    material.blending = .transparent(opacity: .init(floatLiteral: opacity))
                    return material
                }

                if var material = material as? PhysicallyBasedMaterial {
                    material.blending = .transparent(opacity: .init(floatLiteral: opacity))
                    return material
                }

                return material
            }
            entity.components.set(model)
        }

        for child in entity.children {
            applyOpacity(opacity, recursivelyTo: child)
        }
    }

    func objectID(for entity: Entity) -> UUID? {
        registry.objectID(for: entity)
    }

    func axisHandle(for entity: Entity) -> AxisHandleComponent? {
        var current: Entity? = entity

        while let candidate = current {
            if let component = candidate.components[AxisHandleComponent.self] {
                return component
            }
            current = candidate.parent
        }

        return nil
    }

    func rotationHandle(for entity: Entity) -> RotationHandleComponent? {
        var current: Entity? = entity

        while let candidate = current {
            if let component = candidate.components[RotationHandleComponent.self] {
                return component
            }
            current = candidate.parent
        }

        return nil
    }

    func scaleHandle(for entity: Entity) -> ScaleHandleComponent? {
        var current: Entity? = entity

        while let candidate = current {
            if let component = candidate.components[ScaleHandleComponent.self] {
                return component
            }
            current = candidate.parent
        }

        return nil
    }

    func isBackgroundSurface(_ entity: Entity) -> Bool {
        var current: Entity? = entity

        while let candidate = current {
            if candidate.components[BackgroundSurfaceComponent.self] != nil {
                return true
            }
            current = candidate.parent
        }

        return false
    }

    func entity(for objectID: UUID) -> Entity? {
        registry.entity(for: objectID)
    }

    func updateAxisGizmo(
        for objectID: UUID?,
        objectSize: SIMD3<Float>?,
        objectRotation: Float?
    ) {
        guard let objectID, let objectSize else {
            hideAxisGizmo()
            return
        }

        guard let root, let objectEntity = registry.entity(for: objectID) else { return }

        axisGizmo?.removeFromParent()

        let largestDimension = max(objectSize.x, max(objectSize.y, objectSize.z))
        let length = max(1.5, largestDimension * 0.75)
        let gizmo = AxisGizmoBuilder.make(
            length: length,
            objectID: objectID,
            objectSize: objectSize,
            objectRotation: objectRotation ?? 0
        )
        gizmo.position = objectEntity.position
        root.addChild(gizmo)

        axisGizmo = gizmo
        axisGizmoObjectID = objectID
        setActiveAxis(nil)
    }

    func updateScaleHandles(
        for objectID: UUID?,
        objectSize: SIMD3<Float>?,
        objectRotation: Float?
    ) {
        guard let objectID, let objectSize, let gizmo = axisGizmo,
              axisGizmoObjectID == objectID
        else { return }

        AxisGizmoBuilder.updateScaleHandles(
            in: gizmo,
            objectSize: objectSize,
            objectRotation: objectRotation ?? 0
        )
    }

    func hideAxisGizmo() {
        axisGizmo?.isEnabled = false
        axisGizmoObjectID = nil
    }

    func setActiveAxis(_ axis: DragAxis?) {
        guard let axisGizmo else { return }

        for handle in axisGizmo.children {
            guard let component = handle.components[AxisHandleComponent.self] else { continue }

            let isActive = component.axis == axis
            handle.scale = SIMD3(repeating: isActive ? 1.25 : 1.0)
            let material = axisMaterial(for: component.axis, opacity: isActive ? 1.0 : 0.45)

            for visual in handle.children {
                guard let model = visual as? ModelEntity else { continue }
                model.model?.materials = [material]
            }
        }
    }

    func updateSelection(to objectID: UUID?) {
        if selectedObjectID == objectID { return }

        if let selectedObjectID {
            setIndicator(for: selectedObjectID, enabled: false)
        }

        if let objectID {
            setIndicator(for: objectID, enabled: true)
        }

        selectedObjectID = objectID
    }

    private func setIndicator(for objectID: UUID, enabled: Bool) {
        guard let entity = registry.entity(for: objectID) else { return }
        entity.children
            .first { $0.components[SelectionIndicatorComponent.self] != nil }?
            .isEnabled = enabled
    }

    private func axisMaterial(for axis: DragAxis, opacity: Float) -> UnlitMaterial {
        let color: SimpleMaterial.Color

        switch axis {
        case .x:
            color = .red
        case .y:
            color = .green
        case .z:
            color = .blue
        case .xz:
            color = .white
        }

        var material = UnlitMaterial(color: color)
        material.blending = opacity >= 1
            ? .opaque
            : .transparent(opacity: .init(floatLiteral: opacity))
        return material
    }
}
