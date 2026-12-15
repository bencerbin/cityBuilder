import Foundation
import simd

/// A rectangular X/Z extent in real-world metres.
struct SiteBounds: Codable, Equatable {
    var minX: Float
    var maxX: Float
    var minZ: Float
    var maxZ: Float

    static let empty = SiteBounds(
        minX: 0,
        maxX: 0,
        minZ: 0,
        maxZ: 0
    )

    var width: Float {
        maxX - minX
    }

    var depth: Float {
        maxZ - minZ
    }

    var isEmpty: Bool {
        width <= 0 || depth <= 0
    }

    var corners: [SIMD2<Float>] {
        guard !isEmpty else { return [] }
        return [
            [minX, minZ],
            [maxX, minZ],
            [maxX, maxZ],
            [minX, maxZ]
        ]
    }

    func expanded(by margin: Float) -> SiteBounds {
        let safeMargin = margin.isFinite ? max(0, margin) : 0
        return SiteBounds(
            minX: minX - safeMargin,
            maxX: maxX + safeMargin,
            minZ: minZ - safeMargin,
            maxZ: maxZ + safeMargin
        )
    }

    static func enclosing(_ points: [SIMD2<Float>]) -> SiteBounds {
        let finitePoints = points.filter { $0.x.isFinite && $0.y.isFinite }

        guard
            let minX = finitePoints.map(\.x).min(),
            let maxX = finitePoints.map(\.x).max(),
            let minZ = finitePoints.map(\.y).min(),
            let maxZ = finitePoints.map(\.y).max()
        else {
            return .empty
        }

        return SiteBounds(
            minX: minX,
            maxX: maxX,
            minZ: minZ,
            maxZ: maxZ
        )
    }
}

/// Canonical rectangular site boundary.
///
/// `contentBounds` is the extent captured when the site is initialized.
/// `margin` adds configurable empty space around that captured content. The
/// boundary is intentionally not recomputed when objects are later edited.
struct SiteBoundary: Codable, Equatable {
    static let defaultMargin: Float = 5

    var contentBounds: SiteBounds
    var margin: Float

    static let empty = SiteBoundary(
        contentBounds: .empty,
        margin: 0
    )

    init(
        contentBounds: SiteBounds = .empty,
        margin: Float = 0
    ) {
        self.contentBounds = contentBounds
        self.margin = margin.isFinite ? max(0, margin) : 0
    }

    /// The effective boundary used for plate generation and plan rendering.
    var bounds: SiteBounds {
        contentBounds.expanded(by: margin)
    }

    /// Compatibility-facing polygon representation for the site-plan renderer.
    var points: [SIMD2<Float>] {
        bounds.corners
    }

    init(polygon: PlanPolygon, margin: Float = 0) {
        self.init(
            contentBounds: SiteBounds.enclosing(polygon.points),
            margin: margin
        )
    }

    /// Captures the current scene extents once, including road, object, and
    /// terrain positions. Later scene edits do not mutate this boundary.
    static func initialized(
        from scene: UrbanScene,
        roads: [RoadSegment],
        terrain: TerrainModel,
        margin: Float = SiteBoundary.defaultMargin
    ) -> SiteBoundary {
        var points: [SIMD2<Float>] = []

        for object in scene.objects {
            let halfWidth = object.size.x / 2
            let halfDepth = object.size.z / 2
            let cosine = cos(object.rotation)
            let sine = sin(object.rotation)

            for localPoint in [
                SIMD2(-halfWidth, -halfDepth),
                SIMD2(halfWidth, -halfDepth),
                SIMD2(halfWidth, halfDepth),
                SIMD2(-halfWidth, halfDepth)
            ] {
                points.append(
                    object.position.xz + SIMD2(
                        cosine * localPoint.x + sine * localPoint.y,
                        -sine * localPoint.x + cosine * localPoint.y
                    )
                )
            }
        }

        for road in roads {
            let halfLength = max(0, road.length) / 2
            let minX = -road.crossSection.negativeX.totalWidth
            let maxX = road.crossSection.positiveX.totalWidth
            let cosine = cos(road.rotation)
            let sine = sin(road.rotation)

            for localPoint in [
                SIMD2(minX, -halfLength),
                SIMD2(maxX, -halfLength),
                SIMD2(maxX, halfLength),
                SIMD2(minX, halfLength)
            ] {
                points.append(
                    road.position + SIMD2(
                        cosine * localPoint.x + sine * localPoint.y,
                        -sine * localPoint.x + cosine * localPoint.y
                    )
                )
            }
        }

        points.append(contentsOf: terrain.elevationPoints.map(\.position))

        return SiteBoundary(
            contentBounds: SiteBounds.enclosing(points),
            margin: margin
        )
    }

    private enum CodingKeys: String, CodingKey {
        case contentBounds
        case margin
        case points
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)

        if let contentBounds = try container.decodeIfPresent(
            SiteBounds.self,
            forKey: .contentBounds
        ) {
            self.init(
                contentBounds: contentBounds,
                margin: try container.decodeIfPresent(Float.self, forKey: .margin) ?? 0
            )
            return
        }

        let legacyPoints = try container.decodeIfPresent(
            [SIMD2<Float>].self,
            forKey: .points
        ) ?? []
        self.init(
            contentBounds: SiteBounds.enclosing(legacyPoints),
            margin: 0
        )
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(contentBounds, forKey: .contentBounds)
        try container.encode(margin, forKey: .margin)
    }
}

private extension SIMD3 where Scalar == Float {
    var xz: SIMD2<Float> {
        [x, z]
    }
}
