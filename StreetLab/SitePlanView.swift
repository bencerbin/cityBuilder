import SwiftUI

/// SwiftUI presentation of the canonical SiteScene as a top-down plan.
///
/// This view is currently a rendering surface. Its geometry comes from the
/// SitePlanProjection, while future selection and dragging can be layered on
/// without changing the projection or renderer.
struct SitePlanView: View {
    @ObservedObject var sceneStore: SceneStore

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                Canvas { context, size in
                    let frame = SitePlanFrame(
                        site: sceneStore.proposedScene,
                        canvasSize: size
                    )
                    SitePlanRenderer.draw(
                        frame,
                        in: &context
                    )
                }
                .background(Color.black.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 18))

                HStack(spacing: 16) {
                    Label(
                        "\(sceneStore.proposedScene.objects.count) objects",
                        systemImage: "cube"
                    )
                    Label(
                        "\(sceneStore.proposedScene.roads.count) roads",
                        systemImage: "road.lanes"
                    )
                    Spacer()
                    Text("Plan view")
                        .foregroundStyle(.secondary)
                }
                .font(.caption)
            }
            .padding(20)
            .navigationTitle("Site Plan")
        }
        .frame(minWidth: 600, minHeight: 500)
    }
}

private enum SitePlanRenderer {
    static func draw(
        _ frame: SitePlanFrame,
        in context: inout GraphicsContext
    ) {
        let projection = frame.projection
        let viewport = frame.viewport
        let size = viewport.canvasSize

        drawTerrain(
            projection.terrain,
            in: &context,
            viewport: viewport,
            size: size
        )
        drawBoundary(
            projection.boundary,
            in: &context,
            viewport: viewport,
            size: size
        )

        for road in projection.roads {
            drawRoad(
                road,
                in: &context,
                viewport: viewport,
                size: size
            )
        }

        for object in projection.objects {
            drawObject(
                object,
                in: &context,
                viewport: viewport,
                size: size
            )
        }
    }

    private static func drawTerrain(
        _ points: [ElevationPoint],
        in context: inout GraphicsContext,
        viewport: PlanViewport,
        size: CGSize
    ) {
        for point in points {
            let mapped = viewport.screenPoint(for: point.position)
            let radius = max(3, min(8, CGFloat(abs(point.height)) + 3))
            let marker = Path(
                ellipseIn: CGRect(
                    x: mapped.x - radius,
                    y: mapped.y - radius,
                    width: radius * 2,
                    height: radius * 2
                )
            )
            context.fill(marker, with: .color(.green.opacity(0.7)))
        }
    }

    private static func drawBoundary(
        _ points: [SIMD2<Float>],
        in context: inout GraphicsContext,
        viewport: PlanViewport,
        size: CGSize
    ) {
        guard points.count >= 3 else { return }
        let path = polygonPath(points, viewport: viewport, size: size)
        context.fill(path, with: .color(.white.opacity(0.06)))
        context.stroke(
            path,
            with: .color(.accentColor.opacity(0.9)),
            lineWidth: 2
        )
    }

    private static func drawRoad(
        _ road: RoadPlanGeometry,
        in context: inout GraphicsContext,
        viewport: PlanViewport,
        size: CGSize
    ) {
        let outerPath = polygonPath(
            road.outerPolygon,
            viewport: viewport,
            size: size
        )
        context.fill(outerPath, with: .color(.black.opacity(0.55)))
        context.stroke(
            outerPath,
            with: .color(.white.opacity(0.6)),
            lineWidth: 1
        )

        for strip in road.strips {
            let path = polygonPath(
                strip.polygon,
                viewport: viewport,
                size: size
            )
            context.fill(path, with: .color(color(for: strip.kind)))
            context.stroke(
                path,
                with: .color(.black.opacity(0.25)),
                lineWidth: 1
            )
        }

        guard road.centerline.count >= 2 else { return }
        var centerline = Path()
        centerline.move(to: viewport.screenPoint(for: road.centerline[0]))
        for point in road.centerline.dropFirst() {
            centerline.addLine(to: viewport.screenPoint(for: point))
        }
        context.stroke(
            centerline,
            with: .color(.white.opacity(0.8)),
            style: StrokeStyle(lineWidth: 1, dash: [6, 4])
        )
    }

    private static func drawObject(
        _ object: ObjectPlanGeometry,
        in context: inout GraphicsContext,
        viewport: PlanViewport,
        size: CGSize
    ) {
        let path = polygonPath(
            object.footprint,
            viewport: viewport,
            size: size
        )
        context.fill(path, with: .color(color(for: object.color).opacity(0.82)))
        context.stroke(
            path,
            with: .color(.white.opacity(0.75)),
            lineWidth: 1
        )
    }

    private static func polygonPath(
        _ points: [SIMD2<Float>],
        viewport: PlanViewport,
        size: CGSize
    ) -> Path {
        var path = Path()
        guard let first = points.first else { return path }

        path.move(to: viewport.screenPoint(for: first))
        for point in points.dropFirst() {
            path.addLine(to: viewport.screenPoint(for: point))
        }
        path.closeSubpath()
        return path
    }

    private static func color(for kind: RoadStripKind) -> Color {
        switch kind {
        case .vehicleLane: return .gray.opacity(0.8)
        case .bikeLane: return .blue.opacity(0.75)
        case .parking: return .indigo.opacity(0.55)
        case .sidewalk: return .yellow.opacity(0.7)
        }
    }

    private static func color(for color: UrbanColor) -> Color {
        switch color {
        case .warmBuilding: return .orange
        case .coolBuilding: return .blue
        case .tree: return .green
        case .bench: return .brown
        case .sidewalk: return .yellow
        case .bikeLane: return .blue
        case .parking: return .indigo
        case .road: return .gray
        case .trunk: return .brown
        case .window: return .cyan
        case .trim: return .white
        }
    }
}
