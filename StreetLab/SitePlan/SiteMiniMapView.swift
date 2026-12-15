import SwiftUI

/// Small overview of the canonical site plan.
///
/// The minimap is a presentation control, not another scene model. It reads
/// the same SiteScene as the main plan and writes only the shared world-space
/// viewport through SitePresentationStore.
struct SiteMiniMapView: View {
    let site: SiteScene
    @ObservedObject var presentationStore: SitePresentationStore

    @State private var interactionSession: SiteMiniMapInteractionSession?

    private let minimapSize = CGSize(width: 190, height: 145)

    var body: some View {
        let projection = SitePlanProjection.make(from: site)
        let geometry = SiteMiniMapGeometry(
            projection: projection,
            viewport: presentationStore.state.planViewport,
            minimapSize: minimapSize
        )

        ZStack(alignment: .topLeading) {
            Canvas { context, _ in
                SiteMiniMapRenderer.draw(
                    projection: projection,
                    geometry: geometry,
                    in: &context
                )
            }

            Text("Overview")
                .font(.caption2.weight(.semibold))
                .padding(6)
                .foregroundStyle(.primary)
        }
        .frame(width: minimapSize.width, height: minimapSize.height)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .contentShape(RoundedRectangle(cornerRadius: 12))
        .gesture(interactionGesture(for: geometry))
        .accessibilityLabel("Site overview")
        .accessibilityValue(
            "Viewport width \(presentationStore.state.planViewport.size.x), depth \(presentationStore.state.planViewport.size.y)"
        )
    }

    private func interactionGesture(
        for geometry: SiteMiniMapGeometry
    ) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { value in
                if interactionSession == nil {
                    let mode: SiteMiniMapInteractionMode
                    if let handle = geometry.resizeHandle(at: value.startLocation) {
                        mode = .resize(handle)
                    } else if geometry.containsViewport(value.startLocation) {
                        mode = .move
                    } else {
                        return
                    }

                    interactionSession = SiteMiniMapInteractionSession(
                        mapViewport: geometry.mapViewport,
                        initialViewport: presentationStore.state.planViewport,
                        startWorldPoint: geometry.mapViewport.worldPoint(
                            from: value.startLocation
                        ),
                        mode: mode
                    )
                }

                guard let interactionSession else { return }
                let currentWorldPoint = interactionSession.mapViewport.worldPoint(
                    from: value.location
                )
                let minimumSize = SIMD2<Float>(
                    SitePresentationState.minimumViewportWidth,
                    SitePresentationState.minimumViewportDepth
                )
                let viewport: SitePlanViewport

                switch interactionSession.mode {
                case .resize(let handle):
                    viewport = SiteViewportResizeSolver.resolve(
                        viewport: interactionSession.initialViewport,
                        handle: handle,
                        currentPoint: currentWorldPoint,
                        minimumSize: minimumSize,
                        limits: interactionSession.mapViewport.bounds
                    ).viewport

                case .move:
                    let delta = currentWorldPoint
                        - interactionSession.startWorldPoint
                    viewport = interactionSession.initialViewport.clamped(
                        to: interactionSession.mapViewport.bounds,
                        minimumSize: minimumSize
                    ).translated(by: delta).clamped(
                        to: interactionSession.mapViewport.bounds,
                        minimumSize: minimumSize
                    )
                }

                presentationStore.setPlanViewport(
                    viewport,
                    limits: interactionSession.mapViewport.bounds
                )
            }
            .onEnded { _ in
                interactionSession = nil
            }
    }
}

private enum SiteMiniMapInteractionMode {
    case resize(SiteViewportHandle)
    case move
}

private struct SiteMiniMapInteractionSession {
    let mapViewport: PlanViewport
    let initialViewport: SitePlanViewport
    let startWorldPoint: SIMD2<Float>
    let mode: SiteMiniMapInteractionMode
}

private enum SiteMiniMapRenderer {
    static func draw(
        projection: SitePlanProjection,
        geometry: SiteMiniMapGeometry,
        in context: inout GraphicsContext
    ) {
        let viewport = geometry.mapViewport

        drawBoundary(
            projection.boundary,
            viewport: viewport,
            in: &context
        )

        for road in projection.roads {
            let path = polygonPath(road.outerPolygon, viewport: viewport)
            context.fill(path, with: .color(.black.opacity(0.5)))
            context.stroke(path, with: .color(.white.opacity(0.55)), lineWidth: 1)
        }

        for object in projection.objects {
            let path = polygonPath(object.footprint, viewport: viewport)
            context.fill(path, with: .color(color(for: object.color).opacity(0.78)))
        }

        let viewportPath = Path(roundedRect: geometry.viewportRect, cornerRadius: 4)
        context.fill(viewportPath, with: .color(.accentColor.opacity(0.14)))
        context.stroke(viewportPath, with: .color(.accentColor), lineWidth: 2)

        for handle in SiteViewportHandle.allCases {
            let handlePath = Path(
                roundedRect: geometry.handleRect(for: handle),
                cornerRadius: 3
            )
            context.fill(handlePath, with: .color(.accentColor))
            context.stroke(handlePath, with: .color(.white), lineWidth: 1)
        }
    }

    private static func drawBoundary(
        _ points: [SIMD2<Float>],
        viewport: PlanViewport,
        in context: inout GraphicsContext
    ) {
        guard points.count >= 3 else { return }
        let path = polygonPath(points, viewport: viewport)
        context.fill(path, with: .color(.white.opacity(0.08)))
        context.stroke(path, with: .color(.accentColor.opacity(0.7)), lineWidth: 1)
    }

    private static func polygonPath(
        _ points: [SIMD2<Float>],
        viewport: PlanViewport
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
