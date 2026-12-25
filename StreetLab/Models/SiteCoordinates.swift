import Foundation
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

/// Immutable row-major samples in local metres. Validation runs once, including
/// during decoding. Array storage stays shared across unmodified scene snapshots.
struct TerrainHeightfield: Codable, Equatable {
    enum Invalid: Error { case dimensions, extent, samples }
    static let maximumSamples = 4_194_304
    let columns: Int
    let rows: Int
    let frame: TerrainGridFrame
    let heights: [Float]
    var maximum: SIMD2<Float> { frame.sitePoint(column: columns-1,row: rows-1) }

    private static func checkedFrame(_ origin: SIMD2<Float>, _ spacing: Float,
                                     _ columns: Int, _ rows: Int) throws -> TerrainGridFrame {
        guard columns >= 2, rows >= 2, columns <= maximumSamples / rows else { throw Invalid.dimensions }
        guard let frame = TerrainGridFrame(origin: origin,spacing: spacing) else { throw Invalid.extent }
        let end = frame.sitePoint(column: columns-1,row: rows-1)
        guard end.x.isFinite, end.y.isFinite,
              spacing >= max(max(origin.x.ulp,origin.y.ulp),max(end.x.ulp,end.y.ulp))
        else { throw Invalid.extent }
        return frame
    }

    init(origin: SIMD2<Float>, spacing: Float, columns: Int, rows: Int, heights: [Float]) throws {
        frame = try Self.checkedFrame(origin,spacing,columns,rows)
        guard heights.count == columns*rows, heights.allSatisfy(\.isFinite) else { throw Invalid.samples }
        self.columns = columns
        self.rows = rows
        self.heights = heights
    }

    private enum CodingKeys: String, CodingKey { case origin, spacing, columns, rows, heights }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(frame.origin,forKey: .origin)
        try c.encode(frame.spacing,forKey: .spacing)
        try c.encode(columns,forKey: .columns)
        try c.encode(rows,forKey: .rows)
        try c.encode(heights,forKey: .heights)
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let origin = try c.decode(SIMD2<Float>.self,forKey: .origin)
        let spacing = try c.decode(Float.self,forKey: .spacing)
        let columns = try c.decode(Int.self,forKey: .columns)
        let rows = try c.decode(Int.self,forKey: .rows)
        _ = try Self.checkedFrame(origin,spacing,columns,rows)
        let values = try c.nestedUnkeyedContainer(forKey: .heights)
        if let count = values.count, count != columns*rows { throw Invalid.samples }
        try self.init(origin: origin,spacing: spacing,columns: columns,rows: rows,
                      heights: c.decode([Float].self,forKey: .heights))
    }
}

struct TerrainSample {
    let height: Float
    let normal: SIMD3<Float>
    /// Radians above horizontal.
    var slope: Float { atan2(hypot(normal.x,normal.z),normal.y) }
}

struct TerrainSampler {
    let terrain: TerrainModel

    /// Return nil for missing coverage. Survey points remain annotations.
    /// The diagonal joins (0,0) to (1,1). Ties use the triangle below it.
    func sample(at point: SIMD2<Float>) -> TerrainSample? {
        guard let field = terrain.heightfield else { return nil }
        let frame = field.frame, end = field.maximum
        guard point.x >= frame.origin.x, point.y >= frame.origin.y,
              point.x <= end.x, point.y <= end.y else { return nil }
        // Fractional indices can round across a grid line when the origin is
        // large relative to the spacing. Resolve against the actual mesh vertices.
        func cell(_ coordinate: Float, _ origin: Float, _ count: Int) -> Int {
            let estimate = (Double(coordinate)-Double(origin))/Double(frame.spacing)
            var index = min(Int(estimate),count-2)
            if index > 0 && coordinate < origin + Float(index)*frame.spacing { index -= 1 }
            if index < count-2 && coordinate >= origin + Float(index+1)*frame.spacing { index += 1 }
            return index
        }
        let x = cell(point.x,frame.origin.x,field.columns)
        let z = cell(point.y,frame.origin.y,field.rows)
        let a = frame.sitePoint(column: x,row: z)
        let b = frame.sitePoint(column: x+1,row: z+1)
        let dx = Double(b.x)-Double(a.x), dz = Double(b.y)-Double(a.y)
        let u = min(1,max(0,(Double(point.x)-Double(a.x))/dx))
        let v = min(1,max(0,(Double(point.y)-Double(a.y))/dz))
        let i = z*field.columns+x
        let h00 = Double(field.heights[i]), h11 = Double(field.heights[i+field.columns+1])
        let height: Double, gx: Double, gz: Double
        if u >= v {
            let h10 = Double(field.heights[i+1])
            height = (1-u)*h00 + (u-v)*h10 + v*h11
            gx = (h10-h00)/dx
            gz = (h11-h10)/dz
        } else {
            let h01 = Double(field.heights[i+field.columns])
            height = (1-v)*h00 + (v-u)*h01 + u*h11
            gx = (h11-h01)/dx
            gz = (h01-h00)/dz
        }
        return TerrainSample(height: Float(height),normal: SIMD3<Float>(simd_normalize(SIMD3<Double>(-gx,1,-gz))))
    }

    func height(at point: SIMD2<Float>) -> Float { sample(at: point)?.height ?? SiteCoordinates.datum }
    func normal(at point: SIMD2<Float>) -> SIMD3<Float> { sample(at: point)?.normal ?? [0,1,0] }
    func slope(at point: SIMD2<Float>) -> Float { sample(at: point)?.slope ?? 0 }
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
