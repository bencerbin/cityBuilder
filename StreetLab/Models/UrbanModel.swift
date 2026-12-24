import Foundation
import simd

/// The canonical, renderer-independent description of the first StreetLab scene.
/// All distances are metres and all angles are radians.
struct UrbanScene: Codable, Equatable {
    var street: StreetLayout
    var objects: [UrbanObject]

    static let demo = UrbanScene(
        street: .defaultRoad,
        objects: [
            UrbanObject(id: DemoObjectIDs.warmBuilding, kind: .building, position: SIMD3(-14.6, 3.0, -8.0), size: SIMD3(8.0, 6.0, 8.0), rotation: .pi / 2, color: .warmBuilding),
            UrbanObject(id: DemoObjectIDs.coolBuilding, kind: .building, position: SIMD3(14.6, 4.0, -8.0), size: SIMD3(8.0, 8.0, 8.0), rotation: -.pi / 2, color: .coolBuilding),
            UrbanObject(id: DemoObjectIDs.westTree, kind: .tree, position: SIMD3(-9.5, SiteSurface.road(.sidewalk).top, 2.5), size: SIMD3(repeating: 1.4), color: .tree),
            UrbanObject(id: DemoObjectIDs.eastTree, kind: .tree, position: SIMD3(9.5, SiteSurface.road(.sidewalk).top, 2.5), size: SIMD3(repeating: 1.4), color: .tree),
            UrbanObject(id: DemoObjectIDs.westBench, kind: .bench, position: SIMD3(-9.5, 0.54, 5.8), size: SIMD3(2.0, 0.9, 0.55), rotation: .pi / 2, color: .bench),
            UrbanObject(id: DemoObjectIDs.eastBench, kind: .bench, position: SIMD3(9.5, 0.54, 5.8), size: SIMD3(2.0, 0.9, 0.55), rotation: -.pi / 2, color: .bench),
            UrbanObject(id: UUID(uuidString: "D3100000-0000-4000-8000-000000000007")!, kind: .apartmentBlock, position: [-15, 7.5, 5], size: [11, 15, 8], rotation: .pi / 2, color: .warmBuilding)
        ]
    )
}

enum StreetSectionKind: String, Codable, Equatable, CaseIterable {
    case vehicleLane
    case bikeLane
    case parking
    case sidewalk
}

enum StreetSectionSide: String, Codable, Equatable, CaseIterable {
    case negativeX
    case positiveX
}

/// Widths on one side of a street, ordered from the vehicle lane toward the
/// curb. Zero width means that the component is absent on that side.
struct StreetSideLayout: Codable, Equatable {
    var vehicleLaneWidth: Float
    var bikeLaneWidth: Float
    var parkingWidth: Float
    var sidewalkWidth: Float

    init(
        vehicleLaneWidth: Float = 0,
        bikeLaneWidth: Float = 0,
        parkingWidth: Float = 0,
        sidewalkWidth: Float = 0
    ) {
        self.vehicleLaneWidth = vehicleLaneWidth
        self.bikeLaneWidth = bikeLaneWidth
        self.parkingWidth = parkingWidth
        self.sidewalkWidth = sidewalkWidth
    }

    var totalWidth: Float {
        vehicleLaneWidth + bikeLaneWidth + parkingWidth + sidewalkWidth
    }

    /// Always returns the legal center-to-curb hierarchy.
    var segmentsFromCenter: [(StreetSectionKind, Float)] {
        [
            (.vehicleLane, vehicleLaneWidth),
            (.bikeLane, bikeLaneWidth),
            (.parking, parkingWidth),
            (.sidewalk, sidewalkWidth)
        ]
    }

    func width(for kind: StreetSectionKind) -> Float {
        switch kind {
        case .vehicleLane: return vehicleLaneWidth
        case .bikeLane: return bikeLaneWidth
        case .parking: return parkingWidth
        case .sidewalk: return sidewalkWidth
        }
    }

    mutating func setWidth(_ width: Float, for kind: StreetSectionKind) {
        switch kind {
        case .vehicleLane: vehicleLaneWidth = width
        case .bikeLane: bikeLaneWidth = width
        case .parking: parkingWidth = width
        case .sidewalk: sidewalkWidth = width
        }
    }
}

struct StreetSectionSegment: Equatable {
    let kind: StreetSectionKind
    let side: StreetSectionSide
    let width: Float
    let minX: Float
    let maxX: Float
}

struct StreetLayout: Codable, Equatable {
    var length: Float
    var negativeX: StreetSideLayout
    var positiveX: StreetSideLayout

    /// Compatibility initializer for the original symmetric street model.
    init(
        length: Float,
        vehicleLaneWidth: Float,
        parkingWidth: Float,
        bikeLaneWidth: Float,
        sidewalkWidth: Float
    ) {
        self.length = length
        let side = StreetSideLayout(
            vehicleLaneWidth: vehicleLaneWidth,
            bikeLaneWidth: bikeLaneWidth,
            parkingWidth: parkingWidth,
            sidewalkWidth: sidewalkWidth
        )
        self.negativeX = side
        self.positiveX = side
    }

    init(
        length: Float,
        negativeX: StreetSideLayout,
        positiveX: StreetSideLayout
    ) {
        self.length = length
        self.negativeX = negativeX
        self.positiveX = positiveX
    }

    var totalWidth: Float {
        negativeX.totalWidth + positiveX.totalWidth
    }

    /// Segments are emitted in center-to-curb order on each side.
    /// Their X ranges remain explicit so renderers do not need to reconstruct
    /// the ordering independently.
    var segments: [StreetSectionSegment] {
        makeSegments(
            for: negativeX,
            side: .negativeX,
            signedOffset: { offset, width in
                (-(offset + width), -offset)
            }
        ) + makeSegments(
            for: positiveX,
            side: .positiveX,
            signedOffset: { offset, width in
                (offset, offset + width)
            }
        )
    }

    func contains(_ point: SIMD3<Float>) -> Bool {
        contains(point, length: length)
    }

    func contains(_ point: SIMD3<Float>, length: Float) -> Bool {
        let minimumX = -negativeX.totalWidth
        let maximumX = positiveX.totalWidth

        return point.x >= minimumX
            && point.x <= maximumX
            && abs(point.z) <= length / 2
    }

    private func makeSegments(
        for side: StreetSideLayout,
        side sectionSide: StreetSectionSide,
        signedOffset: (Float, Float) -> (Float, Float)
    ) -> [StreetSectionSegment] {
        var offset: Float = 0

        return side.segmentsFromCenter.compactMap { kind, width in
            guard width > 0 else { return nil }
            let (minX, maxX) = signedOffset(offset, width)
            offset += width
            return StreetSectionSegment(
                kind: kind,
                side: sectionSide,
                width: width,
                minX: minX,
                maxX: maxX
            )
        }
    }

    private enum CodingKeys: String, CodingKey {
        case length
        case negativeX
        case positiveX
        case vehicleLaneWidth
        case parkingWidth
        case bikeLaneWidth
        case sidewalkWidth
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        length = try container.decode(Float.self, forKey: .length)

        if
            let negativeX = try container.decodeIfPresent(StreetSideLayout.self, forKey: .negativeX),
            let positiveX = try container.decodeIfPresent(StreetSideLayout.self, forKey: .positiveX)
        {
            self.negativeX = negativeX
            self.positiveX = positiveX
        } else {
            let legacySide = StreetSideLayout(
                vehicleLaneWidth: try container.decode(Float.self, forKey: .vehicleLaneWidth),
                bikeLaneWidth: try container.decode(Float.self, forKey: .bikeLaneWidth),
                parkingWidth: try container.decode(Float.self, forKey: .parkingWidth),
                sidewalkWidth: try container.decode(Float.self, forKey: .sidewalkWidth)
            )
            self.negativeX = legacySide
            self.positiveX = legacySide
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(length, forKey: .length)
        try container.encode(negativeX, forKey: .negativeX)
        try container.encode(positiveX, forKey: .positiveX)
    }
}

extension StreetLayout {
    /// Shared straight-road default used by construction previews and the
    /// legacy demo scene. Future tools can replace this with a user-selected
    /// template without changing the road construction model.
    static let defaultRoad = StreetLayout(
        length: 28,
        vehicleLaneWidth: 3.2,
        parkingWidth: 2.4,
        bikeLaneWidth: 1.8,
        sidewalkWidth: 3.0
    )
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
        units: String = SiteCoordinates.units,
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
