import simd

/// Local metres, independent of the table transform. Positive yaw turns +Z toward +X.
enum SiteCoordinates {
    static let units = "meters"
    static let datum: Float = 0
    static func plan(_ point: SIMD3<Float>) -> SIMD2<Float> { [point.x,point.z] }
    static func world(_ point: SIMD2<Float>, elevation: Float) -> SIMD3<Float> {
        [point.x,elevation,point.y]
    }

    /// Subtract an external vertical reference before narrowing to local Float metres.
    static func localHeight(_ metres: Double, relativeTo reference: Double) -> Float? {
        let height = Float(metres-reference)
        return height.isFinite ? height : nil
    }
}

/// Sample (0,0) is the minimum X/Z sample, not a cell centre. Columns increase
/// along +X, rows along +Z. The grid remains fixed when the site is resized.
struct TerrainGridFrame: Equatable {
    let origin: SIMD2<Float>
    let spacing: Float

    init?(origin: SIMD2<Float>, spacing: Float) {
        guard origin.x.isFinite, origin.y.isFinite, spacing.isFinite, spacing > 0 else { return nil }
        self.origin = origin
        self.spacing = spacing
    }

    func sitePoint(column: Int, row: Int) -> SIMD2<Float> {
        origin + SIMD2<Float>(Float(column),Float(row))*spacing
    }

    func fractionalIndex(at point: SIMD2<Float>) -> SIMD2<Float> {
        (point-origin)/spacing
    }

    /// Top-left image origin. UVs refer to the reference extent, never the viewport.
    /// Outside samples return nil so map edges aren't stretched into new terrain.
    func imageUV(at point: SIMD2<Float>, columns: Int, rows: Int) -> SIMD2<Float>? {
        guard columns > 1, rows > 1 else { return nil }
        let end = sitePoint(column: columns-1,row: rows-1)
        guard end.x.isFinite, end.y.isFinite, end.x > origin.x, end.y > origin.y,
              point.x >= origin.x, point.y >= origin.y, point.x <= end.x, point.y <= end.y else { return nil }
        let uv = (point-origin)/(end-origin)
        return [uv.x,1-uv.y]
    }
}

/// Survey points remain annotations until a continuous heightfield exists.
/// Missing terrain, including outside coverage, has the local datum height.
struct TerrainSampler {
    let terrain: TerrainModel
    func height(at point: SIMD2<Float>) -> Float { SiteCoordinates.datum }
}

enum RoadElevationMode: Equatable {
    case followTerrain
    case fixed(Float)

    func referenceHeight(at point: SIMD2<Float>, terrain: TerrainSampler) -> Float {
        switch self {
        case .followTerrain: return terrain.height(at: point)
        case .fixed(let height): return height
        }
    }
}

extension RoadSegment {
    /// Legacy documents store a constant reference Y. Keep their exact zero
    /// connectivity rule until explicit levels and graded junctions exist.
    var elevationMode: RoadElevationMode {
        elevation == SiteCoordinates.datum ? .followTerrain : .fixed(elevation)
    }
    var supportsGroundConnections: Bool { elevationMode == .followTerrain }
}

/// Physical render offsets from local datum or a road's reference Y.
/// Selection is an input proxy and must never supply an object's ground height.
enum SiteSurface {
    static let plate = Layer(center: -0.18, thickness: 0.08)
    static let selection = Layer(center: -0.12, thickness: 0.10)
    static let markingThickness: Float = 0.006
    struct Layer {
        let center: Float
        let thickness: Float
        var top: Float { center + thickness/2 }
    }
    static func road(_ kind: StreetSectionKind) -> Layer {
        switch kind {
        case .sidewalk: return Layer(center: 0, thickness: 0.18)
        case .parking: return Layer(center: -0.06, thickness: 0.06)
        case .bikeLane: return Layer(center: -0.07, thickness: 0.04)
        case .vehicleLane: return Layer(center: -0.065, thickness: 0.05)
        }
    }
}
