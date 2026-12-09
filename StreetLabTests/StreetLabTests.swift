import XCTest
import RealityKit
@testable import StreetLab

final class StreetLayoutTests: XCTestCase {
    func testTotalWidthIsSumOfBothStreetSides() {
        let layout = StreetLayout(
            length: 28,
            vehicleLaneWidth: 3.2,
            parkingWidth: 2.4,
            bikeLaneWidth: 1.8,
            sidewalkWidth: 3.0
        )

        XCTAssertEqual(layout.totalWidth, 20.8, accuracy: 0.0001)
    }

    func testDemoSceneHasExpectedObjectKinds() {
        let kinds = Set(UrbanScene.demo.objects.map(\.kind))

        XCTAssertTrue(kinds.contains(.building))
        XCTAssertTrue(kinds.contains(.tree))
        XCTAssertTrue(kinds.contains(.bench))
    }

    func testStreetBoundsContainBoundaryPointButRejectOutsidePoint() {
        let layout = UrbanScene.demo.street

        XCTAssertTrue(layout.contains([layout.totalWidth / 2, 0, layout.length / 2]))
        XCTAssertFalse(layout.contains([layout.totalWidth / 2 + 0.01, 0, 0]))
    }
}

final class PlacementSolverTests: XCTestCase {
    func testResolvePreservesHeightAndMarksInteriorPointValid() {
        let layout = UrbanScene.demo.street

        let resolution = PlacementSolver.resolve(
            point: [2, 99, 3],
            in: layout,
            preservingHeight: 4
        )

        XCTAssertEqual(resolution.position, [2, 4, 3])
        XCTAssertTrue(resolution.isValid)
    }

    func testResolveMarksOutsidePointInvalid() {
        let layout = UrbanScene.demo.street

        let resolution = PlacementSolver.resolve(
            point: [layout.totalWidth, 0, 0],
            in: layout,
            preservingHeight: 1
        )

        XCTAssertFalse(resolution.isValid)
        XCTAssertEqual(resolution.position.y, 1, accuracy: 0.0001)
    }
}

final class RotationSolverTests: XCTestCase {
    func testSignedAngleOnXZPlane() {
        let angle = RotationSolver.signedAngleXZ(
            from: [1, 0, 0],
            to: [0, 0, 1]
        )

        XCTAssertEqual(angle, -.pi / 2, accuracy: 0.0001)
    }

    func testDegenerateVectorReturnsZero() {
        let angle = RotationSolver.signedAngleXZ(
            from: .zero,
            to: [1, 0, 0]
        )

        XCTAssertEqual(angle, 0, accuracy: 0.0001)
    }
}

final class ManipulationSessionTests: XCTestCase {
    func testXAxisLockPreservesZAndHeight() {
        var session = ManipulationSession(
            objectID: UUID(),
            initialPosition: [1, 2, 3]
        )
        session.lockedAxis = .x

        let position = session.updateMovePosition(
            rawPosition: [8, 20, 30],
            preservingHeight: session.initialPosition.y
        )

        XCTAssertEqual(position, [8, 2, 3])
    }

    func testFreeMovePreservesHeight() {
        var session = ManipulationSession(
            objectID: UUID(),
            initialPosition: [1, 2, 3]
        )

        let position = session.updateMovePosition(
            rawPosition: [8, 20, 30],
            preservingHeight: session.initialPosition.y
        )

        XCTAssertEqual(position, [8, 2, 30])
    }
}

@MainActor
final class SceneStoreTests: XCTestCase {
    func testMovingObjectChangesProposedSceneOnly() {
        let store = SceneStore()
        let object = store.proposedScene.objects[0]
        let newPosition: SIMD3<Float> = [12, 3, 4]

        store.moveObject(id: object.id, to: newPosition)

        XCTAssertEqual(store.object(with: object.id)?.position, newPosition)
        XCTAssertEqual(store.originalScene.objects[0].position, object.position)
    }

    func testMovingUnknownObjectDoesNothing() {
        let store = SceneStore()
        let original = store.proposedScene

        store.moveObject(id: UUID(), to: [12, 3, 4])

        XCTAssertEqual(store.proposedScene.objects.count, original.objects.count)
        XCTAssertEqual(store.proposedScene.objects[0].position, original.objects[0].position)
    }

    func testRotatingObjectUpdatesRotation() {
        let store = SceneStore()
        let objectID = store.proposedScene.objects[0].id

        store.rotateObject(id: objectID, to: .pi / 4)

        XCTAssertEqual(store.object(with: objectID)?.rotation ?? 0, .pi / 4, accuracy: 0.0001)
    }

    func testUndoAndRedoRestoreObjectPosition() {
        let store = SceneStore()
        let object = store.proposedScene.objects[0]
        let originalPosition = object.position
        let editedPosition: SIMD3<Float> = [12, 3, 4]

        store.moveObject(id: object.id, to: editedPosition)

        XCTAssertTrue(store.canUndo)
        XCTAssertFalse(store.canRedo)
        XCTAssertTrue(store.undo())
        XCTAssertEqual(store.object(with: object.id)?.position, originalPosition)
        XCTAssertFalse(store.canUndo)
        XCTAssertTrue(store.canRedo)
        XCTAssertTrue(store.redo())
        XCTAssertEqual(store.object(with: object.id)?.position, editedPosition)
    }

    func testNewEditClearsRedoHistory() {
        let store = SceneStore()
        let object = store.proposedScene.objects[0]

        store.moveObject(id: object.id, to: [12, 3, 4])
        XCTAssertTrue(store.undo())

        store.rotateObject(id: object.id, to: .pi / 4)

        XCTAssertFalse(store.canRedo)
        XCTAssertTrue(store.canUndo)
    }

    func testContinuousTransactionCreatesOneUndoStep() {
        let store = SceneStore()
        let object = store.proposedScene.objects[0]
        let originalPosition = object.position

        store.beginHistoryTransaction("Move object")
        store.moveObject(id: object.id, to: [8, 3, 4])
        store.moveObject(id: object.id, to: [12, 3, 4])
        store.endHistoryTransaction()

        XCTAssertTrue(store.undo())
        XCTAssertEqual(store.object(with: object.id)?.position, originalPosition)
        XCTAssertFalse(store.canUndo)
    }

    func testSelectedObjectCanBeResolvedForEditingTools() {
        let store = SceneStore()
        let object = store.proposedScene.objects[0]

        store.selectedObjectID = object.id

        XCTAssertEqual(store.object(with: store.selectedObjectID ?? UUID())?.id, object.id)
        XCTAssertEqual(store.object(with: store.selectedObjectID ?? UUID())?.kind, object.kind)
    }

    func testDeletingObjectRemovesItFromProposedSceneAndSelection() {
        let store = SceneStore()
        let object = store.proposedScene.objects[0]
        store.selectedObjectID = object.id

        XCTAssertTrue(store.deleteObject(id: object.id))
        XCTAssertNil(store.object(with: object.id))
        XCTAssertNil(store.selectedObjectID)
        XCTAssertEqual(store.originalScene.objects.count, UrbanScene.demo.objects.count)
        XCTAssertNotNil(store.originalScene.objects.first { $0.id == object.id })
    }

    func testDeletingUnknownObjectDoesNothing() {
        let store = SceneStore()
        let originalScene = store.proposedScene

        XCTAssertFalse(store.deleteObject(id: UUID()))
        XCTAssertEqual(store.proposedScene.objects.count, originalScene.objects.count)
    }
}

final class AssetCatalogTests: XCTestCase {
    func testCatalogContainsExpectedCategories() {
        let categories = Set(AssetCatalog.all.map(\.category))

        XCTAssertTrue(categories.contains(.buildings))
        XCTAssertTrue(categories.contains(.plants))
        XCTAssertTrue(categories.contains(.streets))
    }

    func testCatalogDefinitionsHaveStableIDs() {
        let ids = AssetCatalog.all.map(\.id)

        XCTAssertEqual(ids.count, Set(ids).count)
        XCTAssertNotNil(AssetCatalog.definition(withID: "building.warm"))
        XCTAssertNotNil(AssetCatalog.definition(withID: "building.warm.midrise"))
        XCTAssertNotNil(AssetCatalog.definition(withID: "building.apartment.block"))
    }
}

@MainActor
final class ImportedAssetStoreTests: XCTestCase {
    func testConcurrentRequestsShareOneLoad() async throws {
        var loadCount = 0
        let store = ImportedAssetStore(loader: { _ in
            loadCount += 1
            try await Task.sleep(nanoseconds: 25_000_000)
            return Entity()
        })

        async let first = store.instance(named: "ApartmentBlockLOD2")
        async let second = store.instance(named: "ApartmentBlockLOD2")
        _ = try await (first, second)

        XCTAssertEqual(loadCount, 1)
    }

    func testCachedInstancesAreIndependentClones() async throws {
        let store = ImportedAssetStore(loader: { _ in Entity() })

        let first = try await store.instance(named: "ApartmentBlockLOD2")
        let second = try await store.instance(named: "ApartmentBlockLOD2")

        XCTAssertFalse(first === second)
    }
}

@MainActor
final class StreetSceneBuilderTests: XCTestCase {
    func testImportedApartmentStartsWithoutProceduralFallback() {
        let registry = EntityRegistry()
        let root = Entity()
        let object = UrbanObject(
            kind: .apartmentBlock,
            assetID: "building.apartment.block",
            position: .zero,
            size: [6, 10.2, 9.8],
            color: .warmBuilding
        )

        let entity = StreetSceneBuilder(registry: registry).add(object, to: root)

        XCTAssertNil(entity.findEntity(named: "ImportedModelFallback"))
        XCTAssertNil(entity.findEntity(named: "ImportedModel"))
    }

    func testProceduralApartmentStillBuildsImmediately() {
        let registry = EntityRegistry()
        let root = Entity()
        let object = UrbanObject(
            kind: .apartmentBlock,
            position: .zero,
            size: [6, 10.2, 9.8],
            color: .warmBuilding
        )

        let entity = StreetSceneBuilder(registry: registry).add(object, to: root)

        XCTAssertNotNil(entity.findEntity(named: "ApartmentBlockMass"))
    }
}

final class SceneDocumentTests: XCTestCase {
    func testSceneDocumentRoundTripsThroughJSON() throws {
        let document = SceneDocument()
        let data = try document.jsonData()
        let decoded = try JSONDecoder().decode(SceneDocument.self, from: data)

        XCTAssertEqual(decoded.schemaVersion, SceneDocument.currentSchemaVersion)
        XCTAssertEqual(decoded.units, "meters")
        XCTAssertEqual(decoded.coordinateSystem, .xAcrossYUpZAlong)
        XCTAssertEqual(decoded.scene.objects.count, document.scene.objects.count)
        XCTAssertEqual(decoded.scene.street.totalWidth, document.scene.street.totalWidth, accuracy: 0.0001)
    }
}

@MainActor
final class PlacementStoreTests: XCTestCase {
    func testSelectingSameAssetTogglesPlacementOff() {
        let sceneStore = SceneStore()
        let placementStore = PlacementStore(sceneStore: sceneStore)

        placementStore.togglePlacement(for: "building.warm")
        XCTAssertEqual(placementStore.state, .placing)
        XCTAssertEqual(placementStore.activeDefinitionID, "building.warm")

        placementStore.togglePlacement(for: "building.warm")

        XCTAssertEqual(placementStore.state, .idle)
        XCTAssertNil(placementStore.session)
    }

    func testSelectingDifferentAssetReplacesSession() {
        let sceneStore = SceneStore()
        let placementStore = PlacementStore(sceneStore: sceneStore)

        placementStore.beginPlacement(for: "building.warm")
        let firstSessionID = placementStore.session?.id

        placementStore.togglePlacement(for: "plant.tree.standard")

        XCTAssertEqual(placementStore.state, .placing)
        XCTAssertEqual(placementStore.activeDefinitionID, "plant.tree.standard")
        XCTAssertNotEqual(placementStore.session?.id, firstSessionID)
    }

    func testCommittingPlacementAddsObjectToScene() {
        let sceneStore = SceneStore()
        let placementStore = PlacementStore(sceneStore: sceneStore)
        let originalCount = sceneStore.proposedScene.objects.count

        placementStore.beginPlacement(for: "plant.tree.standard", at: [2, 0, 3])
        let objectID = placementStore.commitPlacement()

        XCTAssertNotNil(objectID)
        XCTAssertEqual(sceneStore.proposedScene.objects.count, originalCount + 1)
        XCTAssertEqual(sceneStore.object(with: objectID!)?.position, [2, 0, 3])
        XCTAssertEqual(placementStore.state, .idle)
    }

    func testStreetAssetCanBeCommittedAsAPlacedObject() {
        let sceneStore = SceneStore()
        let placementStore = PlacementStore(sceneStore: sceneStore)
        let originalCount = sceneStore.proposedScene.objects.count

        placementStore.beginPlacement(for: "street.road.standard", at: [1, 0, 2])

        XCTAssertTrue(placementStore.canCommitCurrentPlacement)
        let objectID = placementStore.commitPlacement()

        XCTAssertNotNil(objectID)
        XCTAssertEqual(sceneStore.proposedScene.objects.count, originalCount + 1)
        XCTAssertEqual(sceneStore.object(with: objectID!)?.kind, .road)
    }

    func testWarmMidRiseCatalogItemCommitsItsProceduralKind() {
        let sceneStore = SceneStore()
        let placementStore = PlacementStore(sceneStore: sceneStore)

        placementStore.beginPlacement(for: "building.warm.midrise", at: [2, 6.5, 3])
        let objectID = placementStore.commitPlacement()

        XCTAssertEqual(sceneStore.object(with: objectID!)?.kind, .warmMidRise)
    }

    func testApartmentBlockCatalogItemKeepsItsImportedAssetIdentity() async {
        let sceneStore = SceneStore()
        let placementStore = PlacementStore(
            sceneStore: sceneStore,
            assetStore: ImportedAssetStore(loader: { _ in Entity() })
        )

        placementStore.beginPlacement(for: "building.apartment.block", at: [2, 7, 3])
        await placementStore.waitForCurrentLoad()
        let objectID = placementStore.commitPlacement()

        XCTAssertEqual(sceneStore.object(with: objectID!)?.kind, .apartmentBlock)
        XCTAssertEqual(sceneStore.object(with: objectID!)?.assetID, "building.apartment.block")
    }

    func testImportedAssetWaitsBeforeEnteringPlacement() async {
        let sceneStore = SceneStore()
        let placementStore = PlacementStore(
            sceneStore: sceneStore,
            assetStore: ImportedAssetStore(loader: { _ in
                try await Task.sleep(nanoseconds: 50_000_000)
                return Entity()
            })
        )

        placementStore.beginPlacement(for: "building.apartment.block")

        XCTAssertEqual(placementStore.state, .loading)
        XCTAssertTrue(placementStore.isLoading)
        XCTAssertFalse(placementStore.isPlacing)
        XCTAssertNil(placementStore.session)
        XCTAssertEqual(placementStore.activeDefinitionID, "building.apartment.block")

        await placementStore.waitForCurrentLoad()

        XCTAssertEqual(placementStore.state, .placing)
        XCTAssertFalse(placementStore.isLoading)
        XCTAssertTrue(placementStore.isPlacing)
        XCTAssertNotNil(placementStore.session)
    }

    func testFailedImportedAssetDoesNotEnterPlacement() async {
        enum TestError: Error { case unavailable }

        let sceneStore = SceneStore()
        let placementStore = PlacementStore(
            sceneStore: sceneStore,
            assetStore: ImportedAssetStore(loader: { _ in throw TestError.unavailable })
        )

        placementStore.beginPlacement(for: "building.apartment.block")
        await placementStore.waitForCurrentLoad()

        XCTAssertEqual(placementStore.state, .idle)
        XCTAssertFalse(placementStore.isPlacing)
        XCTAssertNil(placementStore.session)
        XCTAssertNotNil(placementStore.loadError)
    }

    func testCancelingWhileImportedAssetLoadsPreventsLatePlacement() async {
        let sceneStore = SceneStore()
        let placementStore = PlacementStore(
            sceneStore: sceneStore,
            assetStore: ImportedAssetStore(loader: { _ in
                try await Task.sleep(nanoseconds: 50_000_000)
                return Entity()
            })
        )

        placementStore.beginPlacement(for: "building.apartment.block")
        XCTAssertTrue(placementStore.isLoading)

        placementStore.cancelPlacement()
        try? await Task.sleep(nanoseconds: 75_000_000)

        XCTAssertEqual(placementStore.state, .idle)
        XCTAssertNil(placementStore.session)
        XCTAssertNil(placementStore.activeDefinitionID)
    }

    func testDraggingUpdatesPreviewWithoutChangingScene() {
        let sceneStore = SceneStore()
        let placementStore = PlacementStore(sceneStore: sceneStore)
        let originalCount = sceneStore.proposedScene.objects.count

        placementStore.beginPlacement(for: "building.warm")
        placementStore.updatePreview(
            at: [2, 99, 3],
            in: sceneStore.proposedScene.street
        )

        XCTAssertEqual(placementStore.session?.position, [2, 3, 3])
        XCTAssertTrue(placementStore.session?.isValid == true)
        XCTAssertEqual(sceneStore.proposedScene.objects.count, originalCount)
        XCTAssertEqual(placementStore.state, .placing)
    }

    func testInvalidPreviewCannotCommit() {
        let sceneStore = SceneStore()
        let placementStore = PlacementStore(sceneStore: sceneStore)
        let originalCount = sceneStore.proposedScene.objects.count
        let outsidePoint: SIMD3<Float> = [sceneStore.proposedScene.street.totalWidth, 0, 0]

        placementStore.beginPlacement(for: "building.warm")
        placementStore.updatePreview(
            at: outsidePoint,
            in: sceneStore.proposedScene.street
        )

        XCTAssertFalse(placementStore.session?.isValid == true)
        XCTAssertNil(placementStore.commitPlacement())
        XCTAssertEqual(sceneStore.proposedScene.objects.count, originalCount)
        XCTAssertEqual(placementStore.state, .placing)
    }

    func testExplicitCommitEndsPlacementAfterDrag() {
        let sceneStore = SceneStore()
        let placementStore = PlacementStore(sceneStore: sceneStore)
        let originalCount = sceneStore.proposedScene.objects.count

        placementStore.beginPlacement(for: "building.warm")
        placementStore.updatePreview(
            at: [2, 99, 3],
            in: sceneStore.proposedScene.street
        )
        let objectID = placementStore.commitPlacement()

        XCTAssertNotNil(objectID)
        XCTAssertEqual(sceneStore.proposedScene.objects.count, originalCount + 1)
        XCTAssertEqual(placementStore.state, .idle)
        XCTAssertNil(placementStore.session)
    }
}
