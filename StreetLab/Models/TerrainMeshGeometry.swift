import RealityKit
import Foundation
import simd

#if DEBUG
extension SiteScene {
    static func terrainDemo() throws -> Self {
        var heights = [Float]()
        for row in 0...48 {
            for column in 0...64 {
                let x = Float(column)-32, z = Float(row)-24
                let hill = 5 * exp(-((x+12)*(x+12)+z*z)/100)
                let hollow = 3 * exp(-((x-12)*(x-12)+z*z)/70)
                heights.append(hill-hollow)
            }
        }
        let field = try TerrainHeightfield(origin: [-32,-24],spacing: 1,columns: 65,rows: 49,heights: heights)
        let terrain = TerrainModel(heightfield: field)
        let empty = UrbanScene(street: .defaultRoad,objects: [])
        return SiteScene(name: "Terrain demo",
            boundary: .initialized(from: empty,roads: [],terrain: terrain,margin: 0),
            roads: [],terrain: terrain,urbanScene: empty)
    }
}
#endif

/// One bounded tile. Clip individual triangles, preserving the sampler's planes
/// even when a boundary cuts through a cell or its diagonal.
struct TerrainMeshGeometry {
    typealias Point = SIMD3<Float>
    var reusable = false
    var vertices = [Point]()
    var normals = [Point]()
    var uvs = [SIMD2<Float>]()
    var indices = [UInt32]()

    static func generate(field: TerrainHeightfield, bounds: SiteBounds,
                         previous: TerrainHeightfield? = nil,
                         emit: @Sendable (Self) async throws -> Void) async throws {
        let origin = field.frame.origin, end = field.maximum
        let b = bounds.isEmpty ? SiteBounds(minX: origin.x,maxX: end.x,minZ: origin.y,maxZ: end.y) : bounds

        let x0 = max(origin.x,b.minX), x1 = min(end.x,b.maxX)
        let z0 = max(origin.y,b.minZ), z1 = min(end.y,b.maxZ)
        // Outside coverage the sampler returns datum. Avoid a full plane under valleys.
        func flat(_ l: Float,_ r: Float,_ low: Float,_ high: Float) async throws {
            guard r > l, high > low else { return }
            var tile = Self()
            tile.vertices = [[l,0,low],[l,0,high],[r,0,high],[r,0,low]]
            tile.normals = Array(repeating: [0,1,0],count: 4)
            tile.uvs = Array(repeating: [-1,-1],count: 4)
            tile.indices = [0,1,2,0,2,3]
            try await emit(tile)
        }
        guard x1 > x0, z1 > z0 else {
            try await flat(b.minX,b.maxX,b.minZ,b.maxZ)
            return
        }
        try await flat(b.minX,x0,b.minZ,b.maxZ)
        try await flat(x1,b.maxX,b.minZ,b.maxZ)
        try await flat(x0,x1,b.minZ,z0)
        try await flat(x0,x1,z1,b.maxZ)
        let low = field.frame.fractionalIndex(at: [x0,z0])
        let high = field.frame.fractionalIndex(at: [x1,z1])
        let maxX = min(field.columns-1,Int(high.x)+2)
        let maxZ = min(field.rows-1,Int(high.y)+2)
        func point(_ x: Int,_ z: Int) -> Point {
            SiteCoordinates.world(field.frame.sitePoint(column: x,row: z),
                elevation: field.heights[z*field.columns+x])
        }
        let comparable = previous?.frame == field.frame && previous?.rows == field.rows
            && previous?.columns == field.columns
        // 64² cells keep even unshared face vertices below the 16-bit collision limit.
        for row in stride(from: max(0,Int(low.y)-1),to: maxZ,by: 64) {
            for col in stride(from: max(0,Int(low.x)-1),to: maxX,by: 64) {
                try Task.checkCancellation()
                var tile = Self()
                // Include the last vertex row and column shared with neighbouring tiles.
                let lastX = min(col+64,maxX), lastZ = min(row+64,maxZ)
                let first = field.frame.sitePoint(column: col,row: row)
                let last = field.frame.sitePoint(column: lastX,row: lastZ)
                guard first.x < x1, first.y < z1, last.x > x0, last.y > z0 else { continue }
                if comparable, let previous, (row...lastZ).allSatisfy({ z in
                    let base = z*field.columns
                    let range = (base+col)...(base+lastX)
                    return previous.heights[range].elementsEqual(field.heights[range])
                }) {
                    tile.reusable = true
                    try await emit(tile)
                    continue
                }
                for z in row..<lastZ {
                    for x in col..<min(col+64,maxX) {
                        let a = point(x,z), c = point(x+1,z+1)
                        guard c.x > x0, a.x < x1, c.z > z0, a.z < z1 else { continue }
                        let inside = a.x >= x0 && c.x <= x1 && a.z >= z0 && c.z <= z1
                        tile.face(a,point(x,z+1),c,inside,b,field)
                        tile.face(a,c,point(x+1,z),inside,b,field)
                    }
                }
                if !tile.indices.isEmpty { try await emit(tile) }
            }
        }
    }

    private mutating func face(_ a: Point,_ b: Point,_ c: Point,_ inside: Bool,
                               _ bounds: SiteBounds,_ field: TerrainHeightfield) {
        var polygon = [a,b,c]
        if !inside {
            for (axis,limit,lower) in [(0,bounds.minX,true),(0,bounds.maxX,false),
                                       (2,bounds.minZ,true),(2,bounds.maxZ,false)] {
                guard var start = polygon.last else { return }
                var result = [Point]()
                for end in polygon {
                    let s = start[axis]-limit, e = end[axis]-limit
                    if (s < 0 && e > 0) || (s > 0 && e < 0) {
                        var p = start + (end-start)*(s/(s-e))
                        p[axis] = limit
                        result.append(p)
                    }
                    if lower ? e >= 0 : e <= 0 { result.append(end) }
                    start = end
                }
                polygon = result
            }
        }
        guard polygon.count >= 3 else { return }
        let u = SIMD3<Double>(b)-SIMD3<Double>(a)
        let v = SIMD3<Double>(c)-SIMD3<Double>(a)
        let n = Point(simd_normalize(simd_cross(u,v)))
        let base = UInt32(vertices.count)
        for p in polygon {
            vertices.append(p)
            normals.append(n)
            let uv = field.frame.imageUV(at: SiteCoordinates.plan(p),columns: field.columns,rows: field.rows)!
            uvs.append(uv)
        }
        for i in 1..<(polygon.count-1) {
            indices += [base,base+UInt32(i),base+UInt32(i+1)]
        }
    }
}

@MainActor
enum TerrainRenderer {
    static func build(_ field: TerrainHeightfield, bounds: SiteBounds,
                      previous: TerrainHeightfield? = nil, plate: Entity? = nil) async throws -> Entity {
        let container = Entity()
        container.name = "BasePlate"
        let existing = plate.map { Array($0.children) } ?? []
        try await TerrainMeshGeometry.generate(field: field,bounds: bounds,
            previous: existing.isEmpty ? nil : previous) { tile in
            try await attach(tile,to: container)
        }
        // Never detach a visible tile while another build could supersede us.
        try Task.checkCancellation()
        let children = Array(container.children)
        if children.contains(where: { $0.name == "ReuseTile" }) {
            guard children.count == existing.count else { throw TerrainHeightfield.Invalid.extent }
            for (i,child) in children.enumerated() {
                child.removeFromParent()
                container.addChild(child.name == "ReuseTile" ? existing[i] : child)
            }
        }
        return container
    }

    private static func attach(_ tile: TerrainMeshGeometry,to container: Entity) async throws {
        try Task.checkCancellation()
        if tile.reusable {
            let placeholder = Entity()
            placeholder.name = "ReuseTile"
            container.addChild(placeholder)
            return
        }
        var descriptor = MeshDescriptor()
        descriptor.positions = MeshBuffers.Positions(tile.vertices)
        descriptor.normals = MeshBuffers.Normals(tile.normals)
        descriptor.textureCoordinates = MeshBuffers.TextureCoordinates(tile.uvs)
        descriptor.primitives = .triangles(tile.indices)
        let mesh = try MeshResource.generate(from: [descriptor])
        let shape = try await ShapeResource.generateStaticMesh(from: mesh)
        let material = SimpleMaterial(color: .init(red: 0.38,green: 0.52,blue: 0.31,alpha: 1),isMetallic: false)
        let surface = ModelEntity(mesh: mesh,materials: [material])
        surface.name = "TerrainSurface"
        surface.components.set(BackgroundSurfaceComponent())
        surface.components.set(InputTargetComponent())
        surface.components.set(CollisionComponent(shapes: [shape]))
        container.addChild(surface)
    }
}
