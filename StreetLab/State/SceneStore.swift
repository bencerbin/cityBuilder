import Combine
import Foundation
import simd

/// The shared source of truth for the editable urban scene.
/// RealityKit and SwiftUI both observe this object rather than owning edits themselves.
@MainActor
final class SceneStore: ObservableObject {
    private(set) var originalScene: SiteScene
    private var history = SceneHistory()
    var isEditing: Bool { activeHistoryTransaction != nil }
    private var activeHistoryTransaction: (label: String, before: SiteScene)?

    @Published var proposedScene: SiteScene
    @Published var selection: SiteSelection?
    @Published private(set) var canUndo = false
    @Published private(set) var canRedo = false

    /// Compatibility bridge for the existing immersive object-editing code.
    /// A road selection intentionally appears as no selected object.
    var selectedObjectID: UUID? {
        get {
            guard case .object(let objectID) = selection else { return nil }
            return objectID
        }
        set {
            selection = newValue.map(SiteSelection.object)
        }
    }

    init(scene: UrbanScene = .demo) {
        let siteScene = scene.embeddedAsSiteScene()
        self.originalScene = siteScene
        self.proposedScene = siteScene
    }

    init(siteScene: SiteScene) {
        self.originalScene = siteScene
        self.proposedScene = siteScene
    }

    func restore(_ document: StreetLabDocument) {
        activeHistoryTransaction = nil
        history = SceneHistory()
        refreshHistoryState()
        selection = nil
        originalScene = document.originalScene
        proposedScene = document.proposedScene
    }

    func object(with id: UUID) -> UrbanObject? {
        proposedScene.urbanScene.objects.first { $0.id == id }
    }

    func road(with id: UUID) -> RoadSegment? {
        proposedScene.roads.first { $0.id == id }
    }

    /// Begins a transaction for a continuous gesture such as dragging.
    /// All intermediate scene updates are collapsed into one history entry.
    func beginHistoryTransaction(_ label: String) {
        guard activeHistoryTransaction == nil else { return }
        activeHistoryTransaction = (label, proposedScene)
    }

    /// Commits the current gesture as one undoable edit.
    func endHistoryTransaction() {
        guard let transaction = activeHistoryTransaction else { return }
        activeHistoryTransaction = nil

        guard transaction.before != proposedScene else { return }

        recordHistory(
            label: transaction.label,
            before: transaction.before,
            after: proposedScene
        )
    }

    @discardableResult
    func undo() -> Bool {
        guard let scene = history.undo() else { return false }
        proposedScene = scene
        if case .node(let id) = selection, scene.roadNetwork.node(id) == nil { selection = nil }
        refreshHistoryState()
        return true
    }

    @discardableResult
    func redo() -> Bool {
        guard let scene = history.redo() else { return false }
        proposedScene = scene
        if case .node(let id) = selection, scene.roadNetwork.node(id) == nil { selection = nil }
        refreshHistoryState()
        return true
    }

    func moveObject(id: UUID, to position: SIMD3<Float>) {
        guard let index = proposedScene.urbanScene.objects.firstIndex(where: { $0.id == id }) else { return }

        let before = proposedScene
        var scene = proposedScene.urbanScene
        scene.objects[index].position = position
        var siteScene = proposedScene
        siteScene.urbanScene = scene
        proposedScene = siteScene
        recordHistoryIfNeeded(label: "Move object", before: before)
    }

    func rotateObject(id: UUID, to rotation: Float) {
        guard let index = proposedScene.urbanScene.objects.firstIndex(where: { $0.id == id }) else { return }

        let before = proposedScene
        var scene = proposedScene.urbanScene
        scene.objects[index].rotation = rotation
        var siteScene = proposedScene
        siteScene.urbanScene = scene
        proposedScene = siteScene
        recordHistoryIfNeeded(label: "Rotate object", before: before)
    }

    @discardableResult
    func resizeObject(
        id: UUID,
        to size: SIMD3<Float>,
        position: SIMD3<Float>? = nil
    ) -> Bool {
        guard
            let index = proposedScene.urbanScene.objects.firstIndex(where: { $0.id == id }),
            size.x.isFinite,
            size.y.isFinite,
            size.z.isFinite,
            size.x > 0,
            size.y > 0,
            size.z > 0
        else { return false }

        let before = proposedScene
        var scene = proposedScene.urbanScene
        scene.objects[index].size = size

        if let position {
            scene.objects[index].position = position
        }

        var siteScene = proposedScene
        siteScene.urbanScene = scene
        proposedScene = siteScene
        recordHistoryIfNeeded(label: "Resize object", before: before)
        return true
    }

    @discardableResult
    func deleteObject(id: UUID) -> Bool {
        guard proposedScene.urbanScene.objects.contains(where: { $0.id == id }) else {
            return false
        }

        let before = proposedScene
        var scene = proposedScene.urbanScene
        scene.objects.removeAll { $0.id == id }
        var siteScene = proposedScene
        siteScene.urbanScene = scene
        proposedScene = siteScene

        if selection == .object(id) {
            selection = nil
        }

        recordHistoryIfNeeded(label: "Delete object", before: before)
        return true
    }

    @discardableResult
    func addObject(_ object: UrbanObject) -> UUID {
        let before = proposedScene
        var scene = proposedScene.urbanScene
        scene.objects.append(object)
        var siteScene = proposedScene
        siteScene.urbanScene = scene
        proposedScene = siteScene
        recordHistoryIfNeeded(label: "Add object", before: before)
        return object.id
    }

    @discardableResult
    func addRoad(_ road: RoadSegment) -> UUID? {
        guard
            RoadConstructionSolver.validationError(for: road) == nil,
            !proposedScene.roads.contains(where: { $0.id == road.id })
        else {
            return nil
        }

        let before = proposedScene
        var siteScene = proposedScene
        siteScene.roads.append(road)
        siteScene.roadNetwork.addFree(road)
        guard RoadNetworkValidator.validate(siteScene).isEmpty else { return nil }
        siteScene.synchronizeEmbeddedStreet()
        proposedScene = siteScene
        recordHistoryIfNeeded(label: "Add road", before: before)
        return road.id
    }

    @discardableResult
    func moveRoad(id: UUID, to position: SIMD2<Float>) -> Bool {
        guard position.x.isFinite, position.y.isFinite else { return false }

        return mutateRoad(id: id, label: "Move road") { road in
            road.position = position
        }
    }

    @discardableResult
    func rotateRoad(id: UUID, to rotation: Float) -> Bool {
        guard rotation.isFinite else { return false }

        return mutateRoad(id: id, label: "Rotate road") { road in
            road.rotation = rotation
        }
    }

    @discardableResult
    func resizeRoad(id: UUID, to length: Float) -> Bool {
        guard length.isFinite, length > 0.1 else { return false }

        return mutateRoad(id: id, label: "Resize road") { road in
            road.length = length
        }
    }

    @discardableResult
    func updateBoundary(_ boundary: SiteBoundary) -> Bool {
        let bounds = boundary.bounds
        guard
            bounds.minX.isFinite,
            bounds.maxX.isFinite,
            bounds.minZ.isFinite,
            bounds.maxZ.isFinite,
            bounds.width > 0,
            bounds.depth > 0
        else { return false }

        let before = proposedScene
        guard before.boundary != boundary else { return false }

        var siteScene = proposedScene
        siteScene.boundary = boundary
        proposedScene = siteScene
        recordHistoryIfNeeded(label: "Resize site boundary", before: before)
        return true
    }

    @discardableResult
    func updateRoadWidth(
        id: UUID,
        side: StreetSectionSide,
        kind: StreetSectionKind,
        width: Float,
        symmetryLocked: Bool = false
    ) -> Bool {
        guard width.isFinite, width >= 0 else { return false }

        return mutateRoad(id: id, label: "Edit road cross-section") { road in
            func setWidth(
                _ side: StreetSectionSide,
                on road: inout RoadSegment
            ) {
                switch side {
                case .negativeX:
                    road.crossSection.negativeX.setWidth(width, for: kind)
                case .positiveX:
                    road.crossSection.positiveX.setWidth(width, for: kind)
                }
            }

            setWidth(side, on: &road)

            if symmetryLocked {
                let oppositeSide: StreetSectionSide = side == .negativeX
                    ? .positiveX
                    : .negativeX
                setWidth(oppositeSide, on: &road)
            }
        }
    }

    @discardableResult
    func commitTerrain(_ stroke: TerrainStroke) -> Bool {
        let before = proposedScene
        guard !isEditing, before.id == stroke.siteID, before.boundary == stroke.boundary,
              before.terrain.heightfield == stroke.original, let field = stroke.result() else { return false }
        proposedScene.terrain.heightfield = field
        recordHistoryIfNeeded(label: stroke.tool.rawValue + " terrain", before: before)
        return true
    }

    private func recordHistoryIfNeeded(label: String, before: SiteScene) {
        guard activeHistoryTransaction == nil else { return }
        recordHistory(label: label, before: before, after: proposedScene)
    }

    @discardableResult
    private func editNetwork(_ label: String, _ edit: (inout SiteScene) -> Void) -> Bool {
        let before = proposedScene
        var next = before
        edit(&next)
        guard next != before, RoadNetworkValidator.validate(next).isEmpty else { return false }
        proposedScene = next
        recordHistoryIfNeeded(label: label, before: before)
        return true
    }

    func placeNode(_ point: SIMD2<Float>) -> UUID? {
        var result: UUID?
        let changed = editNetwork("Place node") { result = $0.insertNode(point) }
        return changed ? result : result.flatMap { proposedScene.roadNetwork.node($0)?.id }
    }

    func connectNodes(_ start: UUID, _ end: UUID) -> UUID? {
        var result: UUID?
        guard editNetwork("Connect nodes", { result = $0.connect(start, end) }) else { return nil }
        return result
    }

    func moveNode(_ id: UUID, to point: SIMD2<Float>) {
        editNetwork("Move node") { _ = $0.reposition(id, to: point) }
    }

    func disconnect(_ id: UUID, road: UUID? = nil) {
        editNetwork(road == nil ? "Delete node" : "Disconnect road") { site in
            site.roadNetwork.disconnect(id, road: road)
        }
        if road == nil { selection = nil }
    }

    func deleteRoad(_ id: UUID) {
        editNetwork("Delete road") { site in
            site.roads.removeAll { $0.id == id }
            site.roadNetwork.edges.removeAll { $0.roadID == id }
            site.roadNetwork.removeOrphans()
            site.synchronizeEmbeddedStreet()
        }
        selection = nil
    }

    func setSidewalks(_ enabled: Bool, at id: UUID) {
        editNetwork("Change junction corners") { site in
            if let i = site.roadNetwork.nodes.firstIndex(where: { $0.id == id }) {
                site.roadNetwork.nodes[i].continuousSidewalks = enabled
            }
        }
    }

    @discardableResult
    func setRoadAlignment(id: UUID, to alignment: RoadAlignment) -> Bool {
        mutateRoad(id: id, label: alignment == .straight ? "Straighten road" : "Bend road") {
            $0.alignment = alignment
        }
    }

    private func mutateRoad(
        id: UUID,
        label: String,
        _ mutation: (inout RoadSegment) -> Void
    ) -> Bool {
        guard let index = proposedScene.roads.firstIndex(where: { $0.id == id }) else {
            return false
        }

        let before = proposedScene
        var siteScene = proposedScene
        mutation(&siteScene.roads[index])
        let old = before.roads[index], new = siteScene.roads[index]
        if before.roadNetwork.connected(id),
           old.position != new.position || old.rotation != new.rotation || old.length != new.length {
            return false
        }

        guard new.alignment == .straight || new.fitsAlignment else { return false }
        if old.alignment != new.alignment,
           siteScene.roads.contains(where: { new.overlaps($0) }) { return false }
        if old.position != new.position || old.length != new.length || old.rotation != new.rotation {
            siteScene.roadNetwork.syncFree(new)
        }
        guard siteScene.roads != before.roads, RoadNetworkValidator.validate(siteScene).isEmpty else { return false }

        if old.length != new.length || old.crossSection != new.crossSection {
            siteScene.synchronizeEmbeddedStreet()
        }

        guard siteScene != before else { return false }

        proposedScene = siteScene
        recordHistoryIfNeeded(label: label, before: before)
        return true
    }

    private func recordHistory(label: String, before: SiteScene, after: SiteScene) {
        history.record(label: label, before: before, after: after)
        refreshHistoryState()
    }

    private func refreshHistoryState() {
        canUndo = history.canUndo
        canRedo = history.canRedo
    }
}
