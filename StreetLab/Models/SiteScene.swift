import Foundation
import simd

struct PlanPolygon: Codable, Equatable {
    var points: [SIMD2<Float>]
}

struct ElevationPoint: Codable, Equatable {
    var position: SIMD2<Float>
    var height: Float
}

struct TerrainModel: Codable, Equatable {
    var elevationPoints: [ElevationPoint]

    var heightfield: TerrainHeightfield?

    init(elevationPoints: [ElevationPoint] = [], heightfield: TerrainHeightfield? = nil) {
        self.heightfield = heightfield
        self.elevationPoints = elevationPoints
    }
}

/// A positioned road uses StreetLayout for its editable cross-section.
/// The 3D road mesh remains a derived RealityKit representation.
struct RoadSegment: Identifiable, Codable, Equatable {
    let id: UUID
    var position: SIMD2<Float>
    var rotation: Float
    var length: Float
    var elevation: Float
    var crossSection: StreetLayout
    var alignment: RoadAlignment
    var centerline: RoadCenterline { RoadCenterline(self) }

    init(
        id: UUID = UUID(),
        position: SIMD2<Float> = .zero,
        rotation: Float = 0,
        length: Float = StreetLayout.defaultRoad.length,
        elevation: Float = SiteCoordinates.datum,
        crossSection: StreetLayout = .defaultRoad,
        alignment: RoadAlignment = .straight
    ) {
        self.id = id
        self.position = position
        self.rotation = rotation
        self.length = length
        self.elevation = elevation
        self.crossSection = crossSection
        self.alignment = alignment
    }

    init(from decoder: Decoder) throws {
        let data = try decoder.container(keyedBy: CodingKeys.self)
        self.init(id: try data.decode(UUID.self, forKey: .id),
                  position: try data.decode(SIMD2<Float>.self, forKey: .position),
                  rotation: try data.decode(Float.self, forKey: .rotation),
                  length: try data.decode(Float.self, forKey: .length),
                  elevation: try data.decode(Float.self, forKey: .elevation),
                  crossSection: try data.decode(StreetLayout.self, forKey: .crossSection),
                  alignment: try data.decodeIfPresent(RoadAlignment.self, forKey: .alignment) ?? .straight)
    }
}

/// A named plan-space connection point.
///
/// RoadNetwork will own these nodes once topology is introduced. Defining the
/// value type now lets snapping support named intersection points without
/// coupling the solver to a renderer or to SceneStore.
struct RoadNode: Identifiable, Codable, Equatable {
    let id: UUID
    var name: String
    var continuousSidewalks = true
    var position: SIMD2<Float>

    init(
        id: UUID = UUID(),
        name: String,
        position: SIMD2<Float>
    ) {
        self.id = id
        self.name = name
        self.position = position
    }

    init(
        id: UUID = UUID(),
        position: SIMD2<Float>,
        drawingOrder: Int
    ) {
        self.init(
            id: id,
            name: "Node \(max(1, drawingOrder))",
            position: position
        )
    }
}

/// Canonical document for one bounded urban site.
///
/// The embedded UrbanScene is a compatibility payload during this migration.
/// SiteScene is now the canonical document root; the embedded payload preserves
/// the existing object editing pipeline while new site-level layers are added.
struct SiteScene: Codable, Equatable, Identifiable {
    let id: UUID
    var name: String
    var boundary: SiteBoundary
    var roads: [RoadSegment]
    private var network = RoadNetwork()
    var roadNetwork: RoadNetwork {
        get { network }
        set { network = newValue }
    }
    var terrain: TerrainModel
    var urbanScene: UrbanScene

    init(
        id: UUID = UUID(),
        name: String = "Untitled Site",
        boundary: SiteBoundary = .empty,
        roads: [RoadSegment] = [],
        terrain: TerrainModel = TerrainModel(),
        urbanScene: UrbanScene = .demo
    ) {
        self.id = id
        self.name = name
        self.boundary = boundary
        self.roads = roads
        var net = RoadNetwork()
        for road in roads { net.addFree(road) }
        network = net
        self.terrain = terrain
        self.urbanScene = urbanScene
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, boundary, roads, network, terrain, urbanScene
    }

    private struct LegacyNetwork: Decodable {
        struct Link: Decodable {
            let roadID: UUID
            let nodeID: UUID
            let fraction: Float
        }
        let nodes: [RoadNode]
        let attachments: [Link]
        let nextNumber: Int
    }

    init(from decoder: Decoder) throws {
        let data = try decoder.container(keyedBy: CodingKeys.self)
        self.init(id: try data.decode(UUID.self, forKey: .id),
                  name: try data.decode(String.self, forKey: .name),
                  boundary: try data.decode(SiteBoundary.self, forKey: .boundary),
                  roads: try data.decode([RoadSegment].self, forKey: .roads),
                  terrain: try data.decode(TerrainModel.self, forKey: .terrain),
                  urbanScene: try data.decode(UrbanScene.self, forKey: .urbanScene))
        let invalid = DecodingError.dataCorruptedError(forKey: .network, in: data,
            debugDescription: "Road endpoints do not match the saved network")
        func check(_ scene: SiteScene) throws {
            if let issue = RoadNetworkValidator.validate(scene).first {
                throw DecodingError.dataCorruptedError(forKey: .network, in: data,
                    debugDescription: "Invalid road network: \(issue)")
            }
        }
        guard data.contains(.network) else { try check(self); return }
        enum Format: String, CodingKey { case edges }
        if try data.nestedContainer(keyedBy: Format.self, forKey: .network).contains(.edges) {
            network = try data.decode(RoadNetwork.self, forKey: .network)
            try check(self)
            return
        }
        let legacy = try data.decode(LegacyNetwork.self, forKey: .network)
        let roadIDs = Set(roads.map(\.id))
        guard legacy.attachments.allSatisfy({ roadIDs.contains($0.roadID) }),
              legacy.nextNumber > 0, legacy.nextNumber < Int.max - 2*roads.count else { throw invalid }
        var net = RoadNetwork(nodes: legacy.nodes, nextNumber: legacy.nextNumber)
        var migrated: [RoadSegment] = []
        for road in roads {
            let links = legacy.attachments.filter { $0.roadID == road.id }.sorted { $0.fraction < $1.fraction }
            if links.isEmpty {
                net.addFree(road)
                migrated.append(road)
                continue
            }
            for link in links {
                guard (0...1).contains(link.fraction), let node = net.node(link.nodeID),
                      simd_distance(node.position,road.point(link.fraction)) < 0.002 else { throw invalid }
            }
            var ids = links.map(\.nodeID)
            if links.first?.fraction != 0 { ids.insert(net.endpoint(road.point(0), visible: true), at: 0) }
            if links.last?.fraction != 1 { ids.append(net.endpoint(road.point(1), visible: true)) }
            guard let parts = net.segment(road, corridor: road.id, through: ids, minimum: 0.001)
            else { throw invalid }
            migrated += parts
        }
        roads = migrated
        network = net
        try check(self)
        synchronizeEmbeddedStreet()
    }

    /// Compatibility initializer for callers that still provide a polygon.
    init(
        id: UUID = UUID(),
        name: String = "Untitled Site",
        boundary: PlanPolygon,
        roads: [RoadSegment] = [],
        terrain: TerrainModel = TerrainModel(),
        urbanScene: UrbanScene = .demo
    ) {
        self.init(
            id: id,
            name: name,
            boundary: SiteBoundary(polygon: boundary),
            roads: roads,
            terrain: terrain,
            urbanScene: urbanScene
        )
    }

    /// Compatibility projection for systems that still operate on UrbanScene.
    var urbanSceneProjection: UrbanScene {
        var projection = urbanScene
        projection.street = street
        return projection
    }

    /// Layout used by the current placement constraints while the immersive
    /// object pipeline is being migrated to the site document. The first road
    /// is the active street for the MVP; future placement can resolve the
    /// containing road instead.
    var primaryRoadLayout: StreetLayout {
        street
    }

    // Transitional forwarding properties keep current callers source-
    // compatible while SceneStore migrates to SiteScene.
    var street: StreetLayout {
        get {
            guard let road = roads.first else { return urbanScene.street }
            var layout = road.crossSection
            layout.length = road.length
            return layout
        }
        set {
            if let first = roads.first, network.connected(first.id), first.length != newValue.length { return }
            urbanScene.street = newValue

            if roads.isEmpty {
                roads.append(
                    RoadSegment(
                        length: newValue.length,
                        crossSection: newValue
                    )
                )
            } else {
                roads[0].length = newValue.length
                roads[0].crossSection = newValue
            }
            network.syncFree(roads[0])
        }
    }

    var objects: [UrbanObject] {
        get { urbanScene.objects }
        set { urbanScene.objects = newValue }
    }

    /// Keeps the transitional embedded payload serialization-compatible with
    /// the authoritative first road without making it a second edit source.
    mutating func synchronizeEmbeddedStreet() {
        guard let road = roads.first else { return }
        var layout = road.crossSection
        layout.length = road.length
        urbanScene.street = layout
    }
}

extension UrbanScene {
    /// Embeds the current scene without changing any object IDs or values.
    ///
    /// The legacy scene stores one street layout. During migration, represent
    /// that layout as the first positioned RoadSegment so site-level systems
    /// have real road data to work with. The embedded UrbanScene remains
    /// unchanged for the current RealityKit compatibility path.
    func embeddedAsSiteScene(
        id: UUID = UUID(),
        name: String = "Untitled Site",
        boundaryMargin: Float = SiteBoundary.defaultMargin
    ) -> SiteScene {
        let road = RoadSegment(
            position: .zero,
            rotation: 0,
            length: street.length,
            elevation: SiteCoordinates.datum,
            crossSection: street
        )

        let boundary = SiteBoundary.initialized(
            from: self,
            roads: [road],
            terrain: TerrainModel(),
            margin: boundaryMargin
        )

        return SiteScene(
            id: id,
            name: name,
            boundary: boundary,
            roads: [road],
            urbanScene: self
        )
    }
}

extension SiteScene {
    /// Extracts the legacy scene representation without losing current data.
    func extractingUrbanScene() -> UrbanScene {
        urbanSceneProjection
    }
}
