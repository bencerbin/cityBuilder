import XCTest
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

    func testApartmentBlockCatalogItemKeepsItsImportedAssetIdentity() {
        let sceneStore = SceneStore()
        let placementStore = PlacementStore(sceneStore: sceneStore)

        placementStore.beginPlacement(for: "building.apartment.block", at: [2, 7, 3])
        let objectID = placementStore.commitPlacement()

        XCTAssertEqual(sceneStore.object(with: objectID!)?.kind, .apartmentBlock)
        XCTAssertEqual(sceneStore.object(with: objectID!)?.assetID, "building.apartment.block")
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
