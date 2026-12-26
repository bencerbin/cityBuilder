import XCTest
import SwiftUI
import RealityKit
import CoreGraphics
@testable import StreetLab

private let testUSDZ = AssetDefinition(id: "building.apartment.block", title: "Fixture",
    category: .buildings, subcategoryID: nil, source: .usdZ(resourceName: "Fixture"),
    defaultSize: [6,10,9], defaultColor: .warmBuilding, previewName: nil)

private actor SaveProbe {
    private var continuation: CheckedContinuation<Void,Never>?
    private(set) var count = 0
    var waiting: Bool { continuation != nil }
    func pauseFirst() async {
        count += 1
        if count == 1 { await withCheckedContinuation { continuation = $0 } }
    }
    func resume() { continuation?.resume(); continuation = nil }
    func waitForWrite() async throws {
        for _ in 0..<500 {
            if waiting { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        throw ProjectError.invalid
    }
}

private actor TerrainTileCollector {
    var tiles = [TerrainMeshGeometry]()
    func append(_ tile: TerrainMeshGeometry) { tiles.append(tile) }
}

@MainActor
final class TerrainMeshTests: XCTestCase {
    private func collect(_ field: TerrainHeightfield,_ bounds: SiteBounds) async throws -> [TerrainMeshGeometry] {
        let collector = TerrainTileCollector()
        try await TerrainMeshGeometry.generate(field: field,bounds: bounds) { await collector.append($0) }
        return await collector.tiles
    }
    func testClippedTrianglesAndUVs() async throws {
        let field = try TerrainHeightfield(origin: [-1,-1],spacing: 2,columns: 2,rows: 2,heights: [-3,2,4,-1])
        let sampler = TerrainSampler(terrain: TerrainModel(heightfield: field))
        for size: Float in [1,0.72,1.5] {
            let bounds = SiteBounds(minX: -size,maxX: size,minZ: -size,maxZ: size)
            var area: Float = 0
            for tile in try await collect(field,bounds) {
                XCTAssertEqual(tile.vertices.count,tile.normals.count)
                XCTAssertEqual(tile.vertices.count,tile.uvs.count)
                for i in stride(from: 0,to: tile.indices.count,by: 3) {
                    let ids = tile.indices[i...i+2].map { Int($0) }
                    let p = ids.map { tile.vertices[$0] }
                    let cross = simd_cross(p[1]-p[0],p[2]-p[0])
                    XCTAssertGreaterThan(cross.y,0)
                    area += cross.y/2
                    let center = (p[0]+p[1]+p[2])/3
                    let plan = SiteCoordinates.plan(center)
                    XCTAssertEqual(center.y,sampler.height(at: plan),accuracy: 0.0001)
                    XCTAssertLessThan(simd_distance(simd_normalize(cross),sampler.normal(at: plan)),0.0001)
                    for id in ids {
                        let xz = SiteCoordinates.plan(tile.vertices[id])
                        XCTAssertLessThanOrEqual(abs(xz.x),size)
                        XCTAssertLessThanOrEqual(abs(xz.y),size)
                        XCTAssertLessThan(simd_distance(tile.normals[id],simd_normalize(cross)),0.0001)
                        if tile.uvs[id].x >= 0 {
                            XCTAssertEqual(tile.uvs[id],field.frame.imageUV(at: xz,columns: 2,rows: 2))
                            XCTAssertEqual(tile.vertices[id].y,sampler.height(at: xz),accuracy: 0.0001)
                        }
                    }
                }
            }
            XCTAssertEqual(area,4*size*size,accuracy: 0.0001)
        }
    }

    func testTileSeams() async throws {
        let field = try TerrainHeightfield(origin: .zero,spacing: 1,columns: 130,rows: 3,
            heights: (0..<390).map { Float($0%13) })
        let tiles = try await collect(field,.empty)
        XCTAssertEqual(tiles.count,3)
        XCTAssertEqual(tiles.reduce(0) { $0+$1.indices.count },129*2*6)
        let shared = Set(tiles[0].vertices.filter { $0.x == 64 })
        XCTAssertEqual(shared.count,3)
        XCTAssertEqual(shared,Set(tiles[1].vertices.filter { $0.x == 64 }))
    }

    func testRuntimeTerrainReplacementAndFlatRecovery() async throws {
        var site = UrbanScene.demo.embeddedAsSiteScene()
        let runtime = SceneRuntime(assetStore: ImportedAssetStore())
        let root = runtime.buildScene(from: site)
        let roads = try XCTUnwrap(root.findEntity(named: "Roads"))
        let object = site.objects[0]
        let visual = try XCTUnwrap(root.findEntity(named: "\(object.kind.rawValue)-\(object.id.uuidString)"))
        let flat = try XCTUnwrap(root.findEntity(named: "SelectionSurface"))
        site.terrain.heightfield = try TerrainHeightfield(origin: [-2,-2],spacing: 4,columns: 2,rows: 2,heights: [-2,2,1,0])
        runtime.synchronize(with: site)
        await runtime.waitForTerrain()
        XCTAssertNil(runtime.terrainError)
        XCTAssertNil(flat.parent)
        XCTAssertNil(root.findEntity(named: "SelectionSurface"))
        let terrain = try XCTUnwrap(root.findEntity(named: "BasePlate"))
        for tile in terrain.children {
            XCTAssertTrue(runtime.isBackgroundSurface(tile))
            XCTAssertNotNil(tile.components[InputTargetComponent.self])
            XCTAssertEqual(tile.components[CollisionComponent.self]?.shapes.count,1)
        }
        let bounds = terrain.visualBounds(relativeTo: root)
        XCTAssertEqual(bounds.max.y,2,accuracy: 0.001)
        XCTAssertEqual(bounds.min.y,-2,accuracy: 0.001)
        runtime.synchronize(with: site)
        XCTAssertTrue(root.findEntity(named: "BasePlate") === terrain)
        site.boundary.margin += 3
        runtime.synchronize(with: site)
        await runtime.waitForTerrain()
        XCTAssertNil(terrain.parent)
        XCTAssertTrue(root.findEntity(named: visual.name) === visual)
        XCTAssertTrue(root.findEntity(named: "Roads") === roads)
        site.boundary.margin += 1
        runtime.synchronize(with: site)
        site.terrain.heightfield = nil
        runtime.synchronize(with: site)
        await Task.yield()
        XCTAssertNotNil(root.findEntity(named: "SelectionSurface"))
        XCTAssertNil(root.findEntity(named: "TerrainSurface"))
    }

    #if DEBUG
    func testDemoMeshHasPositiveAndNegativeRelief() async throws {
        let demo = try SiteScene.terrainDemo()
        let runtime = SceneRuntime(assetStore: ImportedAssetStore())
        let root = runtime.buildScene(from: demo)
        await runtime.waitForTerrain()
        let tile = try XCTUnwrap(root.findEntity(named: "TerrainSurface"))
        let bounds = tile.visualBounds(relativeTo: root)
        XCTAssertGreaterThan(bounds.max.y,4.9)
        XCTAssertLessThan(bounds.min.y,-2.9)
    }
    #endif
}

final class HeightfieldTests: XCTestCase {
    func testNonPlanarTrianglesAndCoverage() throws {
        let field = try TerrainHeightfield(origin: [-4,2],spacing: 2,columns: 2,rows: 2,heights: [-2,0,4,8])
        let sampler = TerrainSampler(terrain: TerrainModel(heightfield: field))
        XCTAssertEqual(sampler.height(at: [-3,3]),3)
        XCTAssertEqual(sampler.height(at: [-2.5,2.5]),1.5)
        XCTAssertEqual(sampler.height(at: [-3.5,3.5]),3.5)
        XCTAssertLessThan(simd_distance(sampler.normal(at: [-3,3]),simd_normalize([-1,1,-4])),0.00001)
        XCTAssertLessThan(simd_distance(sampler.normal(at: [-3.5,3.5]),simd_normalize([-2,1,-3])),0.00001)
        XCTAssertEqual(sampler.slope(at: [-3,3]),atan(sqrt(Float(17))),accuracy: 0.00001)
        XCTAssertEqual(sampler.height(at: field.maximum),8)
        XCTAssertEqual(sampler.height(at: [-2,3]),4)
        XCTAssertEqual(sampler.height(at: [-3,4]),6)
        XCTAssertNotNil(sampler.sample(at: [-2,2]))
        for p: SIMD2<Float> in [[-4.1,3],[-1,3],[-3,1],[-3,5],[.nan,0],[0,.infinity]] {
            XCTAssertNil(sampler.sample(at: p))
            XCTAssertEqual(sampler.height(at: p),0)
            XCTAssertEqual(sampler.normal(at: p),[0,1,0])
            XCTAssertEqual(sampler.slope(at: p),0)
        }
        XCTAssertEqual(RoadElevationMode.followTerrain.referenceHeight(at: [-3,3],terrain: sampler),3)
        XCTAssertEqual(RoadElevationMode.fixed(-2).referenceHeight(at: [-3,3],terrain: sampler),-2)
    }

    func testGridVerticesAndInitialBoundary() throws {
        let values = (0..<91).map { Float($0-45) }
        let field = try TerrainHeightfield(origin: [-12,22],spacing: 0.3,columns: 13,rows: 7,heights: values)
        let terrain = TerrainModel(heightfield: field)
        let sampler = TerrainSampler(terrain: terrain)
        for i in values.indices {
            XCTAssertEqual(sampler.height(at: field.frame.sitePoint(column: i%13,row: i/13)),values[i])
        }
        let bounds = SiteBoundary.initialized(from: UrbanScene(street: .defaultRoad,objects: []),
            roads: [],terrain: terrain,margin: 0).bounds
        XCTAssertEqual(bounds.minX,-12)
        XCTAssertEqual(bounds.maxZ,field.maximum.y)
    }

    func testInvalidStorageAndGeometry() {
        for dims in [(1,4),(0,0),(-2,2),(Int.max,Int.max),(2,3),(4096,4096)] {
            XCTAssertThrowsError(try TerrainHeightfield(origin: .zero,spacing: 1,columns: dims.0,rows: dims.1,heights: [0,1,2,3]))
        }
        for spacing: Float in [0,-1,.nan,.infinity] {
            XCTAssertThrowsError(try TerrainHeightfield(origin: .zero,spacing: spacing,columns: 2,rows: 2,heights: [0,1,2,3]))
        }
        for value: Float in [.nan,.infinity,-.infinity] {
            XCTAssertThrowsError(try TerrainHeightfield(origin: .zero,spacing: 1,columns: 2,rows: 2,heights: [0,1,2,value]))
        }
    }

    func testDocumentMigrationAndCorruptStorage() throws {
        var doc = StreetLabDocument(site: UrbanScene.demo.embeddedAsSiteScene(),name: "Hill")
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: doc.serialized()) as? [String:Any])
        json["schemaVersion"] = 2
        XCTAssertEqual(try StreetLabDocument.load(JSONSerialization.data(withJSONObject: json)),doc)
        doc.proposedScene.terrain.heightfield = try TerrainHeightfield(origin: .zero,spacing: 2,
            columns: 2,rows: 2,heights: [-1,0,1,2])
        XCTAssertEqual(try StreetLabDocument.load(doc.serialized()),doc)
        json = try XCTUnwrap(JSONSerialization.jsonObject(with: doc.serialized()) as? [String:Any])
        var scene = try XCTUnwrap(json["proposedScene"] as? [String:Any])
        var terrain = try XCTUnwrap(scene["terrain"] as? [String:Any])
        let field = try XCTUnwrap(terrain["heightfield"] as? [String:Any])
        for (key,value) in ["columns": Int.max,"rows": 1,"spacing": 0,"heights": [1,2]] as [String:Any] {
            var bad = field
            bad[key] = value
            terrain["heightfield"] = bad
            scene["terrain"] = terrain
            json["proposedScene"] = scene
            XCTAssertThrowsError(try StreetLabDocument.load(JSONSerialization.data(withJSONObject: json)))
        }
    }

    func testLargeOriginResolvesActualGridCell() throws {
        let field = try TerrainHeightfield(origin: [100000,0],spacing: 0.1,columns: 4,rows: 2,
            heights: [0,1,1,0,0,1,1,0])
        let sampler = TerrainSampler(terrain: TerrainModel(heightfield: field))
        let p = field.frame.sitePoint(column: 1,row: 0)
        XCTAssertEqual(sampler.height(at: p),1)
        XCTAssertEqual(sampler.slope(at: p),0)
        XCTAssertThrowsError(try TerrainHeightfield(origin: [100000,0],spacing: 0.001,
            columns: 2,rows: 2,heights: [0,1,1,0]))
    }

    func testMillionSampleGridThroughput() throws {
        let start = Date()
        let field = try TerrainHeightfield(origin: .zero,spacing: 1,columns: 1024,rows: 1024,
            heights: (0..<1048576).map { Float($0%1024)-512 })
        let sampler = TerrainSampler(terrain: TerrainModel(heightfield: field))
        let built = Date()
        var sum = 0.0
        for i in 0..<100000 {
            sum += Double(sampler.height(at: [Float(i%1000)+0.25,Float((i*71)%1023)+0.5]))
        }
        let elapsed = Date().timeIntervalSince(built)
        XCTAssertEqual(sum,-1225000,accuracy: 0.1)
        let timings = XCTAttachment(string: "1024x1024 build + validate \(built.timeIntervalSince(start)*1000) ms, 100k samples \(elapsed*1000) ms")
        timings.name = "Terrain timings"
        timings.lifetime = .keepAlways
        add(timings)
    }
}

@MainActor
final class SiteCoordinateTests: XCTestCase {
    func testLocalCoordinatesAndMapOrientation() throws {
        let p = SIMD3<Float>(-20,7,35)
        XCTAssertEqual(SiteCoordinates.plan(p),[-20,35])
        XCTAssertEqual(SiteCoordinates.world(SiteCoordinates.plan(p),elevation: 7),p)
        XCTAssertEqual(SiteCoordinates.localHeight(1_000_000_000.125,relativeTo: 1_000_000_000),0.125)
        XCTAssertNil(SiteCoordinates.localHeight(.infinity,relativeTo: 0))
        let grid = try XCTUnwrap(TerrainGridFrame(origin: [-20,30],spacing: 0.5))
        XCTAssertEqual(grid.sitePoint(column: 4,row: 10),[-18,35])
        XCTAssertEqual(grid.fractionalIndex(at: [-19.25,32]),[1.5,4])
        XCTAssertEqual(grid.imageUV(at: [-20,35],columns: 5,rows: 11),[0,0])
        XCTAssertEqual(grid.imageUV(at: [-18,30],columns: 5,rows: 11),[1,1])
        XCTAssertEqual(grid.imageUV(at: [-19,31.25],columns: 5,rows: 11),[0.5,0.75])
        XCTAssertNil(grid.imageUV(at: [-21,32],columns: 5,rows: 11))
        XCTAssertNil(grid.imageUV(at: [-20,30],columns: 1,rows: 11))
        XCTAssertNil(TerrainGridFrame(origin: .zero,spacing: 0))
        XCTAssertNil(TerrainGridFrame(origin: [.nan,1],spacing: 1))
        for span: Float in [40,200] {
            let view = PlanViewport(bounds: PlanBounds(minX: -span,maxX: span,minZ: -span,maxZ: span),
                                    canvasSize: CGSize(width: 800,height: 500))
            let screen = view.screenPoint(for: [-19,31.25])
            XCTAssertLessThan(screen.y,view.screenPoint(for: [-19,30]).y)
            let uv = try XCTUnwrap(grid.imageUV(at: view.worldPoint(from: screen),columns: 5,rows: 11))
            XCTAssertLessThan(simd_distance(uv,[0.5,0.75]),0.0001)
        }
    }

    func testLegacyLevelsAndFlatFallback() throws {
        let terrain = TerrainModel(elevationPoints: [ElevationPoint(position: .zero,height: 12)])
        let sampler = TerrainSampler(terrain: terrain)
        XCTAssertEqual(sampler.height(at: .zero),0)
        XCTAssertEqual(sampler.height(at: [1e6,-1e6]),0)
        for y: Float in [-2,0,0.001,7] {
            let road = RoadSegment(length: 40,elevation: y)
            let site = SiteScene(roads: [road],terrain: terrain)
            let doc = StreetLabDocument(site: site,name: "Levels")
            var loaded = try StreetLabDocument.load(doc.serialized()).proposedScene
            XCTAssertEqual(loaded,site)
            XCTAssertEqual(road.elevationMode,y == 0 ? .followTerrain : .fixed(y))
            XCTAssertEqual(road.elevationMode.referenceHeight(at: .zero,terrain: sampler),y)
            _ = try XCTUnwrap(loaded.insertNode(.zero))
            XCTAssertEqual(loaded.roads.count,y == 0 ? 2 : 1)
        }
    }

    func testRealityKitLegacyOffsetsAndPresentationScale() throws {
        let site = UrbanScene.demo.embeddedAsSiteScene()
        let runtime = SceneRuntime(assetStore: ImportedAssetStore())
        let root = runtime.buildScene(from: site)
        let plate = try XCTUnwrap(root.findEntity(named: "BasePlateSurface"))
        let proxy = try XCTUnwrap(root.findEntity(named: "SelectionSurface"))
        XCTAssertEqual(proxy.position.y,-0.12)
        let surfaces: [(String,Float)] = [("sidewalk",0.09),("vehicleLane",-0.04),
                                         ("bikeLane",-0.05),("parking",-0.03)]
        for scale in SiteViewingScale.allCases {
            runtime.updatePresentationScale(scale)
            XCTAssertEqual(plate.visualBounds(relativeTo: root).max.y,-0.14,accuracy: 0.00001)
            for (name,expected) in surfaces {
                let strip = try XCTUnwrap(root.findEntity(named: name+"-negativeX") as? ModelEntity)
                let bounds = try XCTUnwrap(strip.model?.mesh.bounds)
                XCTAssertEqual(strip.position.y+bounds.max.y,expected,accuracy: 0.00001)
            }
        }
        for object in site.objects {
            let entity = try XCTUnwrap(root.findEntity(named: "\(object.kind.rawValue)-\(object.id.uuidString)"))
            XCTAssertEqual(entity.position,object.position)
            if object.kind == .bench { XCTAssertEqual(object.position.y,0.54) }
            if object.kind == .tree { XCTAssertEqual(object.position.y,0.09) }
        }
    }
}

@MainActor
final class ProjectPersistenceTests: XCTestCase {
    func testHeightfieldHistoryAndRecovery() async throws {
        let lib = library()
        let project = session(lib)
        let id = project.document.metadata.id
        let field = try TerrainHeightfield(origin: [-1,2],spacing: 0.5,columns: 2,rows: 2,heights: [-3,4,2,0])
        let boundary = project.scene.proposedScene.boundary
        project.scene.beginHistoryTransaction("Replace terrain")
        project.scene.proposedScene.terrain.heightfield = field
        project.scene.endHistoryTransaction()
        XCTAssertTrue(project.scene.undo())
        XCTAssertNil(project.scene.proposedScene.terrain.heightfield)
        XCTAssertTrue(project.scene.redo())
        await project.flush()
        XCTAssertEqual(try lib.read(id).proposedScene.terrain.heightfield,field)
        XCTAssertNil(project.scene.originalScene.terrain.heightfield)
        XCTAssertEqual(project.scene.proposedScene.boundary,boundary)
        project.scene.proposedScene.terrain.heightfield = nil
        await project.flush()
        try Data("{".utf8).write(to: lib.file(id))
        let recovered = session(lib)
        await recovered.start()
        XCTAssertEqual(recovered.scene.proposedScene.terrain.heightfield,field)
        XCTAssertNotNil(recovered.message)
    }
    private func controlled(_ lib: ProjectLibrary, _ probe: SaveProbe,
                            delay: Duration = .seconds(60)) -> ProjectSession {
        let scene = SceneStore()
        return ProjectSession(scene: scene,placement: PlacementStore(sceneStore: scene),
            presentation: SitePresentationStore(),library: lib,delay: delay,
            beforeCommit: { await probe.pauseFirst() })
    }

    func testEditAndUndoDuringWritePreserveDirtyRevision() async throws {
        let lib = library(), probe = SaveProbe()
        let project = controlled(lib,probe)
        let road = project.scene.proposedScene.roads[0]
        project.scene.deleteRoad(road.id)
        let write = Task { await project.save() }
        try await probe.waitForWrite()
        XCTAssertEqual(project.saveState,.saving)
        XCTAssertTrue(project.scene.undo())
        await probe.resume()
        _ = await write.value
        XCTAssertTrue(project.dirty)
        XCTAssertEqual(project.saveState,.modified)
        XCTAssertLessThan(project.savedRevision,project.currentRevision)
        XCTAssertTrue(try lib.read(project.document.metadata.id).proposedScene.roads.isEmpty)
        await project.flush()
        XCTAssertEqual(project.savedRevision,project.currentRevision)
        XCTAssertEqual(try lib.read(project.document.metadata.id).proposedScene.roads,[road])
    }

    func testRapidEditsAndConcurrentFlushCoalesce() async throws {
        let lib = library(), probe = SaveProbe()
        let project = controlled(lib,probe,delay: .milliseconds(50))
        let id = project.scene.proposedScene.roads[0].id
        for length in 30...50 { project.scene.resizeRoad(id: id,to: Float(length)) }
        try await probe.waitForWrite()
        project.scene.resizeRoad(id: id,to: 71)
        let callers = (0..<10).map { _ in Task { await project.flush() } }
        await Task.yield()
        await probe.resume()
        for caller in callers { await caller.value }
        let count = await probe.count
        XCTAssertEqual(count,2)
        XCTAssertEqual(try lib.read(project.document.metadata.id).proposedScene.roads[0].length,71)
        XCTAssertFalse(project.dirty)
    }

    func testSwitchWaitsForAutosaveAndResetsRevision() async throws {
        let lib = library(), probe = SaveProbe()
        let project = controlled(lib,probe,delay: .milliseconds(30))
        let old = project.document.metadata.id
        project.scene.deleteRoad(project.scene.proposedScene.roads[0].id)
        try await probe.waitForWrite()
        let change = Task { await project.create(name: "Next") }
        for _ in 0..<100 where !project.switching { await Task.yield() }
        XCTAssertTrue(project.switching)
        XCTAssertEqual(project.document.metadata.id,old)
        let latest = try XCTUnwrap(project.scene.proposedScene.objects.first)
        project.scene.moveObject(id: latest.id,to: [3,4,5])
        await probe.resume()
        await change.value
        XCTAssertTrue(try lib.read(old).proposedScene.roads.isEmpty)
        XCTAssertEqual(try lib.read(old).proposedScene.objects.first?.position,[3,4,5])
        XCTAssertEqual(project.document.metadata.name,"Next")
        XCTAssertEqual(try lib.activeID(),project.document.metadata.id)
        XCTAssertEqual(project.currentRevision,0)
        XCTAssertFalse(project.dirty)
    }

    func testSaveFailureBlocksSwitchThenRetriesLatest() async throws {
        let lib = library()
        let project = session(lib)
        let id = project.document.metadata.id
        let road = project.scene.proposedScene.roads[0].id
        project.scene.resizeRoad(id: road,to: 45)
        try Data().write(to: lib.root)
        await project.create(name: "Blocked")
        XCTAssertTrue(project.dirty)
        XCTAssertEqual(project.document.metadata.id,id)
        guard case .failed = project.saveState else { return XCTFail() }
        try FileManager.default.removeItem(at: lib.root)
        project.scene.resizeRoad(id: road,to: 52)
        await project.flush()
        XCTAssertEqual(project.saveState,.saved)
        XCTAssertEqual(try lib.read(id).proposedScene.roads[0].length,52)
    }

    func testTerrainSnapshotWhileMainActorAdvances() async throws {
        let lib = library()
        let project = session(lib)
        var site = project.scene.proposedScene
        site.terrain.elevationPoints = (0..<30000).map {
            ElevationPoint(position: [Float($0%200),Float($0/200)],height: Float($0%12))
        }
        project.scene.proposedScene = site
        let write = Task { await project.save() }
        await Task.yield()
        try await Task.sleep(for: .milliseconds(5))
        XCTAssertEqual(project.saveState,.saving)
        let success = await write.value
        XCTAssertTrue(success)
        XCTAssertEqual(try lib.read(project.document.metadata.id).proposedScene.terrain,site.terrain)
    }

    private func library() -> ProjectLibrary {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return ProjectLibrary(root: root)
    }

    private func session(_ library: ProjectLibrary) -> ProjectSession {
        let scene = SceneStore()
        return ProjectSession(scene: scene,placement: PlacementStore(sceneStore: scene),
                              presentation: SitePresentationStore(),library: library)
    }

    func testVersionedSnapshotAndLegacyMigration() throws {
        var site = SiteScene(roads: [RoadSegment(length: 90,alignment: .quadratic(localControl: [0.5,0.28]))])
        let joint = site.roads[0].point(0.45)
        _ = try XCTUnwrap(site.insertNode(joint))
        var doc = StreetLabDocument(site: site,name: "Curves")
        doc.proposedScene.terrain.elevationPoints = [ElevationPoint(position: [2,3],height: 4)]
        doc.proposedScene.objects.removeLast()
        XCTAssertEqual(try StreetLabDocument.load(doc.serialized()),doc)
        let old = try StreetLabDocument.load(SceneDocument().jsonData())
        XCTAssertEqual(old.originalScene,old.proposedScene)
        XCTAssertEqual(old.proposedScene.objects,UrbanScene.demo.objects)
        XCTAssertEqual(old.proposedScene.roads.count,1)
        XCTAssertThrowsError(try StreetLabDocument.load(SceneDocument(units: "feet").jsonData()))
        doc.proposedScene.objects.append(doc.proposedScene.objects[0])
        XCTAssertThrowsError(try doc.serialized())
        XCTAssertThrowsError(try StreetLabDocument.load(JSONEncoder().encode(doc)))
    }

    func testRecoveryAndFutureVersionProtection() throws {
        let lib = library()
        var doc = StreetLabDocument(site: UrbanScene.demo.embeddedAsSiteScene(),name: "A")
        let id = doc.metadata.id
        try lib.save(doc)
        doc.metadata.name = "B"
        try lib.save(doc)
        try Data("{".utf8).write(to: lib.file(id))
        let restored = try lib.open(id)
        XCTAssertTrue(restored.recovered)
        XCTAssertEqual(restored.document.metadata.name,"A")
        try lib.save(restored.document)
        XCTAssertFalse(try lib.open(id).recovered)
        let future = Data(#"{"schemaVersion":99}"#.utf8)
        try future.write(to: lib.file(id))
        XCTAssertThrowsError(try lib.open(id))
        XCTAssertThrowsError(try lib.save(doc))
        XCTAssertEqual(try Data(contentsOf: lib.file(id)),future)
        try Data().write(to: lib.file(id))
        try Data().write(to: lib.file(id,backup: true))
        XCTAssertThrowsError(try lib.open(id))
    }

    func testFailedBackupLeavesPrimaryUnchanged() throws {
        let lib = library()
        var doc = StreetLabDocument(site: UrbanScene.demo.embeddedAsSiteScene(),name: "Before")
        let id = doc.metadata.id
        try lib.save(doc)
        let backup = lib.file(id,backup: true)
        try FileManager.default.removeItem(at: backup)
        try FileManager.default.createDirectory(at: backup,withIntermediateDirectories: false)
        doc.metadata.name = "After"
        XCTAssertThrowsError(try lib.save(doc))
        XCTAssertEqual(try lib.read(id).metadata.name,"Before")
    }

    func testResourceContainment() throws {
        let lib = library()
        var doc = StreetLabDocument(site: UrbanScene.demo.embeddedAsSiteScene(),name: "Resources")
        let folder = lib.folder(doc.metadata.id)
        for path in ["/tmp/test","Resources/../outside","Resources//bad","other/file","Resources/x\\y"] {
            doc.resources = [ProjectResource(id: UUID(),kind: .map,relativePath: path)]
            XCTAssertThrowsError(try doc.serialized())
        }
        let resource = ProjectResource(id: UUID(),kind: .map,relativePath: "Resources/map.png")
        doc.resources = [resource]
        XCTAssertThrowsError(try lib.save(doc))
        let file = try resource.resolve(in: folder)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(),withIntermediateDirectories: true)
        try Data([1]).write(to: file)
        try lib.save(doc)
        XCTAssertEqual(try lib.read(doc.metadata.id),doc)
    }

    func testAutosaveRelaunchAndSwitch() async throws {
        let lib = library()
        let first = session(lib)
        await first.start()
        await first.create(name: "One")
        let id = first.document.metadata.id
        let original = first.scene.originalScene
        first.scene.beginHistoryTransaction("Edit")
        first.scene.deleteRoad(original.roads[0].id)
        try await Task.sleep(for: .seconds(1))
        XCTAssertEqual(try lib.read(id).proposedScene,original)
        first.scene.endHistoryTransaction()
        try await Task.sleep(for: .seconds(1))
        XCTAssertFalse(first.dirty)
        let reopened = session(lib)
        await reopened.start()
        XCTAssertEqual(reopened.scene.originalScene,original)
        XCTAssertEqual(reopened.scene.proposedScene,first.scene.proposedScene)
        XCTAssertFalse(reopened.scene.canUndo)
        first.placement.beginPlacement(for: "building.warm")
        first.presentation.increaseScale()
        first.scene.selection = .object(original.objects[0].id)
        await first.create(name: "Two")
        XCTAssertFalse(first.placement.isPlacing)
        XCTAssertFalse(first.scene.canUndo)
        XCTAssertNil(first.scene.selection)
        XCTAssertEqual(first.presentation.viewingScale,.standard)
        await first.open(id)
        XCTAssertEqual(first.scene.proposedScene,reopened.scene.proposedScene)
        await first.create(name: "Invalid",imported: Data())
        XCTAssertNotNil(first.message)
        XCTAssertEqual(first.document.metadata.id,id)
        XCTAssertEqual(try lib.ids().count,2)
    }
}

@MainActor
final class NodeRoadTests: XCTestCase {
    func testNetworkRejectsCorruptDocumentsAndInvalidEdits() throws {
        let road = RoadSegment(length: 60)
        let site = SiteScene(roads: [road])
        func reject(_ issue: RoadNetworkIssue, _ edit: (inout SiteScene) -> Void) throws {
            var bad = site
            edit(&bad)
            XCTAssertTrue(RoadNetworkValidator.validate(bad).contains(issue))
            let data = try JSONEncoder().encode(bad)
            XCTAssertThrowsError(try JSONDecoder().decode(SiteScene.self, from: data))
        }
        let edge = site.roadNetwork.edges[0], unknown = UUID()
        try reject(.duplicateRoad(road.id)) { $0.roads.append(road) }
        try reject(.duplicateNode(edge.start)) { $0.roadNetwork.nodes.append(site.roadNetwork.nodes[0]) }
        try reject(.duplicateEdge(road.id)) { $0.roadNetwork.edges.append(edge) }
        try reject(.missingEdge(road.id)) { $0.roadNetwork.edges.removeAll() }
        try reject(.missingRoad(road.id)) { $0.roads.removeAll() }
        try reject(.missingNode(unknown)) { $0.roadNetwork.edges[0].end = unknown }
        try reject(.selfLoop(road.id)) { $0.roadNetwork.edges[0].end = edge.start }
        try reject(.invalidPrivateEnd(unknown)) { $0.roadNetwork.privateEnds.insert(unknown) }
        try reject(.endpointMismatch(road.id)) { $0.roads[0].position.x += 2 }
        try reject(.invalidRoad(road.id)) { $0.roads[0].crossSection.positiveX.parkingWidth = -1 }
        try reject(.invalidRoad(road.id)) { $0.roads[0].length = 0 }
        try reject(.invalidNumbering) { $0.roadNetwork.nextNumber = Int.max }
        let store = SceneStore(siteScene: site)
        XCTAssertNil(store.addRoad(RoadSegment(length: 5,alignment: .quadratic(localControl: [0.5,1]))))
        XCTAssertEqual(store.proposedScene,site)
        XCTAssertFalse(store.canUndo)
    }

    func testMixedNetworkRepeatedHistoryAndVisualPlan() throws {
        var road = RoadSegment(length: 90,alignment: .quadratic(localControl: [0.5,0.35]))
        road.crossSection.negativeX = StreetSideLayout(vehicleLaneWidth: 2.5,sidewalkWidth: 1)
        let hit = road.point(0.45)
        let store = SceneStore(siteScene: SiteScene(roads: [road,RoadSegment(position: hit,rotation: .pi/2,length: 90)]))
        var scenes = [store.proposedScene]
        let id = try XCTUnwrap(store.placeNode(hit))
        scenes.append(store.proposedScene)
        store.moveNode(id,to: hit+[2,1])
        scenes.append(store.proposedScene)
        let site = store.proposedScene
        let size = CGSize(width: 640,height: 540)
        let frame = SitePlanFrame(site: site,canvasSize: size)
        let view = Canvas { context,_ in
            SitePlanRenderer.draw(frame,selection: .road(road.id),startNode: nil,previewPoint: nil,in: &context)
        }.frame(width: size.width,height: size.height).background(Color.black)
        let image = try XCTUnwrap(ImageRenderer(content: view).uiImage)
        let attachment = XCTAttachment(image: image)
        attachment.name = "Mixed intersection"
        attachment.lifetime = .keepAlways
        add(attachment)
        store.deleteRoad(road.id)
        scenes.append(store.proposedScene)
        XCTAssertEqual(JunctionSurface(store.proposedScene).types[id],"Three-way")
        for scene in scenes {
            XCTAssertTrue(RoadNetworkValidator.validate(scene).isEmpty)
            XCTAssertEqual(try JSONDecoder().decode(SiteScene.self,from: JSONEncoder().encode(scene)),scene)
        }
        for _ in 0..<4 {
            for scene in scenes.dropLast().reversed() {
                XCTAssertTrue(store.undo())
                XCTAssertEqual(store.proposedScene,scene)
            }
            for scene in scenes.dropFirst() {
                XCTAssertTrue(store.redo())
                XCTAssertEqual(store.proposedScene,scene)
            }
        }
    }

    func testNeighborhoodRuntimeRefresh() throws {
        var roads = [RoadSegment]()
        for i in 0..<36 {
            let p = SIMD2<Float>(Float(i%6)*50,Float(i/6)*90)
            roads.append(RoadSegment(position: p,length: 70,alignment: i.isMultiple(of: 2)
                        ? .straight : .quadratic(localControl: [0.5,0.22])))
        }
        var site = SiteScene(roads: roads)
        let runtime = SceneRuntime(assetStore: ImportedAssetStore())
        let start = Date()
        let root = runtime.buildScene(from: site)
        let unchanged = try XCTUnwrap(root.findEntity(named: "Road-\(roads[1].id.uuidString)"))
        let changed = try XCTUnwrap(root.findEntity(named: "Road-\(roads[0].id.uuidString)"))
        let built = Date()
        site.roads[0].alignment = .quadratic(localControl: [0.5,-0.2])
        runtime.synchronize(with: site)
        let updated = Date()
        XCTAssertTrue(root.findEntity(named: unchanged.name) === unchanged)
        XCTAssertFalse(root.findEntity(named: changed.name) === changed)
        let attachment = XCTAttachment(string: "Build ms \(built.timeIntervalSince(start)*1000) refresh ms \(updated.timeIntervalSince(built)*1000)")
        attachment.name = "Neighborhood timings"
        attachment.lifetime = .keepAlways
        add(attachment)
        XCTAssertEqual(root.findEntity(named: "Roads")?.children.count,36)
    }

    func testBendHandleThroughHistoryAndRealityKit() throws {
        var site = SiteScene(roads: [RoadSegment(length: 100), RoadSegment(rotation: .pi/2,length: 100)])
        let node = try XCTUnwrap(site.insertNode(.zero))
        let road = site.roads[0]
        let store = SceneStore(siteScene: site)
        let runtime = SceneRuntime(assetStore: ImportedAssetStore())
        let root = runtime.buildScene(from: site)
        let name = "Road-\(road.id.uuidString)"
        let original = try XCTUnwrap(root.findEntity(named: name))
        let size = CGSize(width: 1000,height: 800)
        let frame = SitePlanFrame(site: site,canvasSize: size)
        let p = frame.viewport.screenPoint(for: road.position)
        XCTAssertEqual(PlanHitTester.hitTest(screenPoint: p,in: frame,selection: .road(road.id)),.curvature(road.id))
        XCTAssertEqual(PlanHitTester.hitTest(screenPoint: frame.viewport.screenPoint(for: .zero),
            in: frame,selection: .road(road.id)),.node(node))
        store.beginHistoryTransaction("Bend road")
        for i in 1...8 {
            let shape = try XCTUnwrap(RoadCurveSolver.resolve(road,delta: [-Float(i),0],snap: 0.2))
            XCTAssertTrue(store.setRoadAlignment(id: road.id,to: shape))
        }
        store.endHistoryTransaction()
        let bent = store.proposedScene
        XCTAssertEqual(bent.roadNetwork,site.roadNetwork)
        XCTAssertEqual(bent.roads.dropFirst(),site.roads.dropFirst())
        try checkEndpoints(bent)
        let plan = SitePlanFrame(site: bent,canvasSize: size)
        let handle = plan.projection.roads[0].curveHandle
        XCTAssertEqual(handle.x,-8,accuracy: 0.001)
        XCTAssertEqual(PlanHitTester.hitTest(screenPoint: plan.viewport.screenPoint(for: handle),
            in: plan,selection: .roadStrip(road.id,.positiveX,.vehicleLane)),.curvature(road.id))
        XCTAssertEqual(plan.projection.surface.types[node],"Four-way")
        runtime.synchronize(with: bent)
        let curved = try XCTUnwrap(root.findEntity(named: name))
        XCTAssertFalse(curved === original)
        XCTAssertNotNil(root.findEntity(named: "JunctionPavement"))
        XCTAssertTrue(store.undo())
        XCTAssertFalse(store.canUndo)
        XCTAssertEqual(store.proposedScene,site)
        runtime.synchronize(with: store.proposedScene)
        let restored = try XCTUnwrap(root.findEntity(named: name))
        XCTAssertEqual(original.position,restored.position)
        XCTAssertTrue(store.redo())
        XCTAssertEqual(store.proposedScene,bent)
        runtime.synchronize(with: store.proposedScene)
        XCTAssertEqual(root.findEntity(named: name)?.position,curved.position)
        XCTAssertTrue(store.setRoadAlignment(id: road.id,to: .straight))
        XCTAssertEqual(store.proposedScene,site)
        XCTAssertTrue(store.undo())
        XCTAssertEqual(store.proposedScene,bent)
    }

    func testShortRoadMidpointAndCancelledBend() throws {
        let road = RoadSegment(length: 2)
        let site = SiteScene(roads: [road])
        let frame = SitePlanFrame(site: site,canvasSize: CGSize(width: 240,height: 240))
        for (point,expected) in [(road.position,SitePlanHit.curvature(road.id)),
                                 (road.point(1),SitePlanHit.roadEnd(road.id,.positive))] {
            XCTAssertEqual(PlanHitTester.hitTest(screenPoint: frame.viewport.screenPoint(for: point),
                                                in: frame,selection: .road(road.id)),expected)
        }
        let store = SceneStore(siteScene: site)
        store.beginHistoryTransaction("Bend road")
        for x: Float in [1,0] {
            let alignment = try XCTUnwrap(RoadCurveSolver.resolve(road,delta: [x,0],snap: 0.01))
            XCTAssertTrue(store.setRoadAlignment(id: road.id,to: alignment))
        }
        store.endHistoryTransaction()
        XCTAssertFalse(store.canUndo)
    }

    func testBendProjectionSnapAndLimits() throws {
        var road = RoadSegment(rotation: 0.7,length: 32)
        let normal = road.centerline.normal(at: 0)
        XCTAssertEqual(RoadCurveSolver.resolve(road,delta: road.centerline.tangent(at: 0)*5,snap: 0.1),.straight)
        XCTAssertNil(RoadCurveSolver.resolve(road,delta: [.nan,0],snap: 0.1))
        for sign: Float in [-1,1] {
            road.alignment = try XCTUnwrap(RoadCurveSolver.resolve(road,delta: normal*sign*500,snap: 0.1))
            XCTAssertTrue(road.fitsAlignment)
            XCTAssertGreaterThan(RoadCurveSolver.offset(road)*sign,0)
            let reset = normal * (0.05-RoadCurveSolver.offset(road))
            XCTAssertEqual(RoadCurveSolver.resolve(road,delta: reset,snap: 0.1),.straight)
        }
        road.alignment = .quadratic(localControl: [0.32,0.15])
        let moved = try XCTUnwrap(RoadCurveSolver.resolve(road,delta: normal*2,snap: 0.1))
        guard case .quadratic(let c) = moved else { return XCTFail() }
        XCTAssertEqual(c.x,0.32)
        XCTAssertEqual(c.y,0.275,accuracy: 0.00001)
        let store = SceneStore(siteScene: SiteScene(roads: [road]))
        XCTAssertFalse(store.setRoadAlignment(id: road.id,to: .quadratic(localControl: [0.5,10])))
        XCTAssertFalse(store.canUndo)
    }

    func testCurvedStripPlanAndMeshAgreement() throws {
        var road = RoadSegment(position: [3,5],rotation: 0.42,length: 80,elevation: 2,
                               alignment: .quadratic(localControl: [0.5,0.45]))
        road.crossSection.positiveX.parkingWidth = 0
        let site = SiteScene(roads: [road])
        let frame = SitePlanFrame(site: site,canvasSize: CGSize(width: 900,height: 900))
        let plan = try XCTUnwrap(frame.projection.roads.first)
        let line = road.centerline
        XCTAssertGreaterThan(plan.centerline.count,2)
        XCTAssertEqual(plan.centerline.last,line.end)
        XCTAssertEqual(PlanHitTester.hitTest(worldPoint: road.position,in: frame.projection),.empty)
        let p = line.point(at: 0.5)
        XCTAssertEqual(PlanHitTester.hitTest(worldPoint: p+line.normal(at: 0.5),in: frame.projection),
                       .roadStrip(road.id,.negativeX,.vehicleLane))
        let snap = try XCTUnwrap(RoadSnapSolver.resolve(pointer: p,roads: [road],viewport: frame.viewport))
        XCTAssertLessThan(simd_distance(snap.position,p),0.001)
        let root = StreetSceneBuilder().makeScene(from: site)
        let entity = try XCTUnwrap(root.findEntity(named: "Road-\(road.id.uuidString)"))
        XCTAssertEqual(entity.position.y,2)
        XCTAssertEqual(entity.children.count,plan.strips.count)
        for strip in plan.strips {
            let child = try XCTUnwrap(entity.findEntity(named: "\(strip.kind.rawValue)-\(strip.side.rawValue)"))
            let bounds = child.visualBounds(relativeTo: entity)
            let local = strip.polygon.map { simd_dot($0-road.position,-line.normal(at: 0.5)) }
            XCTAssertEqual(bounds.min.x,local.min()!,accuracy: 0.001)
            XCTAssertEqual(bounds.max.x,local.max()!,accuracy: 0.001)
            for k in plan.centerline.indices {
                let width = simd_distance(strip.polygon[k],strip.polygon[strip.polygon.count-1-k])
                XCTAssertEqual(width,strip.width,accuracy: 0.0001)
            }
        }
        for name in ["Curb","CycleLine","CenterDash","BayLine"] {
            XCTAssertNotNil(entity.findEntity(named: name))
        }
    }

    func testCurvedCrossingSplitTrimAndMove() throws {
        let road = RoadSegment(length: 80,alignment: .quadratic(localControl: [0.4,0.32]))
        let hit = road.point(0.4)
        let other = RoadSegment(position: hit,rotation: .pi/2,length: 80)
        var site = SiteScene(roads: [road,other])
        let target = try XCTUnwrap(site.nodeTarget(hit+[0.1,0.1],radius: 1))
        XCTAssertLessThan(simd_distance(target,hit),0.001)
        let joint = try XCTUnwrap(site.insertNode(target))
        try checkEndpoints(site)
        XCTAssertEqual(site.roadNetwork.links(joint).count,4)
        let surface = JunctionSurface(site)
        XCTAssertEqual(surface.types[joint],"Four-way")
        XCTAssertTrue(surface.unsupported.isEmpty)
        assertPartition(surface)
        let bends = surface.pieces.filter { $0.alignment != .straight }
        XCTAssertEqual(bends.count,2)
        for piece in bends {
            for s in piece.samples() {
                XCTAssertLessThan(simd_distance(s.point,road.centerline.closestPoint(to: s.point)),0.001)
            }
            let end = [piece.point(0),piece.point(1)].min { simd_distance($0,hit)<simd_distance($1,hit) }!
            let edge = end + road.centerline.normal(at: road.fraction(at: end))*road.crossSection.negativeX.totalWidth
            XCTAssertTrue(surface.faces.flatMap(\.points).contains { simd_distance($0,edge)<0.001 })
        }
        let root = StreetSceneBuilder().makeScene(from: site)
        XCTAssertNotNil(root.findEntity(named: "JunctionCurbs"))
        let alignments = site.roads.map(\.alignment)
        XCTAssertTrue(site.reposition(joint,to: hit+[1,1]))
        XCTAssertEqual(site.roads.map(\.alignment),alignments)
        try checkEndpoints(site)
        XCTAssertEqual(try JSONDecoder().decode(SiteScene.self,from: JSONEncoder().encode(site)),site)
    }

    func testQuadraticFrameLengthAndProjection() throws {
        for c: SIMD2<Float> in [[0.5,0.4],[0.25,-0.7],[0.8,1.6],[0.5,0],[0.2,0]] {
            let road = RoadSegment(position: [7,-12], rotation: 0.73, length: 40,
                                   alignment: .quadratic(localControl: c))
            XCTAssertEqual(try JSONDecoder().decode(RoadSegment.self, from: JSONEncoder().encode(road)), road)
            let line = road.centerline
            let d = SIMD2<Float>(sin(road.rotation),cos(road.rotation))
            let n = SIMD2<Float>(-d.y,d.x)
            let control = line.start + (d*c.x+n*c.y)*40
            XCTAssertEqual(line.point(at: 0),road.position-d*20)
            XCTAssertEqual(line.point(at: 1),road.position+d*20)
            XCTAssertGreaterThanOrEqual(line.length,40)
            var previous = line.start
            var measured = 0.0
            for i in 1...2000 {
                let t = Float(i)/2000
                let a = line.start + (control-line.start)*t
                let b = control + (line.end-control)*t
                let p = a + (b-a)*t
                measured += Double(simd_distance(previous,p))
                previous = p
                if i % 200 == 0 {
                    XCTAssertLessThan(simd_distance(p,line.point(at: t)),0.0001)
                    XCTAssertEqual(line.distance(at: t),Float(measured),accuracy: 0.0002)
                    XCTAssertEqual(line.parameter(atDistance: Float(measured)),t,accuracy: 0.0001)
                    XCTAssertEqual(line.fraction(at: p),t,accuracy: 0.0001)
                    XCTAssertEqual(simd_length(line.tangent(at: t)),1,accuracy: 0.00001)
                    XCTAssertEqual(simd_dot(line.tangent(at: t),line.normal(at: t)),0,accuracy: 0.00001)
                }
            }
            for p: SIMD2<Float> in [[0,0],[50,10],[-10,30],[-100,-100]] {
                let best = simd_distance(line.closestPoint(to: p),p)
                for i in 0...200 {
                    XCTAssertLessThanOrEqual(best,simd_distance(line.point(at: Float(i)/200),p)+0.0001)
                }
            }
        }
    }

    func testQuadraticSubdivisionAndReversal() throws {
        var road = RoadSegment(rotation: 1.3, length: 60, alignment: .quadratic(localControl: [0.27,0.65]))
        let line = road.centerline
        road.rotation += .pi
        road.alignment = road.alignment.reversed
        XCTAssertNil(line.split(at: 0))
        XCTAssertNil(line.split(at: 1))
        for t: Float in [0.1,0.43,0.9] {
            let parts = try XCTUnwrap(line.split(at: t))
            XCTAssertEqual(parts.left.length+parts.right.length,line.length,accuracy: 0.0001)
            XCTAssertLessThan(simd_distance(parts.left.tangent(at: 1),parts.right.tangent(at: 0)),0.0001)
            for i in 0...100 {
                let u = Float(i)/100
                let point = u < t ? parts.left.point(at: u/t) : parts.right.point(at: (u-t)/(1-t))
                XCTAssertLessThan(simd_distance(point,line.point(at: u)),0.0001)
                XCTAssertLessThan(simd_distance(road.centerline.point(at: 1-u),line.point(at: u)),0.0001)
            }
        }
    }

    func testCurveOffsetLimitAndInvalidGeometry() {
        func valid(_ c: SIMD2<Float>, _ left: Float, _ right: Float) -> Bool {
            RoadSegment(length: 40, alignment: .quadratic(localControl: c)).centerline
                .supportsOffsets(leftWidth: left,rightWidth: right)
        }
        XCTAssertTrue(valid([0.5,1],12,9))
        XCTAssertFalse(valid([0.5,1],2,10))
        XCTAssertFalse(valid([0.5,-1],11,2))
        XCTAssertFalse(valid([1.2,0],0,0))
        XCTAssertFalse(valid([.nan,0],1,1))
        XCTAssertFalse(valid([0.5,0],-1,1))
        XCTAssertTrue(valid([0.5,0],20,20))
    }

    func testStraightCenterlineMatchesLegacyGeometry() {
        for angle: Float in [0, .pi/2, -.pi/3, .pi, 0.47] {
            let road = RoadSegment(position: [4,-7], rotation: angle, length: 38)
            let line = road.centerline
            let d = SIMD2<Float>(sin(angle),cos(angle))
            let start = road.position - d * 19
            let end = road.position + d * 19
            XCTAssertEqual(line.start,start)
            XCTAssertEqual(line.end,end)
            XCTAssertEqual(line.length,38)
            XCTAssertEqual(RoadPlanGeometry.make(from: road).centerline,[start,end])
            XCTAssertEqual(line.point(atDistance: 19),road.position)
            XCTAssertEqual(line.point(atDistance: -1),start)
            XCTAssertEqual(line.point(atDistance: 40),end)
            let n = line.normal(at: 0.5)
            XCTAssertEqual(simd_dot(line.tangent(at: 0.5),n),0,accuracy: 0.00001)
            XCTAssertEqual(simd_length(n),1,accuracy: 0.00001)
            XCTAssertLessThan(simd_distance(line.closestPoint(to: road.position + n * 8),road.position),0.00001)
        }
        let zero = RoadSegment(length: 0).centerline
        XCTAssertEqual(zero.closestPoint(to: [7,8]),zero.start)
    }

    func testLegacyAlignmentPreservesJunctionAndRealityKit() throws {
        var site = SiteScene(roads: [RoadSegment(length: 80), RoadSegment(rotation: .pi/2,length: 80)])
        _ = try XCTUnwrap(site.insertNode(.zero))
        let data = try JSONEncoder().encode(site)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String:Any])
        var roads = try XCTUnwrap(json["roads"] as? [[String:Any]])
        for i in roads.indices { XCTAssertNotNil(roads[i].removeValue(forKey: "alignment")) }
        json["roads"] = roads
        let old = try JSONDecoder().decode(SiteScene.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertTrue(old.roads.allSatisfy { $0.alignment == .straight })
        XCTAssertEqual(old,site)
        XCTAssertEqual(JunctionSurface(old),JunctionSurface(site))
        let builder = StreetSceneBuilder()
        let before = builder.makeScene(from: site)
        let after = builder.makeScene(from: old)
        for piece in JunctionSurface(site).pieces {
            let name = "Road-\(piece.id.uuidString)"
            let a = try XCTUnwrap(before.findEntity(named: name))
            let b = try XCTUnwrap(after.findEntity(named: name))
            XCTAssertEqual(a.position,b.position)
            XCTAssertEqual(a.visualBounds(relativeTo: a).extents,b.visualBounds(relativeTo: b).extents)
        }
    }

    func testDemoDetailsAndShortRoadMarkings() {
        let builder = StreetSceneBuilder()
        let root = builder.makeScene(from: UrbanScene.demo.embeddedAsSiteScene())
        for name in ["BenchLeg", "Shopfront", "SideGlazing", "CenterDash", "CycleLine", "Curb", "BayLine"] {
            XCTAssertNotNil(root.findEntity(named: name), name)
        }
        builder.replaceRoads(in: root, site: SiteScene(roads: [RoadSegment(length: 2)]))
        XCTAssertNil(root.findEntity(named: "CenterDash"))
        XCTAssertNil(root.findEntity(named: "BayLine"))
        XCTAssertNotNil(root.findEntity(named: "BenchLeg"))
    }

    func testLegacyAttachmentsMigrateInSpatialOrder() throws {
        let road = RoadSegment(rotation: 0.6, length: 80)
        let site = SiteScene(roads: [road])
        let encoder = JSONEncoder()
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: encoder.encode(site)) as? [String: Any])
        func decode() throws -> SiteScene {
            try JSONDecoder().decode(SiteScene.self, from: JSONSerialization.data(withJSONObject: json))
        }
        json.removeValue(forKey: "network")
        let free = try decode()
        XCTAssertEqual(free.roads, [road])
        try checkEndpoints(free)
        let nodes = [RoadNode(name: "Later", position: road.point(0.75)),
                     RoadNode(name: "Earlier", position: road.point(0.25))]
        let links: [[String: Any]] = [
            ["roadID": road.id.uuidString, "nodeID": nodes[0].id.uuidString, "fraction": 0.75],
            ["roadID": road.id.uuidString, "nodeID": nodes[1].id.uuidString, "fraction": 0.25]
        ]
        json["network"] = ["nodes": try JSONSerialization.jsonObject(with: encoder.encode(nodes)),
                           "attachments": links, "nextNumber": 3] as [String: Any]
        let migrated = try decode()
        XCTAssertEqual(migrated.roads.count, 3)
        XCTAssertEqual(migrated.roadNetwork.edge(road.id)?.end, nodes[1].id)
        XCTAssertEqual(Set(migrated.roadNetwork.edges.map(\.corridorID)), [road.id])
        try checkEndpoints(migrated)
        XCTAssertEqual(try JSONDecoder().decode(SiteScene.self, from: encoder.encode(migrated)), migrated)
    }

    func testChainThroughExistingNodesAndAtomicUndo() throws {
        let store = empty()
        let start = try XCTUnwrap(store.placeNode([30,0]))
        let end = try XCTUnwrap(store.placeNode([-30,0]))
        let second = try XCTUnwrap(store.placeNode([-10,0]))
        let first = try XCTUnwrap(store.placeNode([10,0]))
        let before = store.proposedScene
        let id = try XCTUnwrap(store.connectNodes(start,end))
        let after = store.proposedScene
        XCTAssertEqual(after.roadNetwork.edges.map(\.end), [first,second,end])
        XCTAssertTrue(after.roadNetwork.edges.allSatisfy { $0.corridorID == id })
        try checkEndpoints(after)
        XCTAssertNil(store.connectNodes(second,start))
        XCTAssertTrue(store.undo())
        XCTAssertEqual(store.proposedScene,before)
        XCTAssertTrue(store.redo())
        XCTAssertEqual(store.proposedScene,after)
    }

    func testShortSplitAndOverlappingMoveAreAtomic() throws {
        let road = RoadSegment(length: 80)
        var site = SiteScene(roads: [road])
        let before = site
        XCTAssertNil(site.insertNode(road.point(0.005)))
        XCTAssertEqual(site,before)
        let center = try XCTUnwrap(site.insertNode(.zero))
        let branch = try XCTUnwrap(site.insertNode([20,0]))
        _ = try XCTUnwrap(site.connect(center,branch))
        let connected = site
        XCTAssertFalse(site.reposition(branch,to: [0,20]))
        XCTAssertEqual(site,connected)
        try checkEndpoints(site)
    }

    func testLegacyAndBoundedPlacement() throws {
        let site = UrbanScene.demo.embeddedAsSiteScene()
        let data = try JSONEncoder().encode(site)
        var restored = try JSONDecoder().decode(SiteScene.self, from: data)
        XCTAssertTrue(restored.roadNetwork.visibleNodes.isEmpty)
        XCTAssertEqual(restored.roadNetwork.edges.count, 1)
        XCTAssertNil(restored.insertNode([.infinity, 0]))
        XCTAssertNil(restored.insertNode([site.boundary.bounds.maxX + 2,0]))
        XCTAssertEqual(restored,site)
    }

    func testMovingBranchReshapesAllThreeArms() throws {
        let main = RoadSegment(length: 80)
        var site = SiteScene(roads: [main])
        let joint = try XCTUnwrap(site.insertNode(.zero))
        let far = try XCTUnwrap(site.insertNode([30,0]))
        _ = try XCTUnwrap(site.connect(joint,far))
        XCTAssertTrue(site.reposition(joint,to: [4,10]))
        XCTAssertEqual(site.roadNetwork.node(joint)?.position,[4,10])
        XCTAssertEqual(site.roads.count, 3)
        XCTAssertLessThan(simd_distance(site.roads[0].point(0),main.point(0)),0.001)
        XCTAssertLessThan(simd_distance(site.roads[1].point(1),main.point(1)),0.001)
        XCTAssertLessThan(simd_distance(site.roads[2].point(1),[30,0]),0.001)
        try checkEndpoints(site)
    }

    private func checkEndpoints(_ site: SiteScene) throws {
        let net = site.roadNetwork
        XCTAssertEqual(net.edges.count, site.roads.count)
        for road in site.roads {
            let edge = try XCTUnwrap(net.edge(road.id))
            let start = try XCTUnwrap(net.node(edge.start))
            let end = try XCTUnwrap(net.node(edge.end))
            XCTAssertLessThan(simd_distance(start.position,road.point(0)),0.001)
            XCTAssertLessThan(simd_distance(end.position,road.point(1)),0.001)
        }
    }

    func testShortApproachMergesIntoPavement() throws {
        var site = SiteScene(roads: [RoadSegment(length: 80)])
        let joint = try XCTUnwrap(site.insertNode(.zero))
        let far = try XCTUnwrap(site.insertNode([2,0]))
        _ = try XCTUnwrap(site.connect(joint,far))
        let surface = JunctionSurface(site)
        XCTAssertFalse(surface.unsupported.contains(joint))
        XCTAssertEqual(site.roads.last?.length,2)
        XCTAssertEqual(surface.pieces.count,2)
        XCTAssertFalse(surface.curbs.isEmpty)
        try checkEndpoints(site)
    }

    func testAcuteAndShortJunctionsPartitionSurface() throws {
        for degrees: Float in [5,15,25,45,90,135] {
            var site = empty().proposedScene
            let joint = try XCTUnwrap(site.insertNode(.zero))
            let angle = degrees * .pi / 180
            for p: SIMD2<Float> in [[25,0],[25*cos(angle),25*sin(angle)]] {
                let end = try XCTUnwrap(site.insertNode(p))
                _ = try XCTUnwrap(site.connect(joint,end))
            }
            let original = site
            let surface = JunctionSurface(site)
            XCTAssertEqual(site,original)
            XCTAssertTrue(surface.unsupported.isEmpty)
            XCTAssertFalse(surface.curbs.isEmpty)
            assertPartition(surface)
        }
    }

    private func assertPartition(_ surface: JunctionSurface) {
        XCTAssertFalse(surface.faces.isEmpty)
        for (i,f) in surface.faces.enumerated() {
            let a = f.points[1]-f.points[0], b = f.points[2]-f.points[0]
            XCTAssertGreaterThan(a.x*b.y-a.y*b.x,0)
            for g in surface.faces.dropFirst(i+1) {
                let separated = [f,g].contains { face in
                    (0..<3).contains { k in
                        let edge = face.points[(k+1)%3]-face.points[k]
                        let n = simd_normalize(SIMD2<Float>(-edge.y,edge.x))
                        let x = f.points.map { simd_dot(n,$0) }
                        let y = g.points.map { simd_dot(n,$0) }
                        return x.max()! <= y.min()! + 0.0001 || y.max()! <= x.min()! + 0.0001
                    }
                }
                XCTAssertTrue(separated)
            }
        }
    }

    func testDisconnectedBendsKeepIndependentSurfaces() throws {
        var site = empty().proposedScene
        var firstFaces = [JunctionSurface.Face]()
        for offset: Float in [0,4] {
            let joint = try XCTUnwrap(site.insertNode([offset,offset]))
            for p: SIMD2<Float> in [[offset+20,offset],[offset,offset+20]] {
                let tip = try XCTUnwrap(site.insertNode(p))
                _ = try XCTUnwrap(site.connect(joint,tip))
            }
            let surface = JunctionSurface(site)
            if offset == 0 { firstFaces = surface.faces }
            else {
                XCTAssertEqual(surface.faces.filter { $0.node == joint }.count, firstFaces.count)
                XCTAssertEqual(surface.faces.filter { $0.node != joint }, firstFaces)
            }
        }
    }

    func testNearbyJunctionsShareShortLink() throws {
        var site = SiteScene(roads: [RoadSegment(length: 80)])
        for z: Float in [-3,3] {
            let id = try XCTUnwrap(site.insertNode([0,z]))
            let tip = try XCTUnwrap(site.insertNode([z*10,z]))
            _ = try XCTUnwrap(site.connect(id,tip))
        }
        let surface = JunctionSurface(site)
        XCTAssertTrue(surface.unsupported.isEmpty)
        XCTAssertEqual(surface.pieces.count,4)
        assertPartition(surface)
        XCTAssertNotNil(StreetSceneBuilder().makeScene(from: site).findEntity(named: "JunctionCurbs"))
    }
    private func empty() -> SceneStore {
        SceneStore(siteScene: SiteScene(urbanScene: UrbanScene(street: .defaultRoad, objects: [])))
    }

    func testConnectionHistoryAndIdentity() throws {
        let store = empty()
        let a = try XCTUnwrap(store.placeNode([-25,0]))
        let b = try XCTUnwrap(store.placeNode([25,0]))
        XCTAssertEqual(store.placeNode([-25,0]), a)
        let before = store.proposedScene
        let id = try XCTUnwrap(store.connectNodes(a,b))
        let after = store.proposedScene
        XCTAssertEqual(after.roadNetwork.edges.count, 1)
        XCTAssertNil(store.connectNodes(b,a))
        XCTAssertNil(store.connectNodes(a,a))
        XCTAssertNil(store.connectNodes(UUID(),a))
        XCTAssertFalse(store.rotateRoad(id: id, to: 0))
        XCTAssertTrue(store.undo())
        XCTAssertEqual(store.proposedScene,before)
        XCTAssertTrue(store.redo())
        XCTAssertEqual(store.proposedScene,after)
        XCTAssertEqual(try JSONDecoder().decode(SiteScene.self, from: JSONEncoder().encode(after)),after)
        store.deleteRoad(id)
        XCTAssertTrue(store.proposedScene.roadNetwork.edges.isEmpty)
        XCTAssertEqual(store.proposedScene.roadNetwork.nodes.count,2)
    }

    func testBranchThroughPlanAndRealityKit() throws {
        let road = RoadSegment(length: 80)
        let store = SceneStore(siteScene: SiteScene(roads: [road]))
        let point = try XCTUnwrap(store.proposedScene.nodeTarget([0.2,0], radius: 1))
        XCTAssertEqual(point,.zero)
        let a = try XCTUnwrap(store.placeNode(point))
        let b = try XCTUnwrap(store.placeNode([40,0]))
        let branch = try XCTUnwrap(store.connectNodes(a,b))
        let site = store.proposedScene
        let frame = SitePlanFrame(site: site, canvasSize: CGSize(width: 800,height: 600))
        XCTAssertEqual(PlanHitTester.hitTest(screenPoint: frame.viewport.screenPoint(for: point), in: frame),.node(a))
        let surface = frame.projection.surface
        XCTAssertEqual(surface.types[a],"Three-way")
        XCTAssertEqual(surface.pieces.count,3)
        XCTAssertTrue(surface.faces.contains(where: \.sidewalk))
        XCTAssertEqual(site.roads.first?.id,road.id)
        XCTAssertEqual(site.roads.prefix(2).reduce(Float.zero) { $0 + $1.length }, road.length)
        let root = StreetSceneBuilder().makeScene(from: site)
        XCTAssertNotNil(root.findEntity(named: "JunctionPavement"))
        XCTAssertNotNil(root.findEntity(named: "JunctionSidewalks"))
        store.setSidewalks(false, at: a)
        XCTAssertFalse(JunctionSurface(store.proposedScene).faces.contains(where: \.sidewalk))
        StreetSceneBuilder().replaceRoads(in: root, site: store.proposedScene)
        XCTAssertNil(root.findEntity(named: "JunctionSidewalks"))
        XCTAssertNotNil(root.findEntity(named: "JunctionPavement"))
        store.disconnect(a, road: branch)
        XCTAssertTrue(JunctionSurface(store.proposedScene).faces.isEmpty)
        StreetSceneBuilder().replaceRoads(in: root, site: store.proposedScene)
        XCTAssertNil(root.findEntity(named: "JunctionPavement"))
        XCTAssertEqual(root.findEntity(named: "Roads")?.children.count, 3)
        XCTAssertEqual(store.proposedScene.roads,site.roads)
        store.disconnect(a)
        XCTAssertNil(store.proposedScene.roadNetwork.node(a))
        XCTAssertTrue(store.undo())
        XCTAssertNotNil(store.proposedScene.roadNetwork.node(a))
    }

    func testExactCrossingAndSharedMovement() throws {
        let store = SceneStore(siteScene: SiteScene(roads: [
            RoadSegment(length: 80), RoadSegment(rotation: .pi/2,length: 80)
        ]))
        let p = try XCTUnwrap(store.proposedScene.nodeTarget([0.3,0.2],radius: 1))
        XCTAssertEqual(p,.zero)
        let id = try XCTUnwrap(store.placeNode(p))
        let site = store.proposedScene
        let surface = JunctionSurface(site)
        XCTAssertEqual(surface.types[id],"Four-way")
        XCTAssertEqual(surface.pieces.count,4)
        XCTAssertFalse(surface.faces.isEmpty)
        XCTAssertEqual(site.roadNetwork.links(id).count,4)
        XCTAssertEqual(Set(site.roadNetwork.edges.map(\.corridorID)).count,2)
        store.moveNode(id,to: [3,3])
        let moved = store.proposedScene
        XCTAssertEqual(moved.roadNetwork.node(id)?.position,[3,3])
        XCTAssertEqual(moved.roads.map(\.id),site.roads.map(\.id))
        XCTAssertEqual(moved.roadNetwork.nodes.filter { $0.id != id },site.roadNetwork.nodes.filter { $0.id != id })
        try checkEndpoints(moved)
        XCTAssertTrue(store.undo())
        XCTAssertEqual(store.proposedScene,site)
        XCTAssertTrue(store.redo())
        XCTAssertEqual(store.proposedScene,moved)
    }

    func testDragAndCollapse() throws {
        let store = empty()
        let a = try XCTUnwrap(store.placeNode(.zero))
        let b = try XCTUnwrap(store.placeNode([20,0]))
        let id = try XCTUnwrap(store.connectNodes(a,b))
        let original = store.proposedScene
        store.moveNode(b,to: [0.2,0])
        XCTAssertEqual(store.proposedScene,original)
        store.beginHistoryTransaction("Move node")
        for i in 1...10 { store.moveNode(b,to: [20,Float(i)]) }
        store.endHistoryTransaction()
        let road = try XCTUnwrap(store.road(with: id))
        XCTAssertLessThan(simd_distance(road.point(0),.zero),0.0001)
        XCTAssertLessThan(simd_distance(road.point(1),[20,10]),0.0001)
        XCTAssertTrue(store.undo())
        XCTAssertEqual(store.proposedScene,original)
    }
}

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

final class SiteBoundaryTests: XCTestCase {
    func testLegacySceneConversionCapturesRectangularContentBoundsAndMargin() {
        let street = StreetLayout(
            length: 10,
            vehicleLaneWidth: 1,
            parkingWidth: 1,
            bikeLaneWidth: 1,
            sidewalkWidth: 1
        )
        let scene = UrbanScene(
            street: street,
            objects: [
                UrbanObject(
                    kind: .building,
                    position: [2, 0, 3],
                    size: [4, 2, 6],
                    color: .warmBuilding
                )
            ]
        )

        let site = scene.embeddedAsSiteScene(boundaryMargin: 5)

        XCTAssertEqual(
            site.boundary.contentBounds,
            SiteBounds(minX: -4, maxX: 4, minZ: -5, maxZ: 6)
        )
        XCTAssertEqual(site.boundary.margin, 5)
        XCTAssertEqual(
            site.boundary.bounds,
            SiteBounds(minX: -9, maxX: 9, minZ: -10, maxZ: 11)
        )
        XCTAssertEqual(site.boundary.points.count, 4)
    }

    func testBoundaryIsCapturedOnceAndDoesNotAutoGrowAfterObjectEdits() {
        let site = UrbanScene.demo.embeddedAsSiteScene(boundaryMargin: 4)
        let initialBoundary = site.boundary
        var editedSite = site

        editedSite.objects.append(
            UrbanObject(
                kind: .building,
                position: [500, 0, 500],
                size: [20, 20, 20],
                color: .coolBuilding
            )
        )

        XCTAssertEqual(editedSite.boundary, initialBoundary)
    }

    func testBoundaryRoundTripsThroughCodableStorage() throws {
        let site = UrbanScene.demo.embeddedAsSiteScene(boundaryMargin: 7.5)

        let data = try JSONEncoder().encode(site)
        let decoded = try JSONDecoder().decode(SiteScene.self, from: data)

        XCTAssertEqual(decoded.boundary, site.boundary)
    }

    func testLegacyPolygonStorageDecodesIntoSiteBoundary() throws {
        let legacyPolygon = PlanPolygon(
            points: [[-4, -2], [6, -2], [6, 8], [-4, 8]]
        )
        let data = try JSONEncoder().encode(legacyPolygon)
        let decoded = try JSONDecoder().decode(SiteBoundary.self, from: data)

        XCTAssertEqual(
            decoded.contentBounds,
            SiteBounds(minX: -4, maxX: 6, minZ: -2, maxZ: 8)
        )
        XCTAssertEqual(decoded.margin, 0)
    }
}

@MainActor
final class SitePresentationStoreTests: XCTestCase {
    func testViewingScaleLabelsAndControlBoundaries() {
        XCTAssertEqual(SiteViewingScale.half.label, "0.5x")
        XCTAssertEqual(SiteViewingScale.standard.label, "1.0x")
        XCTAssertEqual(SiteViewingScale.double.label, "2.0x")

        XCTAssertFalse(SiteViewingScale.half.canDecrease)
        XCTAssertTrue(SiteViewingScale.half.canIncrease)
        XCTAssertTrue(SiteViewingScale.standard.canDecrease)
        XCTAssertTrue(SiteViewingScale.standard.canIncrease)
        XCTAssertTrue(SiteViewingScale.double.canDecrease)
        XCTAssertFalse(SiteViewingScale.double.canIncrease)
    }

    func testViewingScaleUsesDiscreteHalfStandardAndDoubleSteps() {
        let store = SitePresentationStore()

        XCTAssertEqual(store.viewingScale, .standard)
        store.decreaseScale()
        XCTAssertEqual(store.viewingScale, .half)
        store.increaseScale()
        XCTAssertEqual(store.viewingScale, .standard)
        store.increaseScale()
        XCTAssertEqual(store.viewingScale, .double)
        store.increaseScale()
        XCTAssertEqual(store.viewingScale, .double)
    }

    func testViewingScaleIsPresentationOnly() {
        let sceneStore = SceneStore()
        let originalScene = sceneStore.proposedScene
        let presentationStore = SitePresentationStore()

        presentationStore.setViewingScale(.double)

        XCTAssertEqual(presentationStore.viewingScale.rawValue, 2)
        XCTAssertEqual(sceneStore.proposedScene, originalScene)
        XCTAssertFalse(sceneStore.canUndo)
    }
}

final class SitePresentationScaleSolverTests: XCTestCase {
    func testSolverMapsDiscreteViewingScaleToRealityKitRootScale() {
        XCTAssertEqual(
            SitePresentationScaleSolver.rootScale(for: .half),
            SIMD3<Float>(repeating: 0.05)
        )
        XCTAssertEqual(
            SitePresentationScaleSolver.rootScale(for: .standard),
            SIMD3<Float>(repeating: 0.10)
        )
        XCTAssertEqual(
            SitePresentationScaleSolver.rootScale(for: .double),
            SIMD3<Float>(repeating: 0.20)
        )
    }
}

@MainActor
final class SceneRuntimePresentationIntegrationTests: XCTestCase {
    func testViewingScaleChangesOnlyRealityKitRootPresentationTransform() {
        let site = UrbanScene.demo.embeddedAsSiteScene()
        let runtime = SceneRuntime(assetStore: ImportedAssetStore())
        let root = runtime.buildScene(from: site)
        let child = Entity()
        child.position = [1, 2, 3]
        child.scale = [2, 3, 4]
        root.addChild(child)
        let originalRootPosition = root.position
        let originalChildPosition = child.position
        let originalChildScale = child.scale

        runtime.updatePresentationScale(.double)

        XCTAssertEqual(
            root.scale,
            SitePresentationScaleSolver.rootScale(for: .double)
        )
        XCTAssertEqual(root.position, originalRootPosition)
        XCTAssertEqual(child.position, originalChildPosition)
        XCTAssertEqual(child.scale, originalChildScale)
        XCTAssertEqual(site.extractingUrbanScene(), UrbanScene.demo)
    }

    func testChangingPresentationScaleDoesNotCreateSceneHistory() {
        let sceneStore = SceneStore()
        let runtime = SceneRuntime(assetStore: ImportedAssetStore())
        _ = runtime.buildScene(from: sceneStore.proposedScene)
        let originalScene = sceneStore.proposedScene

        runtime.updatePresentationScale(.half)

        XCTAssertEqual(sceneStore.proposedScene, originalScene)
        XCTAssertFalse(sceneStore.canUndo)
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

final class SiteBoundaryResizeSolverTests: XCTestCase {
    private let boundary = SiteBoundary(
        contentBounds: SiteBounds(minX: 0, maxX: 10, minZ: 0, maxZ: 20),
        margin: 1
    )

    func testRightHandleChangesOnlyTheRightEdgeAndPreservesMargin() {
        let result = SiteBoundaryResizeSolver.resolve(
            boundary: boundary,
            handle: .right,
            currentPoint: [15, 10]
        )

        XCTAssertEqual(result.margin, 1)
        XCTAssertEqual(
            result.bounds,
            SiteBounds(minX: -1, maxX: 15, minZ: -1, maxZ: 21)
        )
    }

    func testCornerResizeChangesTwoEdges() {
        let result = SiteBoundaryResizeSolver.resolve(
            boundary: boundary,
            handle: .topLeft,
            currentPoint: [-4, 25]
        )

        XCTAssertEqual(
            result.bounds,
            SiteBounds(minX: -4, maxX: 11, minZ: -1, maxZ: 25)
        )
    }

    func testResizeClampsToMinimumContentSize() {
        let result = SiteBoundaryResizeSolver.resolve(
            boundary: boundary,
            handle: .right,
            currentPoint: [-100, 10]
        )

        XCTAssertEqual(result.contentBounds.width, 1, accuracy: 0.0001)
        XCTAssertEqual(result.bounds.width, 3, accuracy: 0.0001)
    }

    func testHandleHitTestingUsesPlanViewportCoordinates() {
        let viewport = PlanViewport(
            bounds: PlanBounds(minX: -1, maxX: 11, minZ: -1, maxZ: 21),
            canvasSize: CGSize(width: 240, height: 240),
            padding: 0
        )
        let screenPoint = viewport.screenPoint(
            for: SiteBoundaryHandle.topRight.worldPoint(in: boundary.bounds)
        )

        XCTAssertEqual(
            SiteBoundaryResizeSolver.hitTest(
                screenPoint: screenPoint,
                boundary: boundary,
                viewport: viewport
            ),
            .topRight
        )
    }
}

@MainActor
final class BasePlateIntegrationTests: XCTestCase {
    func testSceneBuilderCreatesPlateFromCanonicalBoundary() {
        let boundary = SiteBoundary(
            contentBounds: SiteBounds(minX: -10, maxX: 30, minZ: -5, maxZ: 15),
            margin: 2
        )
        let site = SiteScene(boundary: boundary, roads: [], urbanScene: UrbanScene(
            street: UrbanScene.demo.street,
            objects: []
        ))

        let root = StreetSceneBuilder().makeScene(from: site)
        let surface = root
            .findEntity(named: "BasePlate")?
            .findEntity(named: "BasePlateSurface")

        guard let surface else {
            XCTFail("Expected a generated base plate surface")
            return
        }

        XCTAssertEqual(surface.position.x, 10, accuracy: 0.0001)
        XCTAssertEqual(surface.position.z, 5, accuracy: 0.0001)
    }

    func testReplacingBoundaryRebuildsPlateWithoutChangingSceneObjects() {
        let initialBoundary = SiteBoundary(
            contentBounds: SiteBounds(minX: 0, maxX: 10, minZ: 0, maxZ: 10),
            margin: 1
        )
        let updatedBoundary = SiteBoundary(
            contentBounds: SiteBounds(minX: -10, maxX: 30, minZ: -20, maxZ: 20),
            margin: 2
        )
        let object = UrbanScene.demo.objects[0]
        let site = SiteScene(
            boundary: initialBoundary,
            roads: [],
            urbanScene: UrbanScene(
                street: UrbanScene.demo.street,
                objects: [object]
            )
        )
        let root = StreetSceneBuilder().makeScene(from: site)
        let builder = StreetSceneBuilder()

        builder.replaceBasePlate(in: root, boundary: updatedBoundary)

        let surface = root
            .findEntity(named: "BasePlate")?
            .findEntity(named: "BasePlateSurface")
        guard let surface else {
            XCTFail("Expected the replacement base plate surface")
            return
        }

        XCTAssertEqual(surface.position.x, 10, accuracy: 0.0001)
        XCTAssertEqual(surface.position.z, 0, accuracy: 0.0001)
        XCTAssertNotNil(root.findEntity(named: object.kind.rawValue + "-" + object.id.uuidString))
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

    func testRotationHandleSitsBeyondPositiveEndAndAwayFromRoadAxis() {
        let road = RoadSegment(
            position: [3, 7],
            rotation: 0,
            length: 12
        )
        let geometry = RoadPlanGeometry.make(from: road)
        let endpoint = geometry.centerline[1]
        let handleOffset = geometry.rotationHandlePoint - endpoint
        let direction = geometry.centerline[1] - geometry.centerline[0]

        XCTAssertEqual(simd_dot(handleOffset, direction), 36, accuracy: 0.0001)
        XCTAssertNotEqual(geometry.rotationHandlePoint, endpoint)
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

final class RoadRotationSolverTests: XCTestCase {
    func testPositiveQuarterTurnFollowsRealityKitYRotation() {
        let angle = RoadRotationSolver.signedAngle(
            from: [0, 1],
            to: [1, 0]
        )

        XCTAssertEqual(angle, .pi / 2, accuracy: 0.0001)
    }

    func testNegativeQuarterTurnIsSigned() {
        let angle = RoadRotationSolver.signedAngle(
            from: [0, 1],
            to: [-1, 0]
        )

        XCTAssertEqual(angle, -.pi / 2, accuracy: 0.0001)
    }

    func testDegeneratePointerVectorProducesNoRotationDelta() {
        XCTAssertEqual(
            RoadRotationSolver.signedAngle(from: .zero, to: [1, 0]),
            0,
            accuracy: 0.0001
        )
        XCTAssertEqual(
            RoadRotationSolver.signedAngle(from: [0, 1], to: .zero),
            0,
            accuracy: 0.0001
        )
    }

    func testResolveAddsPointerDeltaToInitialRotation() {
        let resolved = RoadRotationSolver.resolve(
            initialRotation: .pi / 4,
            center: .zero,
            startPoint: [0, 1],
            currentPoint: [1, 0]
        )

        XCTAssertEqual(resolved, 3 * .pi / 4, accuracy: 0.0001)
    }

    func testResolveUsesShortestSignedPathAcrossAngleWrap() {
        let startAngle = Float.pi - 0.02
        let currentAngle = -Float.pi + 0.02
        let startPoint = SIMD2<Float>(sin(startAngle), cos(startAngle))
        let currentPoint = SIMD2<Float>(sin(currentAngle), cos(currentAngle))

        let delta = RoadRotationSolver.resolve(
            initialRotation: 0,
            center: .zero,
            startPoint: startPoint,
            currentPoint: currentPoint
        )

        XCTAssertEqual(delta, 0.04, accuracy: 0.0001)
    }
}

final class RoadConstructionSolverTests: XCTestCase {
    func testResolveStraightRoadFromStartAndEndPoints() {
        let result = RoadConstructionSolver.resolve(
            startPoint: [1, 2],
            endPoint: [11, 2]
        )

        XCTAssertEqual(result?.startPoint, [1, 2])
        XCTAssertEqual(result?.endPoint, [11, 2])
        XCTAssertEqual(result?.position, [6, 2])
        XCTAssertEqual(result?.length ?? 0, 10, accuracy: 0.0001)
        XCTAssertEqual(result?.rotation ?? 0, .pi / 2, accuracy: 0.0001)
    }

    func testResolveRejectsNonFinitePoints() {
        XCTAssertEqual(
            RoadConstructionSolver.validationError(
                startPoint: [.infinity, 0],
                endPoint: [1, 1]
            ),
            .nonFinitePoint
        )
        XCTAssertNil(
            RoadConstructionSolver.resolve(
                startPoint: [.infinity, 0],
                endPoint: [1, 1]
            )
        )
    }

    func testResolveRejectsRoadBelowMinimumLength() {
        let error = RoadConstructionSolver.validationError(
            startPoint: .zero,
            endPoint: [0.25, 0],
            minimumLength: 1
        )

        guard case .tooShort(let actual, let minimum) = error else {
            return XCTFail("Expected too-short validation")
        }

        XCTAssertEqual(actual, 0.25, accuracy: 0.0001)
        XCTAssertEqual(minimum, 1, accuracy: 0.0001)
        XCTAssertNil(
            RoadConstructionSolver.resolve(
                startPoint: .zero,
                endPoint: [0.25, 0],
                minimumLength: 1
            )
        )
    }

    func testMakeRoadRejectsNonFiniteElevation() {
        XCTAssertEqual(
            RoadConstructionSolver.validationError(
                for: RoadSegment(elevation: .infinity)
            ),
            .nonFiniteElevation
        )
        XCTAssertNil(
            RoadConstructionSolver.makeRoad(
                startPoint: .zero,
                endPoint: [0, 10],
                elevation: .nan
            )
        )
    }

    func testMakeRoadPreservesStableIDElevationAndCrossSection() {
        let id = UUID()
        let crossSection = StreetLayout(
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
                parkingWidth: 1,
                sidewalkWidth: 2
            )
        )

        let road = RoadConstructionSolver.makeRoad(
            id: id,
            startPoint: [-4, 3],
            endPoint: [4, 3],
            elevation: 0.75,
            crossSection: crossSection
        )

        XCTAssertEqual(road?.id, id)
        XCTAssertEqual(road?.elevation, 0.75)
        XCTAssertEqual(road?.crossSection, crossSection)
        XCTAssertEqual(road?.length ?? 0, 8, accuracy: 0.0001)
    }

    func testConstructionDefaultsAreSharedWithDemoRoad() {
        XCTAssertEqual(RoadConstructionDefaults.defaultCrossSection, .defaultRoad)
        XCTAssertEqual(UrbanScene.demo.street, .defaultRoad)
    }
}

final class RoadSnapSolverTests: XCTestCase {
    private let viewport = PlanViewport(
        bounds: PlanBounds(minX: -10, maxX: 10, minZ: -10, maxZ: 10),
        canvasSize: CGSize(width: 200, height: 200),
        padding: 0
    )

    func testEndpointWithinThresholdSnapsToRoadEndpoint() {
        let road = RoadSegment(position: .zero, length: 20)

        let candidate = RoadSnapSolver.resolve(
            pointer: [0, 11],
            roads: [road],
            viewport: viewport
        )

        XCTAssertEqual(
            candidate?.target,
            .roadEndpoint(road.id, .positive)
        )
        XCTAssertEqual(candidate?.position, [0, 10])
        XCTAssertEqual(candidate?.label, "Connect to Road 1")
    }

    func testPointerOutsideThresholdDoesNotSnap() {
        let road = RoadSegment(position: .zero, length: 20)

        XCTAssertNil(
            RoadSnapSolver.resolve(
                pointer: [0, 13],
                roads: [road],
                viewport: viewport
            )
        )
    }

    func testInteriorPointerSnapsToExistingRoadCenterline() {
        let road = RoadSegment(position: .zero, length: 20)

        let candidate = RoadSnapSolver.resolve(
            pointer: [1, 0],
            roads: [road],
            viewport: viewport
        )

        XCTAssertEqual(candidate?.target, .roadCenterline(road.id))
        XCTAssertEqual(candidate?.position, [0, 0])
    }

    func testScreenRelativeThresholdChangesWithViewportScale() {
        let road = RoadSegment(position: .zero, length: 20)
        let zoomedOutViewport = PlanViewport(
            bounds: PlanBounds(minX: -20, maxX: 20, minZ: -20, maxZ: 20),
            canvasSize: CGSize(width: 200, height: 200),
            padding: 0
        )

        let worldPointer: SIMD2<Float> = [3, 0]
        XCTAssertNil(
            RoadSnapSolver.resolve(
                pointer: worldPointer,
                roads: [road],
                viewport: viewport
            )
        )
        XCTAssertNotNil(
            RoadSnapSolver.resolve(
                pointer: worldPointer,
                roads: [road],
                viewport: zoomedOutViewport
            )
        )
    }

    func testIntersectionNodeTakesPriorityOverNearbyRoadEndpoint() {
        let road = RoadSegment(position: .zero, length: 20)
        let node = RoadNode(
            name: "Node 1",
            position: [0, 10]
        )

        let candidate = RoadSnapSolver.resolve(
            pointer: [0, 10],
            roads: [road],
            nodes: [node],
            viewport: viewport
        )

        XCTAssertEqual(candidate?.target, .node(node.id))
        XCTAssertEqual(candidate?.label, "Connect to Node 1")
        XCTAssertNil(candidate?.roadID)
        XCTAssertEqual(candidate?.nodeID, node.id)
    }

    func testActiveSnapUsesExitThresholdToPreventJitter() {
        let road = RoadSegment(position: .zero, length: 20)
        let initial = RoadSnapSolver.resolve(
            pointer: [0, 10],
            roads: [road],
            viewport: viewport
        )!

        let stillSnapped = RoadSnapSolver.resolve(
            pointer: [0, 13],
            roads: [road],
            viewport: viewport,
            activeCandidate: initial
        )
        XCTAssertEqual(stillSnapped?.target, initial.target)

        XCTAssertNil(
            RoadSnapSolver.resolve(
                pointer: [0, 14],
                roads: [road],
                viewport: viewport,
                activeCandidate: initial
            )
        )
    }

    func testPreviewKeepsRawPointerSeparateFromSnappedPoint() {
        let road = RoadSegment(position: .zero, length: 20)
        let candidate = RoadSnapSolver.resolve(
            pointer: [0, 10],
            roads: [road],
            viewport: viewport
        )!
        var session = RoadConstructionSession(startPoint: .zero)

        session.updateCurrentPoint([0, 11], snappedTo: candidate)

        XCTAssertEqual(session.rawCurrentPoint, [0, 11])
        XCTAssertEqual(session.currentPoint, [0, 10])
        XCTAssertEqual(session.snapCandidate, candidate)
    }

    func testNodesCanReceiveStableDrawingOrderNames() {
        let first = RoadNode(position: .zero, drawingOrder: 1)
        let second = RoadNode(position: [1, 1], drawingOrder: 2)

        XCTAssertEqual(first.name, "Node 1")
        XCTAssertEqual(second.name, "Node 2")
    }
}

@MainActor
final class RoadConstructionSessionTests: XCTestCase {
    func testSessionStartsInvalidAndProducesPreviewAfterUpdate() {
        let id = UUID()
        var session = RoadConstructionSession(
            id: id,
            startPoint: [2, 4]
        )

        XCTAssertFalse(session.canCommit)
        XCTAssertNotNil(session.validationError)

        session.updateCurrentPoint([2, 14])

        XCTAssertTrue(session.canCommit)
        XCTAssertEqual(session.preview?.id, id)
        XCTAssertEqual(session.preview?.position, [2, 9])
        XCTAssertEqual(session.preview?.length ?? 0, 10, accuracy: 0.0001)
        XCTAssertEqual(session.preview?.rotation ?? 0, 0, accuracy: 0.0001)
    }

    func testSessionTracksRepeatedPointerUpdates() {
        var session = RoadConstructionSession(startPoint: [0, 0])

        session.updateCurrentPoint([0, 4])
        XCTAssertEqual(session.preview?.length ?? 0, 4, accuracy: 0.0001)

        session.updateCurrentPoint([0, 12])
        XCTAssertEqual(session.preview?.length ?? 0, 12, accuracy: 0.0001)
        XCTAssertEqual(session.preview?.position, [0, 6])
    }

    func testSessionDoesNotMutateSceneStore() {
        let store = SceneStore(scene: UrbanScene.demo)
        let original = store.proposedScene
        var session = RoadConstructionSession(startPoint: .zero)

        session.updateCurrentPoint([0, 10])

        XCTAssertNotNil(session.preview)
        XCTAssertEqual(store.proposedScene, original)
        XCTAssertFalse(store.canUndo)
    }
}

final class SitePlanRoadConstructionTests: XCTestCase {
    func testCanvasPointsConvertToWorldPointsBeforePreviewResolution() {
        let viewport = PlanViewport(
            bounds: PlanBounds(minX: -20, maxX: 20, minZ: -20, maxZ: 20),
            canvasSize: CGSize(width: 400, height: 400),
            padding: 0
        )
        let startWorld: SIMD2<Float> = [-8, 3]
        let endWorld: SIMD2<Float> = [8, 3]
        var session = RoadConstructionSession(
            startPoint: viewport.worldPoint(
                from: viewport.screenPoint(for: startWorld)
            )
        )

        session.updateCurrentPoint(
            viewport.worldPoint(from: viewport.screenPoint(for: endWorld))
        )

        XCTAssertEqual(session.preview?.position, [0, 3])
        XCTAssertEqual(session.preview?.length ?? 0, 16, accuracy: 0.0001)
        XCTAssertEqual(session.preview?.rotation ?? 0, .pi / 2, accuracy: 0.0001)
    }

    func testDrawRoadModeIsExplicitAndDoesNotChangeSelectionMode() {
        XCTAssertEqual(SitePlanInteractionMode.select, .select)
        XCTAssertNotEqual(SitePlanInteractionMode.select, .drawRoad)
        XCTAssertTrue(SitePlanInteractionMode.select.allowsRoadEditor)
        XCTAssertFalse(SitePlanInteractionMode.drawRoad.allowsRoadEditor)
    }
}

final class SitePlanRotationInteractionTests: XCTestCase {
    func testRotationSessionResolvesPointerMovementAroundRoadCenter() {
        let roadID = UUID()
        let session = SitePlanRotationSession(
            roadID: roadID,
            viewport: PlanViewport(
                bounds: PlanBounds(minX: -10, maxX: 10, minZ: -10, maxZ: 10),
                canvasSize: CGSize(width: 200, height: 200),
                padding: 0
            ),
            center: .zero,
            startWorldPoint: [0, 1],
            initialRotation: .pi / 4
        )

        XCTAssertEqual(
            session.rotation(at: [1, 0]),
            3 * .pi / 4,
            accuracy: 0.0001
        )
    }

    func testRotationHandleHitRequiresTheRoadToBeSelected() {
        let road = RoadSegment(position: .zero, length: 20)
        let site = SiteScene(
            boundary: SiteBoundary(
                contentBounds: SiteBounds(
                    minX: -30,
                    maxX: 30,
                    minZ: -30,
                    maxZ: 30
                )
            ),
            roads: [road],
            urbanScene: UrbanScene(street: road.crossSection, objects: [])
        )
        let frame = SitePlanFrame(
            site: site,
            canvasSize: CGSize(width: 300, height: 300)
        )
        let geometry = frame.projection.roads[0]
        let handlePoint = frame.viewport.screenPoint(
            for: geometry.rotationHandlePoint
        )

        XCTAssertEqual(
            PlanHitTester.hitTest(
                screenPoint: handlePoint,
                in: frame,
                selection: .road(road.id)
            ),
            .roadRotation(road.id)
        )
        XCTAssertEqual(
            PlanHitTester.hitTest(
                screenPoint: handlePoint,
                in: frame,
                selection: nil
            ),
            .empty
        )
    }

    func testProjectionBoundsIncludeTheRotationHandle() {
        let road = RoadSegment(position: .zero, length: 20)
        let site = SiteScene(
            boundary: SiteBoundary(
                contentBounds: SiteBounds(
                    minX: -5,
                    maxX: 5,
                    minZ: -5,
                    maxZ: 5
                )
            ),
            roads: [road],
            urbanScene: UrbanScene(street: road.crossSection, objects: [])
        )

        let projection = SitePlanProjection.make(from: site)
        let handle = projection.roads[0].rotationHandlePoint

        XCTAssertGreaterThanOrEqual(handle.x, projection.bounds.minX)
        XCTAssertLessThanOrEqual(handle.x, projection.bounds.maxX)
        XCTAssertGreaterThanOrEqual(handle.y, projection.bounds.minZ)
        XCTAssertLessThanOrEqual(handle.y, projection.bounds.maxZ)
    }

    func testPositiveRoadEndRemainsAResizeHandle() {
        let road = RoadSegment(position: .zero, length: 20)
        let site = SiteScene(
            boundary: SiteBoundary(
                contentBounds: SiteBounds(
                    minX: -30,
                    maxX: 30,
                    minZ: -30,
                    maxZ: 30
                )
            ),
            roads: [road],
            urbanScene: UrbanScene(street: road.crossSection, objects: [])
        )
        let frame = SitePlanFrame(
            site: site,
            canvasSize: CGSize(width: 300, height: 300)
        )
        let endpoint = frame.viewport.screenPoint(
            for: frame.projection.roads[0].centerline[1]
        )

        XCTAssertEqual(
            PlanHitTester.hitTest(
                screenPoint: endpoint,
                in: frame,
                selection: .road(road.id)
            ),
            .roadEnd(road.id, .positive)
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
        let viewport = PlanViewport(
            bounds: bounds,
            canvasSize: CGSize(width: 800, height: 600),
            padding: 20
        )
        let worldPoint: SIMD2<Float> = [2.5, -7]

        let screenPoint = viewport.screenPoint(for: worldPoint)
        let roundTrip = viewport.worldPoint(from: screenPoint)

        XCTAssertEqual(roundTrip.x, worldPoint.x, accuracy: 0.0001)
        XCTAssertEqual(roundTrip.y, worldPoint.y, accuracy: 0.0001)
    }

    func testWorldBoundsMapToFittedPlanEdges() {
        let viewport = PlanViewport(
            bounds: bounds,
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
            bounds: bounds,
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
            bounds: PlanBounds(minX: 0, maxX: 0, minZ: 0, maxZ: 0),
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

    func testPlanFrameFitsALargerBoundaryByReducingWorldToScreenScale() {
        let smallSite = SiteScene(
            boundary: SiteBoundary(
                contentBounds: SiteBounds(minX: 0, maxX: 10, minZ: 0, maxZ: 10)
            ),
            roads: [],
            urbanScene: UrbanScene(street: UrbanScene.demo.street, objects: [])
        )
        let largeSite = SiteScene(
            boundary: SiteBoundary(
                contentBounds: SiteBounds(minX: 0, maxX: 100, minZ: 0, maxZ: 100)
            ),
            roads: [],
            urbanScene: UrbanScene(street: UrbanScene.demo.street, objects: [])
        )
        let smallFrame = SitePlanFrame(
            site: smallSite,
            canvasSize: CGSize(width: 500, height: 500)
        )
        let largeFrame = SitePlanFrame(
            site: largeSite,
            canvasSize: CGSize(width: 500, height: 500)
        )

        let smallWidth = smallFrame.viewport.screenPoint(for: [10, 0]).x
            - smallFrame.viewport.screenPoint(for: [0, 0]).x
        let largeWidth = largeFrame.viewport.screenPoint(for: [10, 0]).x
            - largeFrame.viewport.screenPoint(for: [0, 0]).x

        XCTAssertGreaterThan(smallWidth, 0)
        XCTAssertEqual(largeWidth, smallWidth / 10, accuracy: 0.0001)
    }

    func testFrameCanFreezeViewportWhileProjectedGeometryChanges() {
        let object = UrbanObject(
            kind: .building,
            position: [0, 0, 0],
            size: [4, 4, 4],
            color: .warmBuilding
        )
        let initialSite = SiteScene(
            urbanScene: UrbanScene(
                street: UrbanScene.demo.street,
                objects: [object]
            )
        )
        let initialFrame = SitePlanFrame(
            site: initialSite,
            canvasSize: CGSize(width: 500, height: 500)
        )

        var movedSite = initialSite
        movedSite.objects[0].position = [100, 0, 100]
        let movedFrame = SitePlanFrame(
            site: movedSite,
            canvasSize: CGSize(width: 500, height: 500),
            viewport: initialFrame.viewport
        )

        XCTAssertNotEqual(
            movedFrame.projection.bounds,
            initialFrame.projection.bounds
        )
        XCTAssertEqual(movedFrame.viewport, initialFrame.viewport)
        XCTAssertEqual(
            movedFrame.viewport.screenPoint(for: [0, 0]),
            initialFrame.viewport.screenPoint(for: [0, 0])
        )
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

final class SitePlanGesturePolicyTests: XCTestCase {
    func testSmallPointerMovementRemainsASelectionTap() {
        XCTAssertFalse(
            SitePlanGesturePolicy.hasPassedManipulationThreshold(
                CGSize(width: 2.9, height: 0)
            )
        )
        XCTAssertFalse(
            SitePlanGesturePolicy.hasPassedManipulationThreshold(
                CGSize(width: 0, height: 2.9)
            )
        )
    }

    func testThreePointMovementStartsManipulation() {
        XCTAssertTrue(
            SitePlanGesturePolicy.hasPassedManipulationThreshold(
                CGSize(width: 3, height: 0)
            )
        )
        XCTAssertTrue(
            SitePlanGesturePolicy.hasPassedManipulationThreshold(
                CGSize(width: 0, height: -3)
            )
        )
    }

    func testNonFiniteMovementNeverStartsManipulation() {
        XCTAssertFalse(
            SitePlanGesturePolicy.hasPassedManipulationThreshold(
                CGSize(width: CGFloat.infinity, height: 0)
            )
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
        let definition = testUSDZ
        let object = UrbanObject(
            kind: .apartmentBlock,
            assetID: definition.id,
            position: .zero,
            size: definition.defaultSize * 2,
            color: definition.defaultColor
        )

        let base = VisualSizingPolicy.baseSize(for: object, definitions: [definition])
        XCTAssertEqual(base, definition.defaultSize)
        XCTAssertEqual(VisualSizingPolicy.scale(for: object.size, relativeTo: base), [2, 2, 2])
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

        // Widening X alone leaves the smallest dimension at four metres.
        XCTAssertEqual(xPositive.position.x, 4.32, accuracy: 0.0001)
        AxisGizmoBuilder.updateScaleHandles(
            in: gizmo, objectSize: [8, 8, 8], objectRotation: 0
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
        let localX = SIMD3<Float>(cos(object.rotation), 0, -sin(object.rotation))
        for distance: Float in [0.25, 0.5, 1] {
            let delta = localX * distance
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

    func testBoundaryUpdateChangesProposedSceneAndSupportsUndo() {
        let store = SceneStore()
        let originalBoundary = store.proposedScene.boundary
        let updatedBoundary = SiteBoundary(
            contentBounds: SiteBounds(minX: -50, maxX: 50, minZ: -40, maxZ: 40),
            margin: 3
        )

        XCTAssertTrue(store.updateBoundary(updatedBoundary))
        XCTAssertEqual(store.proposedScene.boundary, updatedBoundary)
        XCTAssertEqual(store.originalScene.boundary, originalBoundary)
        XCTAssertTrue(store.undo())
        XCTAssertEqual(store.proposedScene.boundary, originalBoundary)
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

    func testRotatingRoadUpdatesOnlyProposedCanonicalRoadAndSupportsUndoRedo() {
        let store = SceneStore(scene: UrbanScene.demo)
        let road = store.proposedScene.roads[0]
        let originalRoad = road
        let originalScene = store.originalScene

        XCTAssertTrue(store.rotateRoad(id: road.id, to: .pi / 3))

        let updatedRoad = store.road(with: road.id)
        XCTAssertEqual(updatedRoad?.rotation ?? 0, .pi / 3, accuracy: 0.0001)
        XCTAssertEqual(updatedRoad?.position, originalRoad.position)
        XCTAssertEqual(updatedRoad?.length, originalRoad.length)
        XCTAssertEqual(updatedRoad?.elevation, originalRoad.elevation)
        XCTAssertEqual(updatedRoad?.crossSection, originalRoad.crossSection)
        XCTAssertEqual(store.originalScene, originalScene)

        XCTAssertTrue(store.undo())
        XCTAssertEqual(store.road(with: road.id), originalRoad)
        XCTAssertTrue(store.redo())
        XCTAssertEqual(
            store.road(with: road.id)?.rotation ?? 0,
            .pi / 3,
            accuracy: 0.0001
        )
    }

    func testRotatingRoadRejectsNonFiniteAnglesAndUnknownRoads() {
        let store = SceneStore(scene: UrbanScene.demo)
        let original = store.proposedScene

        XCTAssertFalse(store.rotateRoad(id: UUID(), to: 0.5))
        XCTAssertFalse(store.rotateRoad(id: original.roads[0].id, to: .infinity))
        XCTAssertEqual(store.proposedScene, original)
        XCTAssertFalse(store.canUndo)
    }

    func testRotatedCanonicalRoadFeedsRotatedPlanGeometry() {
        let store = SceneStore(scene: UrbanScene.demo)
        let roadID = store.proposedScene.roads[0].id

        XCTAssertTrue(store.rotateRoad(id: roadID, to: .pi / 2))
        guard let road = store.road(with: roadID) else {
            XCTFail("Expected the canonical road to remain available")
            return
        }

        let geometry = RoadPlanGeometry.make(from: road)
        let direction = geometry.centerline[1] - geometry.centerline[0]

        XCTAssertEqual(direction.x, road.length, accuracy: 0.0001)
        XCTAssertEqual(direction.y, 0, accuracy: 0.0001)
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

    func testAddingRoadMutatesProposedSceneOnlyAndSupportsUndoRedo() {
        let store = SceneStore(scene: UrbanScene.demo)
        let original = store.proposedScene
        let road = RoadConstructionSolver.makeRoad(
            startPoint: [-5, 0],
            endPoint: [5, 0]
        )!

        XCTAssertEqual(store.addRoad(road), road.id)
        XCTAssertTrue(store.proposedScene.roads.contains(road))
        XCTAssertEqual(
            store.proposedScene.urbanScene.street,
            store.proposedScene.street
        )
        XCTAssertEqual(store.originalScene, original)
        XCTAssertTrue(store.canUndo)

        XCTAssertTrue(store.undo())
        XCTAssertEqual(store.proposedScene, original)
        XCTAssertTrue(store.redo())
        XCTAssertTrue(store.proposedScene.roads.contains(road))
    }

    func testAddingDuplicateOrInvalidRoadDoesNothing() {
        let store = SceneStore(scene: UrbanScene.demo)
        let existing = store.proposedScene.roads[0]
        let duplicate = RoadSegment(
            id: existing.id,
            position: [50, 50],
            length: 10,
            crossSection: .defaultRoad
        )

        XCTAssertNil(store.addRoad(duplicate))
        XCTAssertFalse(store.canUndo)

        let invalid = RoadSegment(length: 0.25, crossSection: .defaultRoad)
        XCTAssertNil(store.addRoad(invalid))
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
        XCTAssertNil(AssetCatalog.definition(withID: "building.apartment.block"))
    }
}

@MainActor
final class RoadConstructionIntegrationTests: XCTestCase {
    func testConstructedRoadFlowsIntoPlanProjectionAndRealityKit() {
        let store = SceneStore(scene: UrbanScene.demo)
        let road = RoadConstructionSolver.makeRoad(
            startPoint: [-6, 4],
            endPoint: [6, 4],
            elevation: 0.5
        )!

        XCTAssertEqual(store.addRoad(road), road.id)

        let projection = SitePlanProjection.make(from: store.proposedScene)
        guard let projectedRoad = projection.roads.first(where: { $0.roadID == road.id }) else {
            return XCTFail("Expected the constructed road in the site-plan projection")
        }

        let direction = projectedRoad.centerline[1] - projectedRoad.centerline[0]
        XCTAssertEqual(direction.x, road.length, accuracy: 0.0001)
        XCTAssertEqual(direction.y, 0, accuracy: 0.0001)

        let root = StreetSceneBuilder().makeScene(from: store.proposedScene)
        guard let entity = root.findEntity(named: "Road-\(road.id.uuidString)") else {
            return XCTFail("Expected the constructed road in the RealityKit scene")
        }

        XCTAssertEqual(
            entity.position,
            [road.position.x, road.elevation, road.position.y]
        )
        XCTAssertEqual(entity.children.count, road.crossSection.segments.count)
    }

    func testCanvasPreviewCommitIsOneUndoableCanonicalEdit() {
        let store = SceneStore(scene: UrbanScene.demo)
        let frame = SitePlanFrame(
            site: store.proposedScene,
            canvasSize: CGSize(width: 800, height: 600)
        )
        let startWorld: SIMD2<Float> = [-6, 4]
        let endWorld: SIMD2<Float> = [6, 4]
        var session = RoadConstructionSession(
            startPoint: frame.viewport.worldPoint(
                from: frame.viewport.screenPoint(for: startWorld)
            )
        )
        session.updateCurrentPoint(
            frame.viewport.worldPoint(
                from: frame.viewport.screenPoint(for: endWorld)
            )
        )

        guard let road = session.preview else {
            return XCTFail("Expected a valid road preview")
        }

        XCTAssertEqual(store.addRoad(road), road.id)
        XCTAssertTrue(store.proposedScene.roads.contains(road))
        XCTAssertTrue(store.canUndo)

        XCTAssertTrue(store.undo())
        XCTAssertFalse(store.proposedScene.roads.contains(road))
        XCTAssertTrue(store.redo())
        XCTAssertTrue(store.proposedScene.roads.contains(road))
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

    func testReplacingCanonicalRoadsLeavesObjectEntitiesUntouched() throws {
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

        let roadName = "Road-\(originalRoad.id.uuidString)"
        let objectName = "\(object.kind.rawValue)-\(object.id.uuidString)"
        let oldLayer = try XCTUnwrap(root.findEntity(named: "Roads"))
        let oldRoad = try XCTUnwrap(oldLayer.findEntity(named: roadName))
        let originalObject = try XCTUnwrap(root.findEntity(named: objectName))

        builder.replaceRoads(in: root, roads: [updatedRoad])

        XCTAssertNil(oldLayer.parent)
        let replacement = try XCTUnwrap(root.findEntity(named: roadName))
        XCTAssertFalse(oldRoad === replacement)
        XCTAssertEqual(replacement.position, [2, 0, 3])
        XCTAssertEqual(replacement.visualBounds(relativeTo: replacement).extents.z, 42, accuracy: 0.001)
        XCTAssertTrue(root.findEntity(named: objectName) === originalObject)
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
            sceneStore: sceneStore, definitions: [testUSDZ],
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
            sceneStore: sceneStore, definitions: [testUSDZ],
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
            sceneStore: sceneStore, definitions: [testUSDZ],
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
            sceneStore: sceneStore, definitions: [testUSDZ],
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

@MainActor
final class TerrainStrokeTests: XCTestCase {
    private func site() -> SiteScene {
        var site = UrbanScene.demo.embeddedAsSiteScene()
        site.boundary = SiteBoundary(contentBounds: SiteBounds(minX: 0,maxX: 130,minZ: 0,maxZ: 8),margin: 0)
        return site
    }

    func testSweepSpacingAndFalloff() throws {
        let scene = site()
        var stroke = try XCTUnwrap(TerrainStroke(site: scene,start: [3,4],tool: .raise,radius: 2,strength: 1))
        var dense = stroke
        stroke.move(to: [12,4])
        for x in 3...12 { dense.move(to: [Float(x),4]) }
        dense.move(to: [12,4])
        XCTAssertEqual(dense.heights,stroke.heights)
        let field = try XCTUnwrap(stroke.result())
        let sampler = TerrainSampler(terrain: TerrainModel(heightfield: field))
        XCTAssertEqual(sampler.height(at: [7,4]),1)
        XCTAssertEqual(sampler.height(at: [7,5]),0.5)
        XCTAssertEqual(sampler.height(at: [7,6]),0)
        XCTAssertEqual(sampler.height(at: [7,4.5]),0.75)
    }

    func testSmoothAndFlattenUseInitialSurface() throws {
        let store = SceneStore(siteScene: site())
        let lower = try XCTUnwrap(TerrainStroke(site: store.proposedScene,start: [2,4],tool: .lower,radius: 1,strength: 1))
        XCTAssertTrue(store.commitTerrain(lower))
        let scene = store.proposedScene
        let smooth = try XCTUnwrap(TerrainStroke(site: scene,start: [2,4],tool: .smooth,radius: 1,strength: 1))
        XCTAssertEqual(smooth.heights[4*131+2],-1.0/9,accuracy: 0.00001)
        var flatten = try XCTUnwrap(TerrainStroke(site: scene,start: [2.5,4],tool: .flatten,radius: 1,strength: 1))
        flatten.move(to: [8,4])
        XCTAssertEqual(flatten.heights[4*131+8],-0.5)
    }

    func testHistoryPersistenceAndStaleStroke() throws {
        let scene = site()
        let store = SceneStore(siteScene: scene)
        var stroke = try XCTUnwrap(TerrainStroke(site: scene,start: [0,0],tool: .lower,radius: 3,strength: 1))
        stroke.move(to: [8,4])
        XCTAssertEqual(store.proposedScene,scene)
        XCTAssertTrue(store.commitTerrain(stroke))
        XCTAssertFalse(store.commitTerrain(stroke))
        let edited = store.proposedScene
        XCTAssertEqual(store.originalScene,scene)
        XCTAssertEqual(edited.roads,scene.roads)
        XCTAssertEqual(edited.objects,scene.objects)
        var doc = StreetLabDocument(site: scene,name: "Terrain")
        doc.proposedScene = edited
        XCTAssertEqual(try StreetLabDocument.load(doc.serialized()),doc)
        XCTAssertTrue(store.undo())
        XCTAssertEqual(store.proposedScene,scene)
        XCTAssertFalse(store.canUndo)
        XCTAssertTrue(store.redo())
        XCTAssertEqual(store.proposedScene,edited)
    }

    func testNoOpAndBounds() throws {
        let scene = site()
        let store = SceneStore(siteScene: scene)
        XCTAssertFalse(SitePlanInteractionMode.terrain.allowsRoadEditor)
        XCTAssertNil(TerrainStroke(site: scene,start: [-1,0],tool: .raise,radius: 2,strength: 1))
        XCTAssertNil(TerrainStroke(site: scene,start: [.nan,0],tool: .raise,radius: 2,strength: 1))
        let stroke = try XCTUnwrap(TerrainStroke(site: scene,start: [0,0],tool: .smooth,radius: 2,strength: 1))
        XCTAssertFalse(store.commitTerrain(stroke))
        XCTAssertFalse(store.canUndo)
        XCTAssertNil(store.proposedScene.terrain.heightfield)
    }

    func testSeamUpdatesAndReusesDistantCollisionTile() async throws {
        let store = SceneStore(siteScene: site())
        let runtime = SceneRuntime(assetStore: ImportedAssetStore())
        let root = runtime.buildScene(from: store.proposedScene)
        func paint(_ x: Float) throws {
            let stroke = try XCTUnwrap(TerrainStroke(site: store.proposedScene,start: [x,4],tool: .raise,radius: 1,strength: 1))
            XCTAssertTrue(store.commitTerrain(stroke))
            runtime.synchronize(with: store.proposedScene)
        }
        try paint(1)
        await runtime.waitForTerrain()
        let old = Array(try XCTUnwrap(root.findEntity(named: "BasePlate")).children)
        XCTAssertEqual(old.count,3)
        try paint(64)
        try paint(65)
        await runtime.waitForTerrain()
        XCTAssertNil(runtime.terrainError)
        let new = Array(try XCTUnwrap(root.findEntity(named: "BasePlate")).children)
        guard old.count == 3, new.count == 3 else { return XCTFail("Expected three tiles") }
        XCTAssertFalse(old[0] === new[0])
        XCTAssertFalse(old[1] === new[1])
        XCTAssertTrue(old[2] === new[2])
        XCTAssertNotNil(new[2].components[CollisionComponent.self])
        XCTAssertEqual(new[1].visualBounds(relativeTo: root).max.y,1,accuracy: 0.001)
    }
}
