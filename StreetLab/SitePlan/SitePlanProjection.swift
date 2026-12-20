import Foundation
import simd

/// World-space render data for one SiteScene.
///
/// This is deliberately independent of SwiftUI, RealityKit, and SceneStore.
/// It converts the canonical site into geometry that a Canvas renderer or a
/// future plan editor can consume without rebuilding the source model.
struct SitePlanProjection: Equatable {
    let network: RoadNetwork
    let surface: JunctionSurface
    let siteID: UUID
    let name: String
    let boundary: [SIMD2<Float>]
    let roads: [RoadPlanGeometry]
    let objects: [ObjectPlanGeometry]
    let terrain: [ElevationPoint]
    let bounds: PlanBounds

    static func make(from site: SiteScene) -> SitePlanProjection {
        let roads = site.roads.map(RoadPlanGeometry.make(from:))
        let objects = site.objects.map(ObjectPlanGeometry.make(from:))
        let boundary = site.boundary.points
        let terrain = site.terrain.elevationPoints

        var boundPoints = boundary + site.roadNetwork.nodes.map(\.position)
        boundPoints.append(contentsOf: roads.flatMap(\.outerPolygon))
        boundPoints.append(contentsOf: roads.map(\.rotationHandlePoint))
        boundPoints.append(contentsOf: objects.flatMap(\.footprint))
        boundPoints.append(contentsOf: terrain.map(\.position))

        return SitePlanProjection(
            network: site.roadNetwork, surface: JunctionSurface(site),
            siteID: site.id,
            name: site.name,
            boundary: boundary,
            roads: roads,
            objects: objects,
            terrain: terrain,
            bounds: .enclosing(boundPoints)
        )
    }
}

extension PlanBounds {
    /// Creates finite bounds around all valid plan-space points.
    ///
    /// A minimum one-metre extent keeps a single point or a line-like site
    /// usable by the viewport without introducing a division by zero.
    static func enclosing(_ points: [SIMD2<Float>]) -> PlanBounds {
        let finitePoints = points.filter { point in
            point.x.isFinite && point.y.isFinite
        }

        guard
            let minX = finitePoints.map(\.x).min(),
            let maxX = finitePoints.map(\.x).max(),
            let minZ = finitePoints.map(\.y).min(),
            let maxZ = finitePoints.map(\.y).max()
        else {
            return .defaultBounds
        }

        let xRange = stableRange(minimum: minX, maximum: maxX)
        let zRange = stableRange(minimum: minZ, maximum: maxZ)

        return PlanBounds(
            minX: xRange.lowerBound,
            maxX: xRange.upperBound,
            minZ: zRange.lowerBound,
            maxZ: zRange.upperBound
        )
    }

    private static func stableRange(
        minimum: Float,
        maximum: Float
    ) -> ClosedRange<Float> {
        let extent = maximum - minimum
        guard extent < 1 else {
            return minimum...maximum
        }

        let center = (minimum + maximum) / 2
        return (center - 0.5)...(center + 0.5)
    }
}
