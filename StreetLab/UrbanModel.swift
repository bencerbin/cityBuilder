import Foundation
import simd

/// The canonical, renderer-independent description of the first StreetLab scene.
/// All distances are metres and all angles are radians.
struct UrbanScene: Codable, Equatable {
    var street: StreetLayout
    var objects: [UrbanObject]

    static let demo = UrbanScene(
        street: StreetLayout(
            length: 28,
            vehicleLaneWidth: 3.2,
            parkingWidth: 2.4,
            bikeLaneWidth: 1.8,
            sidewalkWidth: 3.0
        ),
        objects: [
            UrbanObject(id: DemoObjectIDs.warmBuilding, kind: .building, position: SIMD3(-8.0, 3.0, -8.0), size: SIMD3(8.0, 6.0, 8.0), color: .warmBuilding),
            UrbanObject(id: DemoObjectIDs.coolBuilding, kind: .building, position: SIMD3(8.0, 4.0, -8.0), size: SIMD3(8.0, 8.0, 8.0), color: .coolBuilding),
            UrbanObject(id: DemoObjectIDs.westTree, kind: .tree, position: SIMD3(-10.0, 0.0, 5.8), size: SIMD3(repeating: 1.4), color: .tree),
            UrbanObject(id: DemoObjectIDs.eastTree, kind: .tree, position: SIMD3(10.0, 0.0, 5.8), size: SIMD3(repeating: 1.4), color: .tree),
            UrbanObject(id: DemoObjectIDs.westBench, kind: .bench, position: SIMD3(-6.0, 0.45, 5.8), size: SIMD3(2.0, 0.9, 0.55), color: .bench),
            UrbanObject(id: DemoObjectIDs.eastBench, kind: .bench, position: SIMD3(6.0, 0.45, 5.8), size: SIMD3(2.0, 0.9, 0.55), color: .bench)
        ]
    )
}

struct StreetLayout: Codable, Equatable {
    var length: Float
    var vehicleLaneWidth: Float
    var parkingWidth: Float
    var bikeLaneWidth: Float
    var sidewalkWidth: Float

    var totalWidth: Float {
        2 * sidewalkWidth + 2 * parkingWidth + 2 * bikeLaneWidth + 2 * vehicleLaneWidth
    }

    func contains(_ point: SIMD3<Float>) -> Bool {
        abs(point.x) <= totalWidth / 2
            && abs(point.z) <= length / 2
    }
}

enum UrbanObjectKind: String, Codable, Equatable {
    case building, warmMidRise, apartmentBlock, tree, bench, sidewalk, road
}

struct UrbanObject: Identifiable, Codable, Equatable {
    let id: UUID
    var kind: UrbanObjectKind
    /// Optional catalogue identity for imported or future asset-backed objects.
    /// The renderer can use this to load a model without putting RealityKit
    /// types into the canonical scene document.
    var assetID: String?
    var position: SIMD3<Float>
    var size: SIMD3<Float>
    var rotation: Float = 0
    var color: UrbanColor

    init(
        id: UUID = UUID(),
        kind: UrbanObjectKind,
        assetID: String? = nil,
        position: SIMD3<Float>,
        size: SIMD3<Float>,
        rotation: Float = 0,
        color: UrbanColor
    ) {
        self.id = id
        self.kind = kind
        self.assetID = assetID
        self.position = position
        self.size = size
        self.rotation = rotation
        self.color = color
    }
}

enum UrbanColor: String, Codable, Equatable {
    case warmBuilding, coolBuilding, tree, bench
    case sidewalk, bikeLane, parking, road, trunk, window, trim
}

enum SceneCoordinateSystem: String, Codable {
    case xAcrossYUpZAlong
}

/// Portable scene envelope for saving, sharing, or rendering the same scene elsewhere.
/// It intentionally contains no RealityKit or SwiftUI types.
struct SceneDocument: Codable {
    static let currentSchemaVersion = 1

    let schemaVersion: Int
    let units: String
    let coordinateSystem: SceneCoordinateSystem
    var scene: UrbanScene

    init(
        scene: UrbanScene = .demo,
        schemaVersion: Int = SceneDocument.currentSchemaVersion,
        units: String = "meters",
        coordinateSystem: SceneCoordinateSystem = .xAcrossYUpZAlong
    ) {
        self.schemaVersion = schemaVersion
        self.units = units
        self.coordinateSystem = coordinateSystem
        self.scene = scene
    }

    func jsonData(prettyPrinted: Bool = true) throws -> Data {
        let encoder = JSONEncoder()
        if prettyPrinted {
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        }
        return try encoder.encode(self)
    }
}

private enum DemoObjectIDs {
    static let warmBuilding = UUID(uuidString: "10000000-0000-4000-8000-000000000001")!
    static let coolBuilding = UUID(uuidString: "10000000-0000-4000-8000-000000000002")!
    static let westTree = UUID(uuidString: "10000000-0000-4000-8000-000000000003")!
    static let eastTree = UUID(uuidString: "10000000-0000-4000-8000-000000000004")!
    static let westBench = UUID(uuidString: "10000000-0000-4000-8000-000000000005")!
    static let eastBench = UUID(uuidString: "10000000-0000-4000-8000-000000000006")!
}
