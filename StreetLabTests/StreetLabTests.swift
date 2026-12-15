import XCTest
import RealityKit
import CoreGraphics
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

    func testCrossSectionOrderIsVehicleBikeParkingSidewalkFromCenter() {
        let layout = StreetLayout(
            length: 28,
            negativeX: StreetSideLayout(
                vehicleLaneWidth: 3,
                bikeLaneWidth: 1.5,
                parkingWidth: 2,
                sidewalkWidth: 3
            ),
            positiveX: StreetSideLayout(
                vehicleLaneWidth: 2.8,
                bikeLaneWidth: 1.8,
                parkingWidth: 2.4,
                sidewalkWidth: 2.5
            )
        )

        let negativeKinds = layout.segments
            .filter { $0.side == .negativeX }
            .map(\.kind)
        let positiveKinds = layout.segments
            .filter { $0.side == .positiveX }
            .map(\.kind)

        XCTAssertEqual(
            negativeKinds,
            [.vehicleLane, .bikeLane, .parking, .sidewalk]
        )
        XCTAssertEqual(
            positiveKinds,
            [.vehicleLane, .bikeLane, .parking, .sidewalk]
        )
    }

    func testCrossSectionSupportsDifferentWidthsOnEachSide() {
        let layout = StreetLayout(
            length: 28,
            negativeX: StreetSideLayout(
                vehicleLaneWidth: 3,
                bikeLaneWidth: 1,
                parkingWidth: 2,
                sidewalkWidth: 3
            ),
            positiveX: StreetSideLayout(
                vehicleLaneWidth: 2,
                bikeLaneWidth: 0,
                parkingWidth: 1.5,
                sidewalkWidth: 2
            )
        )

        XCTAssertEqual(layout.negativeX.totalWidth, 9, accuracy: 0.0001)
        XCTAssertEqual(layout.positiveX.totalWidth, 5.5, accuracy: 0.0001)
        XCTAssertEqual(layout.totalWidth, 14.5, accuracy: 0.0001)
        XCTAssertEqual(
            layout.segments.filter { $0.side == .positiveX }.count,
            3
        )
        XCTAssertTrue(layout.contains([-8.9, 0, 0]))
        XCTAssertTrue(layout.contains([5.4, 0, 0]))
        XCTAssertFalse(layout.contains([5.6, 0, 0]))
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

    @MainActor
    func testSceneStorePublishesSiteSceneWithoutChangingLegacyPayload() {
        let store = SceneStore(scene: UrbanScene.demo)

        XCTAssertEqual(store.proposedScene.urbanScene, UrbanScene.demo)
        XCTAssertEqual(store.originalScene.urbanScene, UrbanScene.demo)

        let object = store.proposedScene.objects[0]
        store.moveObject(id: object.id, to: [1, 2, 3])

        XCTAssertEqual(store.proposedScene.objects[0].position, [1, 2, 3])
        XCTAssertEqual(store.originalScene.objects[0].position, object.position)
    }

    @MainActor
    func testSiteMetadataSurvivesObjectHistory() {
        let site = SiteScene(
            id: UUID(),
            name: "Metadata Site",
            boundary: PlanPolygon(points: [[0, 0], [10, 0], [10, 10], [0, 10]]),
            roads: [RoadSegment(position: [4, 5], rotation: .pi / 2)],
            terrain: TerrainModel(
                elevationPoints: [ElevationPoint(position: [2, 3], height: 1.5)]
            ),
            urbanScene: .demo
        )
        let store = SceneStore(siteScene: site)
        let object = store.proposedScene.objects[0]

        store.moveObject(id: object.id, to: [2, 3, 4])
        XCTAssertTrue(store.undo())

        XCTAssertEqual(store.proposedScene.boundary, site.boundary)
        XCTAssertEqual(store.proposedScene.roads, site.roads)
        XCTAssertEqual(store.proposedScene.terrain, site.terrain)
        XCTAssertEqual(store.proposedScene.objects, site.objects)
    }
}

final class SiteSceneHistoryTests: XCTestCase {
    func testHistoryCapStoresAndReturnsSiteSceneValues() {
        let history = SceneHistory(maximumDepth: 2)
        let first = SiteScene(id: UUID(), name: "First")
        var second = first
        second.name = "Second"
        var third = second
        third.name = "Third"
        var fourth = third
        fourth.name = "Fourth"

        history.record(label: "First edit", before: first, after: second)
        history.record(label: "Second edit", before: second, after: third)
        history.record(label: "Third edit", before: third, after: fourth)

        XCTAssertEqual(history.undoStack.count, 2)
        XCTAssertEqual(history.undo()?.name, "Third")
        XCTAssertEqual(history.undo()?.name, "Second")
        XCTAssertNil(history.undo())
        XCTAssertEqual(history.redo()?.name, "Third")
    }
}

final class RoadPlanGeometryTests: XCTestCase {
    func testEmbeddingSeedsRoadFromLegacyStreet() {
        let legacyScene = UrbanScene.demo
        let site = legacyScene.embeddedAsSiteScene()

        XCTAssertEqual(site.roads.count, 1)
        XCTAssertEqual(site.roads[0].position, .zero)
        XCTAssertEqual(site.roads[0].rotation, 0)
        XCTAssertEqual(site.roads[0].length, legacyScene.street.length)
        XCTAssertEqual(site.roads[0].crossSection, legacyScene.street)

        // The compatibility payload remains unchanged while site-level road
        // data is introduced.
        XCTAssertEqual(site.urbanScene, legacyScene)
    }

    func testCanonicalRoadIsTheStreetCompatibilityProjection() {
        let original = UrbanScene.demo
        let canonicalRoad = RoadSegment(
            length: 40,
            crossSection: StreetLayout(
                length: 40,
                negativeX: StreetSideLayout(
                    vehicleLaneWidth: 2,
                    bikeLaneWidth: 1,
                    parkingWidth: 0,
                    sidewalkWidth: 4
                ),
                positiveX: StreetSideLayout(
                    vehicleLaneWidth: 2,
                    bikeLaneWidth: 2,
                    parkingWidth: 1,
                    sidewalkWidth: 3
                )
            )
        )
        let site = SiteScene(roads: [canonicalRoad], urbanScene: original)

        XCTAssertEqual(site.street, canonicalRoad.crossSection)
        XCTAssertEqual(site.urbanSceneProjection.street, canonicalRoad.crossSection)
        XCTAssertEqual(site.extractingUrbanScene().street, canonicalRoad.crossSection)
    }

    func testCanonicalRoadLengthOverridesLegacyCrossSectionLength() {
        let road = RoadSegment(
            length: 10,
            crossSection: StreetLayout(
                length: 28,
                vehicleLaneWidth: 3.2,
                parkingWidth: 2.4,
                bikeLaneWidth: 1.8,
                sidewalkWidth: 3.0
            )
        )
        let site = SiteScene(roads: [road], urbanScene: .demo)

        XCTAssertEqual(site.street.length, 10)
    }

    func testRoadGeometryCreatesOneStripForEachCrossSectionPart() {
        let road = RoadSegment(crossSection: StreetLayout(
            length: 20,
            vehicleLaneWidth: 3,
            parkingWidth: 2,
            bikeLaneWidth: 1,
            sidewalkWidth: 2
        ))

        let geometry = RoadPlanGeometry.make(from: road)

        XCTAssertEqual(geometry.strips.count, 8)
        XCTAssertEqual(
            geometry.totalStripWidth,
            road.crossSection.totalWidth,
            accuracy: 0.0001
        )
        XCTAssertEqual(geometry.strips[0].kind, .vehicleLane)
        XCTAssertEqual(geometry.strips[0].side, .negativeX)
        XCTAssertEqual(geometry.strips[4].kind, .vehicleLane)
        XCTAssertEqual(geometry.strips[4].side, .positiveX)
    }

    func testRoadGeometryIsCenteredOnRoadPosition() {
        let road = RoadSegment(
            position: [10, -4],
            length: 20,
            crossSection: StreetLayout(
                length: 20,
                vehicleLaneWidth: 3,
                parkingWidth: 2,
                bikeLaneWidth: 1,
                sidewalkWidth: 2
            )
        )

        let geometry = RoadPlanGeometry.make(from: road)
        let polygonCenter = geometry.outerPolygon.reduce(.zero, +) / 4

        XCTAssertEqual(polygonCenter.x, road.position.x, accuracy: 0.0001)
        XCTAssertEqual(polygonCenter.y, road.position.y, accuracy: 0.0001)
        XCTAssertEqual(geometry.centerline[0], [10, -14])
        XCTAssertEqual(geometry.centerline[1], [10, 6])
    }

    func testRoadRotationRotatesLengthAlongPlanXAxis() {
        let road = RoadSegment(
            position: [3, 7],
            rotation: .pi / 2,
            length: 12
        )

        let geometry = RoadPlanGeometry.make(from: road)
        let direction = geometry.centerline[1] - geometry.centerline[0]

        XCTAssertEqual(direction.x, 12, accuracy: 0.0001)
        XCTAssertEqual(direction.y, 0, accuracy: 0.0001)
    }

    func testAsymmetricRoadGeometryUsesSideSpecificExtents() {
        let road = RoadSegment(
            crossSection: StreetLayout(
                length: 20,
                negativeX: StreetSideLayout(
                    vehicleLaneWidth: 3,
                    bikeLaneWidth: 1,
                    parkingWidth: 2,
                    sidewalkWidth: 3
                ),
                positiveX: StreetSideLayout(
                    vehicleLaneWidth: 2,
                    bikeLaneWidth: 0,
                    parkingWidth: 1.5,
                    sidewalkWidth: 2
                )
            )
        )

        let geometry = RoadPlanGeometry.make(from: road)

        XCTAssertEqual(geometry.outerPolygon[0].x, -9, accuracy: 0.0001)
        XCTAssertEqual(geometry.outerPolygon[1].x, 5.5, accuracy: 0.0001)
        XCTAssertEqual(
            geometry.strips.filter { $0.side == .positiveX }.count,
            3
        )
    }
}

final class PlanViewportTests: XCTestCase {
    private let bounds = PlanBounds(
        minX: -10,
        maxX: 10,
        minZ: -20,
        maxZ: 20
    )

    func testWorldScreenWorldRoundTripPreservesCoordinates() {
        let visibleBounds = SitePlanViewport(bounds: bounds)
        let viewport = PlanViewport(
            visibleBounds: visibleBounds,
            canvasSize: CGSize(width: 800, height: 600),
            padding: 20
        )
        let worldPoint: SIMD2<Float> = [2.5, -7]

        let screenPoint = viewport.screenPoint(for: worldPoint)
        let roundTrip = viewport.worldPoint(from: screenPoint)

        XCTAssertEqual(roundTrip.x, worldPoint.x, accuracy: 0.0001)
        XCTAssertEqual(roundTrip.y, worldPoint.y, accuracy: 0.0001)
        XCTAssertEqual(viewport.visibleBounds, visibleBounds)
    }

    func testWorldBoundsMapToFittedPlanEdges() {
        let viewport = PlanViewport(
            visibleBounds: SitePlanViewport(bounds: bounds),
            canvasSize: CGSize(width: 800, height: 600),
            padding: 20
        )

        let topLeft = viewport.screenPoint(for: [bounds.minX, bounds.maxZ])
        let bottomRight = viewport.screenPoint(for: [bounds.maxX, bounds.minZ])

        // The site is taller than the canvas is wide, so aspect-preserving
        // fitting leaves centered horizontal letterboxing.
        XCTAssertEqual(topLeft.x, 260, accuracy: 0.0001)
        XCTAssertEqual(topLeft.y, 20, accuracy: 0.0001)
        XCTAssertEqual(bottomRight.x, 540, accuracy: 0.0001)
        XCTAssertEqual(bottomRight.y, 580, accuracy: 0.0001)
    }

    func testViewportUsesSameScaleOnBothPlanAxes() {
        let viewport = PlanViewport(
            visibleBounds: SitePlanViewport(bounds: bounds),
            canvasSize: CGSize(width: 800, height: 600),
            padding: 20
        )

        let xDistance = viewport.screenPoint(for: [1, 0]).x
            - viewport.screenPoint(for: [0, 0]).x
        let zDistance = viewport.screenPoint(for: [0, 1]).y
            - viewport.screenPoint(for: [0, 0]).y

        XCTAssertEqual(abs(xDistance), abs(zDistance), accuracy: 0.0001)
    }

    func testDegenerateViewportStillProducesFiniteCoordinates() {
        let viewport = PlanViewport(
            visibleBounds: SitePlanViewport(
                bounds: PlanBounds(minX: 0, maxX: 0, minZ: 0, maxZ: 0)
            ),
            canvasSize: .zero,
            padding: 0
        )

        let screenPoint = viewport.screenPoint(for: [0, 0])
        let worldPoint = viewport.worldPoint(from: screenPoint)

        XCTAssertTrue(screenPoint.x.isFinite)
        XCTAssertTrue(screenPoint.y.isFinite)
        XCTAssertTrue(worldPoint.x.isFinite)
        XCTAssertTrue(worldPoint.y.isFinite)
    }

    func testExplicitViewportBoundsPreserveWorldScreenWorldRoundTrip() {
        let viewport = PlanViewport(
            visibleBounds: SitePlanViewport(
                bounds: PlanBounds(
                    minX: -4,
                    maxX: 6,
                    minZ: -8,
                    maxZ: 12
                )
            ),
            canvasSize: CGSize(width: 800, height: 600),
            padding: 20
        )
        let worldPoint: SIMD2<Float> = [2.5, -7]

        let roundTrip = viewport.worldPoint(
            from: viewport.screenPoint(for: worldPoint)
        )

        XCTAssertEqual(roundTrip.x, worldPoint.x, accuracy: 0.0001)
        XCTAssertEqual(roundTrip.y, worldPoint.y, accuracy: 0.0001)
        XCTAssertEqual(viewport.bounds, PlanBounds(minX: -4, maxX: 6, minZ: -8, maxZ: 12))
    }
}

final class SitePlanViewportTests: XCTestCase {
    func testCenterAndSizeInitializerProducesExpectedBounds() {
        let viewport = SitePlanViewport(
            center: [4, -3],
            size: [8, 10]
        )

        XCTAssertEqual(
            viewport.bounds,
            PlanBounds(minX: 0, maxX: 8, minZ: -8, maxZ: 2)
        )
        XCTAssertEqual(viewport.center, [4, -3])
        XCTAssertEqual(viewport.size, [8, 10])
    }

    func testTranslationPreservesViewportSize() {
        let viewport = SitePlanViewport(
            center: [4, -3],
            size: [8, 10]
        )

        let translated = viewport.translated(by: [3, 5])

        XCTAssertEqual(translated.center, [7, 2])
        XCTAssertEqual(translated.size, viewport.size)
    }

    func testClampingMovesViewportWithoutChangingSizeWhenItFits() {
        let viewport = SitePlanViewport(
            center: [20, -20],
            size: [4, 6]
        )
        let limits = PlanBounds(minX: -10, maxX: 10, minZ: -8, maxZ: 8)

        let clamped = viewport.clamped(to: limits)

        XCTAssertEqual(clamped.center, [8, -5])
        XCTAssertEqual(clamped.size, [4, 6])
    }

    func testNonFiniteViewportIsMarkedInvalid() {
        let viewport = SitePlanViewport(
            bounds: PlanBounds(
                minX: -.infinity,
                maxX: 10,
                minZ: -10,
                maxZ: 10
            )
        )

        XCTAssertFalse(viewport.areFinite)
    }
}

@MainActor
final class SitePresentationStateTests: XCTestCase {
    func testPresentationStateOwnsExplicitPlanViewport() {
        let store = SitePresentationStore()

        XCTAssertEqual(
            store.state.planViewport,
            SitePlanViewport()
        )
    }

    func testPresentationModeIsExplicitAndIndependentOfSceneGeometry() {
        let store = SitePresentationStore()
        let sceneStore = SceneStore()
        let originalScene = sceneStore.proposedScene

        XCTAssertEqual(store.state.presentationMode, .tabletop)
        store.setPresentationMode(.immersive)

        XCTAssertEqual(store.state.presentationMode, .immersive)
        XCTAssertEqual(sceneStore.proposedScene, originalScene)
    }

    func testPlanViewportChangesWithoutChangingSceneGeometry() {
        let store = SitePresentationStore()
        let sceneStore = SceneStore()
        let originalScene = sceneStore.proposedScene
        let viewport = SitePlanViewport(
            center: [4, -3],
            size: [8, 10]
        )

        store.setPlanViewport(viewport)

        XCTAssertEqual(store.state.planViewport, viewport)
        XCTAssertEqual(sceneStore.proposedScene, originalScene)
    }

    func testViewportOutsideLimitsIsClamped() {
        let store = SitePresentationStore()
        let limits = PlanBounds(minX: -10, maxX: 10, minZ: -8, maxZ: 8)

        store.setPlanViewport(
            SitePlanViewport(center: [20, -20], size: [4, 4]),
            limits: limits
        )

        XCTAssertEqual(
            store.state.planViewport.center,
            [8, -6]
        )
    }

    func testNonFiniteViewportUpdateIsIgnored() {
        let store = SitePresentationStore()
        let initial = store.state.planViewport
        let invalid = SitePlanViewport(
            bounds: PlanBounds(
                minX: .nan,
                maxX: 10,
                minZ: -10,
                maxZ: 10
            )
        )

        store.setPlanViewport(invalid)

        XCTAssertEqual(store.state.planViewport, initial)
    }
}

final class ImmersiveFramingSolverTests: XCTestCase {
    private let baseTransform = SceneBaseTransform(
        position: [0, 0.75, -1.6],
        scale: 0.10
    )

    func testImmersiveModePreservesBaseScaleAndTranslatesTowardViewportFocus() {
        let viewport = SitePlanViewport(
            center: [4, -3],
            size: [18, 18]
        )

        let framing = ImmersiveFramingSolver.resolve(
            viewport: viewport,
            mode: .immersive,
            baseTransform: baseTransform
        )

        XCTAssertEqual(framing.focus, [4, -3])
        XCTAssertEqual(framing.scaleMultiplier, 1, accuracy: 0.0001)
        XCTAssertEqual(framing.rootScale, 0.1, accuracy: 0.0001)
        XCTAssertEqual(framing.rootPosition, [-0.4, 0.75, -1.3])
    }

    func testTabletopModeScalesFromReferenceViewportSize() {
        let viewport = SitePlanViewport(
            center: .zero,
            size: [18, 18]
        )

        let framing = ImmersiveFramingSolver.resolve(
            viewport: viewport,
            mode: .tabletop,
            baseTransform: baseTransform,
            referenceViewportSize: [36, 36]
        )

        XCTAssertEqual(framing.scaleMultiplier, 2, accuracy: 0.0001)
        XCTAssertEqual(framing.rootScale, 0.2, accuracy: 0.0001)
        XCTAssertEqual(framing.rootPosition, baseTransform.position)
    }

    func testViewportSizeDoesNotAffectImmersiveModeScale() {
        let smallViewport = SitePlanViewport(center: .zero, size: [8, 8])
        let largeViewport = SitePlanViewport(center: .zero, size: [32, 32])

        let smallFraming = ImmersiveFramingSolver.resolve(
            viewport: smallViewport,
            mode: .immersive,
            baseTransform: baseTransform
        )
        let largeFraming = ImmersiveFramingSolver.resolve(
            viewport: largeViewport,
            mode: .immersive,
            baseTransform: baseTransform
        )

        XCTAssertEqual(smallFraming.rootScale, largeFraming.rootScale)
        XCTAssertEqual(smallFraming.scaleMultiplier, 1)
        XCTAssertEqual(largeFraming.scaleMultiplier, 1)
    }

    func testTabletopScaleIsClampedToConfiguredRange() {
        let viewport = SitePlanViewport(center: .zero, size: [1, 1])

        let framing = ImmersiveFramingSolver.resolve(
            viewport: viewport,
            mode: .tabletop,
            baseTransform: baseTransform,
            referenceViewportSize: [36, 36],
            minimumScaleMultiplier: 0.5,
            maximumScaleMultiplier: 3
        )

        XCTAssertEqual(framing.scaleMultiplier, 3, accuracy: 0.0001)
        XCTAssertEqual(framing.rootScale, 0.3, accuracy: 0.0001)
    }

    func testResolutionIsAbsoluteAndIdempotent() {
        let viewport = SitePlanViewport(
            center: [2, 5],
            size: [18, 12]
        )

        let first = ImmersiveFramingSolver.resolve(
            viewport: viewport,
            mode: .tabletop,
            baseTransform: baseTransform
        )
        let second = ImmersiveFramingSolver.resolve(
            viewport: viewport,
            mode: .tabletop,
            baseTransform: baseTransform
        )

        XCTAssertEqual(first, second)
    }
}

final class SiteViewportResizeSolverTests: XCTestCase {
    private let viewport = SitePlanViewport(
        bounds: PlanBounds(minX: -10, maxX: 10, minZ: -8, maxZ: 8)
    )

    func testRightEdgeResizeChangesOnlyWidth() {
        let result = SiteViewportResizeSolver.resolve(
            viewport: viewport,
            handle: .right,
            currentPoint: [4, 100]
        )

        XCTAssertEqual(result.viewport.bounds.maxX, 4, accuracy: 0.0001)
        XCTAssertEqual(result.viewport.bounds.minX, -10, accuracy: 0.0001)
        XCTAssertEqual(result.viewport.bounds.minZ, -8, accuracy: 0.0001)
        XCTAssertEqual(result.viewport.bounds.maxZ, 8, accuracy: 0.0001)
    }

    func testBottomEdgeResizeChangesOnlyDepth() {
        let result = SiteViewportResizeSolver.resolve(
            viewport: viewport,
            handle: .bottom,
            currentPoint: [100, -3]
        )

        XCTAssertEqual(result.viewport.bounds.minZ, -3, accuracy: 0.0001)
        XCTAssertEqual(result.viewport.bounds.maxZ, 8, accuracy: 0.0001)
        XCTAssertEqual(result.viewport.bounds.minX, -10, accuracy: 0.0001)
        XCTAssertEqual(result.viewport.bounds.maxX, 10, accuracy: 0.0001)
    }

    func testCornerResizeChangesBothDimensions() {
        let result = SiteViewportResizeSolver.resolve(
            viewport: viewport,
            handle: .bottomRight,
            currentPoint: [4, -3]
        )

        XCTAssertEqual(result.viewport.bounds.maxX, 4, accuracy: 0.0001)
        XCTAssertEqual(result.viewport.bounds.minZ, -3, accuracy: 0.0001)
        XCTAssertEqual(result.viewport.bounds.minX, -10, accuracy: 0.0001)
        XCTAssertEqual(result.viewport.bounds.maxZ, 8, accuracy: 0.0001)
    }

    func testAllEdgeAndCornerHandlesMoveOnlyTheirSelectedEdges() {
        let cases: [(SiteViewportHandle, SIMD2<Float>, PlanBounds)] = [
            (.left, [-4, 100], PlanBounds(minX: -4, maxX: 10, minZ: -8, maxZ: 8)),
            (.top, [100, 3], PlanBounds(minX: -10, maxX: 10, minZ: -8, maxZ: 3)),
            (.topLeft, [-4, 3], PlanBounds(minX: -4, maxX: 10, minZ: -8, maxZ: 3)),
            (.topRight, [4, 3], PlanBounds(minX: -10, maxX: 4, minZ: -8, maxZ: 3)),
            (.bottomLeft, [-4, -3], PlanBounds(minX: -4, maxX: 10, minZ: -3, maxZ: 8))
        ]

        for (handle, point, expectedBounds) in cases {
            let result = SiteViewportResizeSolver.resolve(
                viewport: viewport,
                handle: handle,
                currentPoint: point
            )

            XCTAssertEqual(result.viewport.bounds, expectedBounds)
        }
    }

    func testMinimumViewportSizeIsEnforced() {
        let result = SiteViewportResizeSolver.resolve(
            viewport: viewport,
            handle: .bottomRight,
            currentPoint: [-100, 100],
            minimumSize: [3, 4]
        )

        XCTAssertEqual(result.viewport.size, [3, 4])
    }

    func testViewportIsClampedToSiteLimits() {
        let limits = PlanBounds(minX: -5, maxX: 5, minZ: -4, maxZ: 4)
        let result = SiteViewportResizeSolver.resolve(
            viewport: viewport,
            handle: .bottomRight,
            currentPoint: [100, -100],
            limits: limits
        )

        XCTAssertEqual(result.viewport.bounds, limits)
    }

    func testNonFiniteResizePointReturnsOriginalViewport() {
        let result = SiteViewportResizeSolver.resolve(
            viewport: viewport,
            handle: .bottomRight,
            currentPoint: [.nan, 4]
        )

        XCTAssertEqual(result.viewport, viewport)
    }
}

final class SiteMiniMapGeometryTests: XCTestCase {
    private let minimapSize = CGSize(width: 190, height: 145)

    func testViewportRectangleShrinksWhenViewportBoundsShrink() {
        let site = UrbanScene.demo.embeddedAsSiteScene()
        let projection = SitePlanProjection.make(from: site)

        let normal = SiteMiniMapGeometry(
            projection: projection,
            viewport: SitePlanViewport(bounds: projection.bounds),
            minimapSize: minimapSize
        )
        let zoomed = SiteMiniMapGeometry(
            projection: projection,
            viewport: SitePlanViewport(
                center: projection.bounds.center,
                size: [18, 18]
            ),
            minimapSize: minimapSize
        )

        XCTAssertLessThan(
            zoomed.viewportRect.width,
            normal.viewportRect.width
        )
        XCTAssertLessThan(
            zoomed.viewportRect.height,
            normal.viewportRect.height
        )
    }

    func testMapViewportStaysFixedWhilePlanViewportChanges() {
        let site = UrbanScene.demo.embeddedAsSiteScene()
        let projection = SitePlanProjection.make(from: site)

        let normal = SiteMiniMapGeometry(
            projection: projection,
            viewport: SitePlanViewport(bounds: projection.bounds),
            minimapSize: minimapSize
        )
        let zoomed = SiteMiniMapGeometry(
            projection: projection,
            viewport: SitePlanViewport(
                center: projection.bounds.center,
                size: [18, 18]
            ),
            minimapSize: minimapSize
        )

        XCTAssertEqual(normal.mapViewport, zoomed.mapViewport)

        let boundaryPoint = projection.boundary[0]
        XCTAssertEqual(
            normal.mapViewport.screenPoint(for: boundaryPoint),
            zoomed.mapViewport.screenPoint(for: boundaryPoint)
        )
    }

    func testResizeHandleHitAreaContainsHandleCenter() {
        let site = UrbanScene.demo.embeddedAsSiteScene()
        let projection = SitePlanProjection.make(from: site)
        let geometry = SiteMiniMapGeometry(
            projection: projection,
            viewport: SitePlanViewport(bounds: projection.bounds),
            minimapSize: minimapSize
        )

        XCTAssertTrue(
            geometry.containsResizeHandle(
                CGPoint(
                    x: geometry.resizeHandleRect.midX,
                    y: geometry.resizeHandleRect.midY
                )
            )
        )
    }

    func testEveryVisibleEdgeAndCornerHandleCanBeHit() {
        let site = UrbanScene.demo.embeddedAsSiteScene()
        let projection = SitePlanProjection.make(from: site)
        let geometry = SiteMiniMapGeometry(
            projection: projection,
            viewport: SitePlanViewport(
                center: projection.bounds.center,
                size: [18, 18]
            ),
            minimapSize: minimapSize
        )

        for handle in SiteViewportHandle.allCases {
            let rect = geometry.handleRect(for: handle)
            let center = CGPoint(x: rect.midX, y: rect.midY)

            XCTAssertEqual(
                geometry.resizeHandle(at: center),
                handle,
                "Expected a hit for \(handle)"
            )
        }
    }

    func testViewportInteriorIsMovableButOverviewBackgroundIsNot() {
        let site = UrbanScene.demo.embeddedAsSiteScene()
        let projection = SitePlanProjection.make(from: site)
        let geometry = SiteMiniMapGeometry(
            projection: projection,
            viewport: SitePlanViewport(
                center: projection.bounds.center,
                size: [18, 18]
            ),
            minimapSize: minimapSize
        )

        XCTAssertTrue(
            geometry.containsViewport(
                CGPoint(x: geometry.viewportRect.midX, y: geometry.viewportRect.midY)
            )
        )
        XCTAssertFalse(geometry.containsViewport(CGPoint(x: 12, y: 12)))
    }

    func testMinimapViewportUsesTheSameWorldCoordinatesAsMainViewport() {
        let site = UrbanScene.demo.embeddedAsSiteScene()
        let projection = SitePlanProjection.make(from: site)
        let viewport = SitePlanViewport(
            center: projection.bounds.center,
            size: [18, 18]
        )
        let geometry = SiteMiniMapGeometry(
            projection: projection,
            viewport: viewport,
            minimapSize: minimapSize
        )

        let mappedAnchor = geometry.mapViewport.screenPoint(
            for: geometry.resizeAnchor
        )
        let mappedHandle = geometry.mapViewport.screenPoint(
            for: geometry.initialHandle
        )

        XCTAssertEqual(mappedAnchor.x, geometry.viewportRect.minX, accuracy: 0.001)
        XCTAssertEqual(mappedAnchor.y, geometry.viewportRect.minY, accuracy: 0.001)
        XCTAssertEqual(mappedHandle.x, geometry.viewportRect.maxX, accuracy: 0.001)
        XCTAssertEqual(mappedHandle.y, geometry.viewportRect.maxY, accuracy: 0.001)
    }
}

@MainActor
final class SiteMiniMapIntegrationTests: XCTestCase {
    func testMinimapResizeUsesSharedViewportWithoutMutatingCanonicalSite() {
        let sceneStore = SceneStore()
        let presentationStore = SitePresentationStore()
        let originalSite = sceneStore.proposedScene
        let projection = SitePlanProjection.make(from: originalSite)

        let initialGeometry = SiteMiniMapGeometry(
            projection: projection,
            viewport: presentationStore.state.planViewport,
            minimapSize: CGSize(width: 190, height: 145)
        )
        let initialWidth = initialGeometry.viewportRect.width

        let resizedViewport = SiteViewportResizeSolver.resolve(
            viewport: presentationStore.state.planViewport,
            handle: .bottomRight,
            currentPoint: [8, -8],
            limits: projection.bounds
        ).viewport
        presentationStore.setPlanViewport(
            resizedViewport,
            limits: projection.bounds
        )

        let updatedGeometry = SiteMiniMapGeometry(
            projection: projection,
            viewport: presentationStore.state.planViewport,
            minimapSize: CGSize(width: 190, height: 145)
        )

        XCTAssertEqual(
            presentationStore.state.planViewport.bounds.maxX,
            8,
            accuracy: 0.0001
        )
        XCTAssertLessThan(updatedGeometry.viewportRect.width, initialWidth)
        XCTAssertEqual(sceneStore.proposedScene, originalSite)
        XCTAssertFalse(sceneStore.canUndo)

        let frame = SitePlanFrame(
            site: originalSite,
            viewport: presentationStore.state.planViewport,
            canvasSize: CGSize(width: 800, height: 420)
        )
        XCTAssertEqual(
            frame.viewport.visibleBounds,
            presentationStore.state.planViewport
        )
    }

    func testMovingViewportUpdatesPlanFrameWithoutMutatingCanonicalSite() {
        let sceneStore = SceneStore()
        let presentationStore = SitePresentationStore(
            state: SitePresentationState(
                planViewport: SitePlanViewport(
                    center: [0, 0],
                    size: [12, 12]
                )
            )
        )
        let originalSite = sceneStore.proposedScene
        let projection = SitePlanProjection.make(from: originalSite)
        let initialViewport = presentationStore.state.planViewport

        let movedViewport = initialViewport
            .translated(by: [4, -3])
            .clamped(to: projection.bounds)
        presentationStore.setPlanViewport(
            movedViewport,
            limits: projection.bounds
        )

        let frame = SitePlanFrame(
            site: originalSite,
            viewport: presentationStore.state.planViewport,
            canvasSize: CGSize(width: 800, height: 420)
        )

        XCTAssertEqual(
            presentationStore.state.planViewport.center,
            [4, -3]
        )
        XCTAssertEqual(frame.viewport.visibleBounds, movedViewport)
        XCTAssertEqual(sceneStore.proposedScene, originalSite)
        XCTAssertFalse(sceneStore.canUndo)
    }

    func testSharedViewportProducesTabletopFramingWithoutMutatingCanonicalSite() {
        let sceneStore = SceneStore()
        let presentationStore = SitePresentationStore(
            state: SitePresentationState(
                planViewport: SitePlanViewport(
                    center: [4, -3],
                    size: [18, 18]
                ),
                presentationMode: .tabletop
            )
        )
        let originalSite = sceneStore.proposedScene

        let framing = ImmersiveFramingSolver.resolve(
            viewport: presentationStore.state.planViewport,
            mode: presentationStore.state.presentationMode,
            baseTransform: .default,
            referenceViewportSize: [36, 36]
        )

        XCTAssertEqual(framing.scaleMultiplier, 2, accuracy: 0.0001)
        XCTAssertEqual(framing.rootPosition, [-0.8, 0.75, -1.0])
        XCTAssertEqual(sceneStore.proposedScene, originalSite)
        XCTAssertFalse(sceneStore.canUndo)
    }

    func testSharedViewportKeepsImmersiveScaleWhileChangingFocus() {
        let sceneStore = SceneStore()
        let initialViewport = SitePlanViewport(
            center: [0, 0],
            size: [12, 12]
        )
        let movedViewport = SitePlanViewport(
            center: [6, -4],
            size: [4, 4]
        )
        let presentationStore = SitePresentationStore(
            state: SitePresentationState(
                planViewport: movedViewport,
                presentationMode: .immersive
            )
        )
        let originalSite = sceneStore.proposedScene

        let initialFraming = ImmersiveFramingSolver.resolve(
            viewport: initialViewport,
            mode: .immersive
        )
        let movedFraming = ImmersiveFramingSolver.resolve(
            viewport: presentationStore.state.planViewport,
            mode: presentationStore.state.presentationMode
        )

        XCTAssertEqual(movedFraming.rootScale, initialFraming.rootScale)
        XCTAssertNotEqual(movedFraming.rootPosition, initialFraming.rootPosition)
        XCTAssertEqual(sceneStore.proposedScene, originalSite)
        XCTAssertFalse(sceneStore.canUndo)
    }
}

@MainActor
final class ScenePresentationIntegrationTests: XCTestCase {
    func testTabletopViewportFlowsFromStoreThroughSolverIntoRealityKitRoot() {
        let presentationStore = SitePresentationStore(
            state: SitePresentationState(
                planViewport: SitePlanViewport(
                    center: [4, -3],
                    size: [18, 18]
                ),
                presentationMode: .tabletop
            )
        )
        let root = Entity()
        let framing = ImmersiveFramingSolver.resolve(
            viewport: presentationStore.state.planViewport,
            mode: presentationStore.state.presentationMode,
            baseTransform: .default,
            referenceViewportSize: [36, 36]
        )

        ScenePresentationApplier.apply(framing, to: root)

        XCTAssertEqual(root.position, framing.rootPosition)
        XCTAssertEqual(root.scale, SIMD3(repeating: framing.rootScale))
        XCTAssertEqual(root.position, [-0.8, 0.75, -1.0])
        XCTAssertEqual(root.scale, SIMD3(repeating: 0.2))
    }

    func testImmersiveViewportResizeChangesFocusButPreservesRootScale() {
        let presentationStore = SitePresentationStore(
            state: SitePresentationState(
                planViewport: SitePlanViewport(
                    center: [6, -4],
                    size: [4, 4]
                ),
                presentationMode: .immersive
            )
        )
        let root = Entity()
        let initialFraming = ImmersiveFramingSolver.resolve(
            viewport: SitePlanViewport(
                center: [0, 0],
                size: [12, 12]
            ),
            mode: .immersive
        )
        let resizedFraming = ImmersiveFramingSolver.resolve(
            viewport: presentationStore.state.planViewport,
            mode: presentationStore.state.presentationMode
        )

        ScenePresentationApplier.apply(initialFraming, to: root)
        ScenePresentationApplier.apply(resizedFraming, to: root)

        XCTAssertEqual(root.position, resizedFraming.rootPosition)
        XCTAssertEqual(root.scale, SIMD3(repeating: initialFraming.rootScale))
        XCTAssertNotEqual(root.position, initialFraming.rootPosition)
    }

    func testRepeatedViewportUpdatesAreAbsoluteNotCumulative() {
        let root = Entity()
        let firstFraming = ImmersiveFramingSolver.resolve(
            viewport: SitePlanViewport(center: [2, 1], size: [18, 18]),
            mode: .tabletop
        )
        let secondFraming = ImmersiveFramingSolver.resolve(
            viewport: SitePlanViewport(center: [-3, 5], size: [9, 9]),
            mode: .tabletop
        )

        ScenePresentationApplier.apply(firstFraming, to: root)
        ScenePresentationApplier.apply(secondFraming, to: root)

        XCTAssertEqual(root.position, secondFraming.rootPosition)
        XCTAssertEqual(root.scale, SIMD3(repeating: secondFraming.rootScale))
    }
}

final class ObjectPlanGeometryTests: XCTestCase {
    func testProjectionPreservesCanonicalIdentityAndMetadata() {
        let objectID = UUID()
        let object = UrbanObject(
            id: objectID,
            kind: .apartmentBlock,
            assetID: "apartment-block-usdz",
            position: [4, 12, -6],
            size: [8, 12, 5],
            rotation: 0.25,
            color: .coolBuilding
        )

        let geometry = ObjectPlanGeometry.make(from: object)

        XCTAssertEqual(geometry.id, objectID)
        XCTAssertEqual(geometry.kind, object.kind)
        XCTAssertEqual(geometry.assetID, object.assetID)
        XCTAssertEqual(geometry.color, object.color)
        XCTAssertEqual(geometry.position, [4, -6])
        XCTAssertEqual(geometry.footprintSize, [8, 5])
        XCTAssertEqual(geometry.height, 12)
        XCTAssertEqual(geometry.rotation, object.rotation)
    }

    func testUnrotatedFootprintIsCenteredOnObjectPosition() {
        let object = UrbanObject(
            kind: .building,
            position: [10, 4, -3],
            size: [8, 6, 4],
            color: .warmBuilding
        )

        let geometry = ObjectPlanGeometry.make(from: object)
        let expected: [SIMD2<Float>] = [
            [6, -5],
            [14, -5],
            [14, -1],
            [6, -1]
        ]

        XCTAssertEqual(geometry.footprint, expected)
        XCTAssertEqual(
            geometry.footprint.reduce(.zero, +) / 4,
            geometry.position
        )
    }

    func testRotatedFootprintUsesSameXZRotationConventionAsRoadGeometry() {
        let object = UrbanObject(
            kind: .building,
            position: [2, 0, 3],
            size: [4, 7, 6],
            rotation: .pi / 2,
            color: .warmBuilding
        )

        let geometry = ObjectPlanGeometry.make(from: object)
        let xValues = geometry.footprint.map(\.x)
        let zValues = geometry.footprint.map(\.y)

        XCTAssertEqual(xValues.min() ?? 0, -1, accuracy: 0.0001)
        XCTAssertEqual(xValues.max() ?? 0, 5, accuracy: 0.0001)
        XCTAssertEqual(zValues.min() ?? 0, 1, accuracy: 0.0001)
        XCTAssertEqual(zValues.max() ?? 0, 5, accuracy: 0.0001)
        XCTAssertEqual(
            geometry.footprint.reduce(.zero, +) / 4,
            geometry.position
        )
    }

    func testAssetIdentityDoesNotChangeCanonicalFootprint() {
        let procedural = UrbanObject(
            kind: .building,
            position: [1, 2, 3],
            size: [6, 10, 4],
            rotation: 0.4,
            color: .warmBuilding
        )
        let imported = UrbanObject(
            id: procedural.id,
            kind: .apartmentBlock,
            assetID: "offset-usdz",
            position: procedural.position,
            size: procedural.size,
            rotation: procedural.rotation,
            color: procedural.color
        )

        XCTAssertEqual(
            ObjectPlanGeometry.make(from: procedural).footprint,
            ObjectPlanGeometry.make(from: imported).footprint
        )
    }
}

final class SitePlanProjectionTests: XCTestCase {
    func testDemoProjectionContainsSeededRoadAndAllCanonicalObjects() {
        let siteID = UUID()
        let site = UrbanScene.demo.embeddedAsSiteScene(
            id: siteID,
            name: "Demo Site"
        )

        let projection = SitePlanProjection.make(from: site)

        XCTAssertEqual(projection.siteID, siteID)
        XCTAssertEqual(projection.name, "Demo Site")
        XCTAssertEqual(projection.roads.count, site.roads.count)
        XCTAssertEqual(projection.objects.map(\.id), site.objects.map(\.id))
        XCTAssertEqual(projection.roads[0].roadID, site.roads[0].id)
        XCTAssertEqual(projection.objects[0], ObjectPlanGeometry.make(from: site.objects[0]))
    }

    func testProjectionUsesExistingRoadAndObjectGeometryBuilders() {
        let object = UrbanObject(
            kind: .building,
            position: [4, 3, 6],
            size: [5, 7, 9],
            rotation: .pi / 4,
            color: .warmBuilding
        )
        let road = RoadSegment(
            position: [-4, -6],
            rotation: .pi / 2,
            length: 18
        )
        let site = SiteScene(
            boundary: PlanPolygon(points: [[-20, -20], [20, -20], [20, 20], [-20, 20]]),
            roads: [road],
            urbanScene: UrbanScene(street: UrbanScene.demo.street, objects: [object])
        )

        let projection = SitePlanProjection.make(from: site)

        XCTAssertEqual(
            projection.roads,
            [RoadPlanGeometry.make(from: road)]
        )
        XCTAssertEqual(
            projection.objects,
            [ObjectPlanGeometry.make(from: object)]
        )
    }

    func testProjectionReadsCanonicalRoadsInsteadOfLegacyStreetLayout() {
        let canonicalRoad = RoadSegment(
            position: [12, -8],
            rotation: .pi / 4,
            length: 11,
            crossSection: StreetLayout(
                length: 11,
                vehicleLaneWidth: 2,
                parkingWidth: 1,
                bikeLaneWidth: 1,
                sidewalkWidth: 2
            )
        )
        let legacyStreet = StreetLayout(
            length: 99,
            vehicleLaneWidth: 8,
            parkingWidth: 7,
            bikeLaneWidth: 6,
            sidewalkWidth: 5
        )
        let site = SiteScene(
            roads: [canonicalRoad],
            urbanScene: UrbanScene(street: legacyStreet, objects: [])
        )

        let projection = SitePlanProjection.make(from: site)

        XCTAssertEqual(projection.roads.count, 1)
        XCTAssertEqual(projection.roads[0], RoadPlanGeometry.make(from: canonicalRoad))
        XCTAssertNotEqual(
            projection.roads[0],
            RoadPlanGeometry.make(
                from: RoadSegment(
                    position: canonicalRoad.position,
                    rotation: canonicalRoad.rotation,
                    length: legacyStreet.length,
                    crossSection: legacyStreet
                )
            )
        )
    }

    func testProjectionBoundsIncludeBoundaryRoadObjectAndTerrain() {
        let site = SiteScene(
            boundary: PlanPolygon(points: [[-2, -1], [2, -1], [2, 1], [-2, 1]]),
            roads: [RoadSegment(position: [20, 30], length: 10)],
            terrain: TerrainModel(
                elevationPoints: [ElevationPoint(position: [100, 80], height: 4)]
            ),
            urbanScene: UrbanScene(
                street: UrbanScene.demo.street,
                objects: [UrbanObject(
                    kind: .building,
                    position: [-40, 0, -50],
                    size: [6, 8, 4],
                    color: .warmBuilding
                )]
            )
        )

        let bounds = SitePlanProjection.make(from: site).bounds

        XCTAssertEqual(bounds.minX, -43, accuracy: 0.0001)
        XCTAssertEqual(bounds.maxX, 100, accuracy: 0.0001)
        XCTAssertEqual(bounds.minZ, -52, accuracy: 0.0001)
        XCTAssertEqual(bounds.maxZ, 80, accuracy: 0.0001)
    }

    func testEmptySiteDoesNotInventRoadGeometry() {
        let site = SiteScene(
            urbanScene: UrbanScene(
                street: UrbanScene.demo.street,
                objects: []
            )
        )

        let projection = SitePlanProjection.make(from: site)

        XCTAssertTrue(projection.boundary.isEmpty)
        XCTAssertTrue(projection.roads.isEmpty)
        XCTAssertTrue(projection.objects.isEmpty)
        XCTAssertEqual(projection.bounds, .defaultBounds)
    }

    @MainActor
    func testProjectionTracksSceneStoreProposedSceneAfterObjectMove() {
        let store = SceneStore(scene: UrbanScene.demo)
        let object = store.proposedScene.objects[0]
        let before = SitePlanProjection.make(from: store.proposedScene)

        store.moveObject(id: object.id, to: [3, object.position.y, 9])

        let after = SitePlanProjection.make(from: store.proposedScene)
        guard let moved = after.objects.first(where: { $0.id == object.id }) else {
            XCTFail("Moved object was not projected")
            return
        }

        XCTAssertNotEqual(before.objects.first { $0.id == object.id }?.position, moved.position)
        XCTAssertEqual(moved.position, [3, 9])
        XCTAssertEqual(after.roads, before.roads)
    }
}

final class SitePlanInteractionGeometryTests: XCTestCase {
    func testFrameSharesProjectionBoundsWithViewport() {
        let site = UrbanScene.demo.embeddedAsSiteScene()
        let frame = SitePlanFrame(
            site: site,
            canvasSize: CGSize(width: 800, height: 600)
        )

        XCTAssertEqual(
            frame.projection,
            SitePlanProjection.make(from: site)
        )
        XCTAssertEqual(frame.viewport.bounds, frame.projection.bounds)
    }

    func testFrameUsesExplicitSharedViewportBounds() {
        let site = UrbanScene.demo.embeddedAsSiteScene()
        let viewport = SitePlanViewport(
            center: [3, -4],
            size: [12, 14]
        )
        let frame = SitePlanFrame(
            site: site,
            viewport: viewport,
            canvasSize: CGSize(width: 800, height: 600)
        )

        XCTAssertEqual(frame.viewport.visibleBounds, viewport)
        XCTAssertEqual(frame.viewport.bounds, viewport.bounds)
    }

    func testHitTesterFindsObjectFromScreenPoint() {
        let object = UrbanObject(
            kind: .building,
            position: [4, 2, -3],
            size: [6, 8, 4],
            color: .warmBuilding
        )
        let site = SiteScene(
            urbanScene: UrbanScene(
                street: UrbanScene.demo.street,
                objects: [object]
            )
        )
        let frame = SitePlanFrame(
            site: site,
            canvasSize: CGSize(width: 800, height: 600)
        )
        let screenPoint = frame.viewport.screenPoint(for: [4, -3])

        XCTAssertEqual(
            PlanHitTester.hitTest(screenPoint: screenPoint, in: frame),
            .object(object.id)
        )
    }

    func testHitTesterFindsRoadFromScreenPoint() {
        let road = RoadSegment(position: [5, -4], length: 18)
        let site = SiteScene(
            roads: [road],
            urbanScene: UrbanScene(
                street: UrbanScene.demo.street,
                objects: []
            )
        )
        let frame = SitePlanFrame(
            site: site,
            canvasSize: CGSize(width: 800, height: 600)
        )
        // The centerline is shared by the two vehicle lanes. Use an interior
        // point on the positive-X lane so the hit result identifies the
        // editable cross-section strip rather than only the containing road.
        let screenPoint = frame.viewport.screenPoint(for: [6, -4])

        XCTAssertEqual(
            PlanHitTester.hitTest(screenPoint: screenPoint, in: frame),
            .roadStrip(road.id, .positiveX, .vehicleLane)
        )
    }

    func testSelectedRoadEndpointProducesResizeHit() {
        let road = RoadSegment(position: [5, -4], length: 18)
        let site = SiteScene(
            roads: [road],
            urbanScene: UrbanScene(street: UrbanScene.demo.street, objects: [])
        )
        let frame = SitePlanFrame(
            site: site,
            canvasSize: CGSize(width: 800, height: 600)
        )
        let positiveEnd = frame.viewport.screenPoint(
            for: RoadPlanGeometry.make(from: road).centerline[1]
        )

        XCTAssertEqual(
            PlanHitTester.hitTest(
                screenPoint: positiveEnd,
                in: frame,
                selection: .road(road.id)
            ),
            .roadEnd(road.id, .positive)
        )
    }

    func testObjectWinsWhenItOverlapsRoadGeometry() {
        let object = UrbanObject(
            kind: .building,
            position: .zero,
            size: [4, 8, 4],
            color: .warmBuilding
        )
        let road = RoadSegment(position: .zero, length: 18)
        let site = SiteScene(
            roads: [road],
            urbanScene: UrbanScene(
                street: UrbanScene.demo.street,
                objects: [object]
            )
        )
        let frame = SitePlanFrame(
            site: site,
            canvasSize: CGSize(width: 800, height: 600)
        )
        let screenPoint = frame.viewport.screenPoint(for: .zero)

        XCTAssertEqual(
            PlanHitTester.hitTest(screenPoint: screenPoint, in: frame),
            .object(object.id)
        )
    }

    func testHitTesterReturnsEmptyForUncoveredPoint() {
        let site = SiteScene(
            urbanScene: UrbanScene(
                street: UrbanScene.demo.street,
                objects: []
            )
        )
        let frame = SitePlanFrame(
            site: site,
            canvasSize: CGSize(width: 800, height: 600)
        )
        let screenPoint = frame.viewport.screenPoint(for: [9, 9])

        XCTAssertEqual(
            PlanHitTester.hitTest(screenPoint: screenPoint, in: frame),
            .empty
        )
    }
}

final class SiteSelectionTests: XCTestCase {
    @MainActor
    func testObjectSelectionRemainsCompatibleWithImmersiveObjectSelection() {
        let store = SceneStore(scene: UrbanScene.demo)
        let objectID = store.proposedScene.objects[0].id

        store.selection = .object(objectID)

        XCTAssertEqual(store.selectedObjectID, objectID)

        store.selectedObjectID = nil
        XCTAssertNil(store.selection)
    }

    @MainActor
    func testRoadSelectionDoesNotExposeAnObjectSelection() {
        let store = SceneStore(scene: UrbanScene.demo)
        let roadID = store.proposedScene.roads[0].id

        store.selection = .road(roadID)

        XCTAssertEqual(store.selection, .road(roadID))
        XCTAssertNil(store.selectedObjectID)
    }

    @MainActor
    func testRoadStripSelectionPreservesRoadAndCrossSectionIdentity() {
        let store = SceneStore(scene: UrbanScene.demo)
        let roadID = store.proposedScene.roads[0].id

        store.selection = .roadStrip(roadID, .positiveX, .bikeLane)

        XCTAssertEqual(
            store.selection,
            .roadStrip(roadID, .positiveX, .bikeLane)
        )
        XCTAssertNil(store.selectedObjectID)
    }

    @MainActor
    func testDeletingSelectedObjectClearsSharedSelection() {
        let store = SceneStore(scene: UrbanScene.demo)
        let objectID = store.proposedScene.objects[0].id
        store.selection = .object(objectID)

        XCTAssertTrue(store.deleteObject(id: objectID))
        XCTAssertNil(store.selection)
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

    func testResolveUsesPositionedAndRotatedRoadCoordinates() {
        let road = RoadSegment(
            position: [10, 5],
            rotation: .pi / 2,
            length: 28,
            crossSection: UrbanScene.demo.street
        )

        let resolution = PlacementSolver.resolve(
            point: [12, 99, 4],
            in: road,
            preservingHeight: 3
        )

        XCTAssertTrue(resolution.isValid)
        XCTAssertEqual(resolution.position, [12, 3, 4])

        let outside = PlacementSolver.resolve(
            point: [32, 99, 4],
            in: road,
            preservingHeight: 3
        )
        XCTAssertFalse(outside.isValid)
    }

    func testResolveUsesRoadLengthInsteadOfStaleCrossSectionLength() {
        let road = RoadSegment(
            position: .zero,
            length: 4,
            crossSection: StreetLayout(
                length: 28,
                vehicleLaneWidth: 3.2,
                parkingWidth: 2.4,
                bikeLaneWidth: 1.8,
                sidewalkWidth: 3.0
            )
        )

        let resolution = PlacementSolver.resolve(
            point: [0, 99, 3],
            in: road,
            preservingHeight: 3
        )

        XCTAssertFalse(resolution.isValid)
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

    func testMovingRoadChangesProposedSceneOnly() {
        let store = SceneStore(scene: UrbanScene.demo)
        let road = store.proposedScene.roads[0]
        let newPosition: SIMD2<Float> = [12, -5]

        XCTAssertTrue(store.moveRoad(id: road.id, to: newPosition))

        XCTAssertEqual(store.road(with: road.id)?.position, newPosition)
        XCTAssertEqual(store.originalScene.roads[0].position, road.position)
    }

    func testResizingRoadUpdatesCanonicalRoadLength() {
        let store = SceneStore(scene: UrbanScene.demo)
        let road = store.proposedScene.roads[0]

        XCTAssertTrue(store.resizeRoad(id: road.id, to: 42))
        XCTAssertEqual(store.road(with: road.id)?.length, 42)
    }

    func testUpdatingRoadWidthUpdatesCanonicalCrossSection() {
        let store = SceneStore(scene: UrbanScene.demo)
        let road = store.proposedScene.roads[0]
        let before = RoadPlanGeometry.make(from: road)

        XCTAssertTrue(
            store.updateRoadWidth(
                id: road.id,
                side: .positiveX,
                kind: .bikeLane,
                width: 2.5
            )
        )

        XCTAssertEqual(
            store.road(with: road.id)?.crossSection.positiveX.bikeLaneWidth,
            2.5
        )
        XCTAssertEqual(
            store.proposedScene.urbanScene.street,
            store.proposedScene.street
        )

        let after = RoadPlanGeometry.make(from: store.road(with: road.id)!)
        XCTAssertNotEqual(after.outerPolygon, before.outerPolygon)
    }

    func testUnlockedRoadWidthEditChangesOnlyRequestedSide() {
        let store = SceneStore(scene: UrbanScene.demo)
        let road = store.proposedScene.roads[0]
        let originalNegative = road.crossSection.negativeX.bikeLaneWidth

        XCTAssertTrue(
            store.updateRoadWidth(
                id: road.id,
                side: .positiveX,
                kind: .bikeLane,
                width: 2.5
            )
        )

        XCTAssertEqual(
            store.road(with: road.id)?.crossSection.negativeX.bikeLaneWidth,
            originalNegative
        )
        XCTAssertEqual(
            store.road(with: road.id)?.crossSection.positiveX.bikeLaneWidth,
            2.5
        )
    }

    func testSymmetryLockMirrorsRoadWidthToBothSides() {
        let store = SceneStore(scene: UrbanScene.demo)
        let road = store.proposedScene.roads[0]

        XCTAssertTrue(
            store.updateRoadWidth(
                id: road.id,
                side: .negativeX,
                kind: .parking,
                width: 1.25,
                symmetryLocked: true
            )
        )

        XCTAssertEqual(
            store.road(with: road.id)?.crossSection.negativeX.parkingWidth,
            1.25
        )
        XCTAssertEqual(
            store.road(with: road.id)?.crossSection.positiveX.parkingWidth,
            1.25
        )
    }

    func testSymmetricRoadEditRemainsOneUndoStep() {
        let store = SceneStore(scene: UrbanScene.demo)
        let road = store.proposedScene.roads[0]
        let original = road.crossSection

        store.beginHistoryTransaction("Edit symmetric road cross-section")
        XCTAssertTrue(
            store.updateRoadWidth(
                id: road.id,
                side: .positiveX,
                kind: .sidewalk,
                width: 4,
                symmetryLocked: true
            )
        )
        XCTAssertTrue(
            store.updateRoadWidth(
                id: road.id,
                side: .positiveX,
                kind: .sidewalk,
                width: 5,
                symmetryLocked: true
            )
        )
        store.endHistoryTransaction()

        XCTAssertTrue(store.undo())
        XCTAssertEqual(store.road(with: road.id)?.crossSection, original)
        XCTAssertFalse(store.canUndo)
    }

    func testContinuousRoadEditTransactionCreatesOneUndoStep() {
        let store = SceneStore(scene: UrbanScene.demo)
        let road = store.proposedScene.roads[0]
        let originalLength = road.length

        store.beginHistoryTransaction("Resize road")
        XCTAssertTrue(store.resizeRoad(id: road.id, to: 32))
        XCTAssertTrue(store.resizeRoad(id: road.id, to: 40))
        store.endHistoryTransaction()

        XCTAssertEqual(store.road(with: road.id)?.length, 40)
        XCTAssertTrue(store.undo())
        XCTAssertEqual(store.road(with: road.id)?.length, originalLength)
        XCTAssertFalse(store.canUndo)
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

    func testSceneIncludesVisibleGroundWithBackgroundInteraction() {
        let root = StreetSceneBuilder().makeScene(
            from: UrbanScene.demo.embeddedAsSiteScene()
        )

        guard let ground = root.findEntity(named: "Ground") else {
            XCTFail("Expected a canonical ground entity")
            return
        }

        XCTAssertNotNil(ground.components[BackgroundSurfaceComponent.self])
        XCTAssertNotNil(ground.components[InputTargetComponent.self])
        XCTAssertNotNil(ground.components[CollisionComponent.self])
        XCTAssertNotNil(ground.findEntity(named: "GroundSurface"))
    }

    func testCanonicalRoadRendersWithItsPlanTransform() {
        let road = RoadSegment(
            position: [4, 6],
            rotation: .pi / 2,
            length: 30,
            elevation: 0.4
        )
        let site = SiteScene(
            roads: [road],
            urbanScene: UrbanScene(street: UrbanScene.demo.street, objects: [])
        )
        let root = StreetSceneBuilder().makeScene(from: site)

        guard let roadEntity = root.findEntity(named: "Road-\(road.id.uuidString)") else {
            XCTFail("Canonical road was not rendered")
            return
        }

        XCTAssertEqual(roadEntity.position, [4, 0.4, 6])
        XCTAssertEqual(roadEntity.children.count, road.crossSection.segments.count)
    }

    func testReplacingCanonicalRoadsLeavesObjectEntitiesUntouched() {
        let object = UrbanScene.demo.objects[0]
        let originalRoad = RoadSegment(id: UUID(), length: 28)
        let site = SiteScene(
            roads: [originalRoad],
            urbanScene: UrbanScene(street: UrbanScene.demo.street, objects: [object])
        )
        let builder = StreetSceneBuilder()
        let root = builder.makeScene(from: site)
        let updatedRoad = RoadSegment(
            id: originalRoad.id,
            position: [2, 3],
            length: 42,
            crossSection: originalRoad.crossSection
        )

        builder.replaceRoads(in: root, roads: [updatedRoad])

        XCTAssertNil(root.findEntity(named: "Road-\(originalRoad.id.uuidString)"))
        XCTAssertNotNil(root.findEntity(named: "Road-\(updatedRoad.id.uuidString)"))
        XCTAssertNotNil(root.findEntity(named: "\(object.kind.rawValue)-\(object.id.uuidString)"))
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

    func testPreviewUsesCanonicalRoadTransform() {
        let road = RoadSegment(
            position: [10, 5],
            rotation: .pi / 2,
            length: 28,
            crossSection: UrbanScene.demo.street
        )
        let site = SiteScene(
            roads: [road],
            urbanScene: UrbanScene(street: UrbanScene.demo.street, objects: [])
        )
        let sceneStore = SceneStore(siteScene: site)
        let placementStore = PlacementStore(sceneStore: sceneStore)

        placementStore.beginPlacement(for: "building.warm")
        placementStore.updatePreview(at: [12, 99, 4], in: sceneStore.proposedScene)

        XCTAssertTrue(placementStore.session?.isValid == true)
        XCTAssertEqual(placementStore.session?.position, [12, 3, 4])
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
