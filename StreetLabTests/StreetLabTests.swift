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

final class SiteSceneCompatibilityTests: XCTestCase {
    func testEmbeddingAndExtractingPreservesUrbanScene() {
        let original = UrbanScene.demo
        let siteID = UUID()

        let site = original.embeddedAsSiteScene(
            id: siteID,
            name: "Demo Site"
        )

        XCTAssertEqual(site.id, siteID)
        XCTAssertEqual(site.name, "Demo Site")
        XCTAssertEqual(site.extractingUrbanScene(), original)
    }

    func testCompatibilityPreservesStableObjectIDsAndTransforms() {
        let original = UrbanScene.demo
        let site = original.embeddedAsSiteScene()
        let extracted = site.extractingUrbanScene()

        XCTAssertEqual(
            extracted.objects.map(\.id),
            original.objects.map(\.id)
        )
        XCTAssertEqual(
            extracted.objects.map(\.position),
            original.objects.map(\.position)
        )
        XCTAssertEqual(
            extracted.objects.map(\.size),
            original.objects.map(\.size)
        )
        XCTAssertEqual(
            extracted.objects.map(\.rotation),
            original.objects.map(\.rotation)
        )
    }

    func testSiteSceneCodableRoundTripPreservesCompatibilityPayload() throws {
        let site = UrbanScene.demo.embeddedAsSiteScene(
            id: UUID(),
            name: "Encodable Site"
        )
        let data = try JSONEncoder().encode(site)
        let decoded = try JSONDecoder().decode(SiteScene.self, from: data)

        XCTAssertEqual(decoded, site)
        XCTAssertEqual(decoded.extractingUrbanScene(), UrbanScene.demo)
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

final class ScaleSolverTests: XCTestCase {
    func testXAxisResizeChangesOnlyWidth() {
        let result = ScaleSolver.resolve(
            initialSize: [4, 6, 8],
            worldDragDelta: [1, 0, 0],
            objectRotation: 0,
            handle: .axis(axis: .x, side: .positive),
            anchor: .center
        )

        XCTAssertEqual(result.size, [6, 6, 8])
        XCTAssertEqual(result.localCenterOffset, .zero)
    }

    func testYAxisResizeChangesOnlyHeight() {
        let result = ScaleSolver.resolve(
            initialSize: [4, 6, 8],
            worldDragDelta: [0, 1, 0],
            objectRotation: 0,
            handle: .axis(axis: .y, side: .positive),
            anchor: .center
        )

        XCTAssertEqual(result.size, [4, 8, 8])
    }

    func testUniformResizePreservesProportions() {
        let result = ScaleSolver.resolve(
            initialSize: [2, 4, 6],
            worldDragDelta: [0.5, 0, 0],
            objectRotation: 0,
            handle: .uniform(
                corner: ScaleCorner(x: .positive, y: .positive, z: .positive)
            ),
            anchor: .center
        )

        XCTAssertEqual(result.size.x, 3, accuracy: 0.0001)
        XCTAssertEqual(result.size.y, 6, accuracy: 0.0001)
        XCTAssertEqual(result.size.z, 9, accuracy: 0.0001)
        XCTAssertEqual(result.size.y / result.size.x, 2, accuracy: 0.0001)
        XCTAssertEqual(result.size.z / result.size.x, 3, accuracy: 0.0001)
    }

    func testMinimumSizeIsEnforced() {
        let result = ScaleSolver.resolve(
            initialSize: [2, 3, 4],
            worldDragDelta: [-10, 0, 0],
            objectRotation: 0,
            handle: .axis(axis: .x, side: .positive),
            anchor: .center,
            constraints: ScaleConstraints(minimumSize: [1, 2, 3])
        )

        XCTAssertEqual(result.size, [1, 3, 4])
    }

    func testMaximumSizeIsEnforced() {
        let result = ScaleSolver.resolve(
            initialSize: [2, 3, 4],
            worldDragDelta: [10, 0, 0],
            objectRotation: 0,
            handle: .axis(axis: .x, side: .positive),
            anchor: .center,
            constraints: ScaleConstraints(maximumSize: [5, 6, 7])
        )

        XCTAssertEqual(result.size, [5, 3, 4])
    }

    func testRotatedObjectCalculatesDragInLocalCoordinates() {
        let result = ScaleSolver.resolve(
            initialSize: [4, 6, 8],
            worldDragDelta: [0, 0, -1],
            objectRotation: .pi / 2,
            handle: .axis(axis: .x, side: .positive),
            anchor: .center
        )

        XCTAssertEqual(result.size, [6, 6, 8])
    }

    func testOppositeFaceRemainsFixedWhenAxisHandleMoves() {
        let result = ScaleSolver.resolve(
            initialSize: [4, 4, 4],
            worldDragDelta: [1, 0, 0],
            objectRotation: 0,
            handle: .axis(axis: .x, side: .positive),
            anchor: .opposite
        )

        XCTAssertEqual(result.size, [6, 4, 4])
        XCTAssertEqual(result.localCenterOffset, [1, 0, 0])

        let originalNegativeFace: Float = -4 / 2
        let resizedNegativeFace = result.localCenterOffset.x - result.size.x / 2
        XCTAssertEqual(resizedNegativeFace, originalNegativeFace, accuracy: 0.0001)
    }
}

final class VisualSizingPolicyTests: XCTestCase {
    func testCurrentPolicyUsesParentScaling() {
        for definition in AssetCatalog.all {
            let object = UrbanObject(
                kind: .building,
                position: .zero,
                size: definition.defaultSize,
                color: definition.defaultColor
            )

            XCTAssertEqual(
                VisualSizingPolicy.strategy(for: object),
                .parentEntityScale
            )
        }
    }

    func testImportedAssetUsesCatalogDefaultAsBaseSize() {
        let definition = AssetCatalog.definition(withID: "building.apartment.block")!
        let object = UrbanObject(
            kind: .apartmentBlock,
            assetID: definition.id,
            position: .zero,
            size: definition.defaultSize * 2,
            color: definition.defaultColor
        )

        XCTAssertEqual(VisualSizingPolicy.baseSize(for: object), definition.defaultSize)
        XCTAssertEqual(VisualSizingPolicy.scale(for: object), [2, 2, 2])
    }

    func testProceduralObjectUsesItsAuthoredSizeAsBaseline() {
        let object = UrbanObject(
            kind: .building,
            position: .zero,
            size: [8, 6, 8],
            color: .warmBuilding
        )

        XCTAssertEqual(VisualSizingPolicy.baseSize(for: object), object.size)
        XCTAssertEqual(VisualSizingPolicy.scale(for: object), [1, 1, 1])
    }
}

@MainActor
final class ScaleGizmoIntegrationTests: XCTestCase {
    func testGizmoCreatesAxisAndUniformScaleHandlesWithStableIdentity() {
        let objectID = UUID()
        let gizmo = AxisGizmoBuilder.make(
            length: 2,
            objectID: objectID,
            objectSize: [4, 6, 8]
        )

        let scaleRoot = gizmo.children.first { $0.name == "ScaleHandles" }
        let handles = scaleRoot?.children.compactMap {
            $0.components[ScaleHandleComponent.self]
        } ?? []

        XCTAssertEqual(handles.count, 14)
        XCTAssertTrue(handles.allSatisfy { $0.objectID == objectID })
        XCTAssertEqual(
            handles.filter {
                if case .axis = $0.handle { return true }
                return false
            }.count,
            6
        )
        XCTAssertEqual(
            handles.filter {
                if case .uniform = $0.handle { return true }
                return false
            }.count,
            8
        )
    }

    func testScaleHandlePositionsUpdateWhenObjectSizeChanges() {
        let gizmo = AxisGizmoBuilder.make(
            length: 2,
            objectID: UUID(),
            objectSize: [4, 4, 4]
        )
        let scaleRoot = gizmo.children.first { $0.name == "ScaleHandles" }!
        let xPositive = scaleRoot.children.first {
            guard let component = $0.components[ScaleHandleComponent.self] else { return false }
            guard case let .axis(axis, side) = component.handle else { return false }
            return axis == .x && side == .positive
        }!

        XCTAssertEqual(xPositive.position.x, 2.32, accuracy: 0.0001)

        AxisGizmoBuilder.updateScaleHandles(
            in: gizmo,
            objectSize: [8, 4, 4],
            objectRotation: 0
        )

        XCTAssertEqual(xPositive.position.x, 4.64, accuracy: 0.0001)
    }

    func testScaleGestureUpdatesSceneButCreatesOneUndoStep() {
        let store = SceneStore()
        let object = store.proposedScene.objects[0]
        let originalSize = object.size
        var session = ManipulationSession(
            objectID: object.id,
            mode: .resize,
            handle: .scale(.axis(axis: .x, side: .positive)),
            initialPosition: object.position,
            initialRotation: object.rotation,
            initialSize: object.size
        )

        store.beginHistoryTransaction("Resize object")
        for delta in [SIMD3<Float>(0.25, 0, 0), [0.5, 0, 0], [1, 0, 0]] {
            guard let resolution = session.updateScale(worldDragDelta: delta) else {
                XCTFail("Expected scale resolution")
                return
            }
            XCTAssertTrue(
                store.resizeObject(
                    id: object.id,
                    to: resolution.size,
                    position: session.currentPosition
                )
            )
        }
        store.endHistoryTransaction()

        XCTAssertNotEqual(store.object(with: object.id)?.size, originalSize)
        XCTAssertTrue(store.undo())
        XCTAssertEqual(store.object(with: object.id)?.size, originalSize)
        XCTAssertFalse(store.canUndo)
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

    func testResizingObjectUpdatesSizeAndPosition() {
        let store = SceneStore()
        let object = store.proposedScene.objects[0]

        XCTAssertTrue(
            store.resizeObject(
                id: object.id,
                to: [10, 8, 6],
                position: [2, 4, 5]
            )
        )

        XCTAssertEqual(store.object(with: object.id)?.size, [10, 8, 6])
        XCTAssertEqual(store.object(with: object.id)?.position, [2, 4, 5])
    }

    func testContinuousResizeTransactionCreatesOneUndoStep() {
        let store = SceneStore()
        let object = store.proposedScene.objects[0]
        let originalSize = object.size
        let originalPosition = object.position

        store.beginHistoryTransaction("Resize object")
        XCTAssertTrue(store.resizeObject(id: object.id, to: [9, 7, 8]))
        XCTAssertTrue(
            store.resizeObject(
                id: object.id,
                to: [10, 8, 9],
                position: [object.position.x + 0.5, object.position.y, object.position.z]
            )
        )
        store.endHistoryTransaction()

        XCTAssertTrue(store.undo())
        XCTAssertEqual(store.object(with: object.id)?.size, originalSize)
        XCTAssertEqual(store.object(with: object.id)?.position, originalPosition)
        XCTAssertFalse(store.canUndo)
    }

    func testResizeRejectsNonPositiveDimensions() {
        let store = SceneStore()
        let object = store.proposedScene.objects[0]
        let original = store.proposedScene

        XCTAssertFalse(store.resizeObject(id: object.id, to: [0, 4, 4]))
        XCTAssertEqual(store.proposedScene, original)
        XCTAssertFalse(store.canUndo)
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
