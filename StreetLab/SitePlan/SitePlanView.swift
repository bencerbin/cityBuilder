import Foundation
import SwiftUI

/// SwiftUI presentation of the canonical SiteScene as a top-down plan.
///
/// Geometry comes from SitePlanProjection; selection and drag gestures mutate
/// only the canonical SiteScene through SceneStore.
struct SitePlanView: View {
    @ObservedObject var sceneStore: SceneStore
    @EnvironmentObject private var presentationStore: SitePresentationStore
    @State private var dragSession: SitePlanDragSession?
    @State private var rotationSession: SitePlanRotationSession?
    @State private var boundaryResizeSession: SiteBoundaryResizeSession?
    @State private var roadConstructionSession: RoadConstructionSession?
    @State private var roadConstructionGestureActive = false
    @State private var interactionMode: SitePlanInteractionMode = .select
    @State private var gestureViewport: PlanViewport?

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                GeometryReader { geometry in
                    ZStack(alignment: .topLeading) {
                        Canvas { context, size in
                            let frame = SitePlanFrame(
                                site: sceneStore.proposedScene,
                                canvasSize: size,
                                viewport: gestureViewport
                            )
                            SitePlanRenderer.draw(
                                frame,
                                selection: interactionMode == .select
                                    ? sceneStore.selection
                                    : nil,
                                roadConstructionSession: roadConstructionSession,
                                in: &context
                            )
                        }

                        if interactionMode == .drawRoad {
                            roadConstructionOverlay
                        }
                    }
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0, coordinateSpace: .local)
                            .onChanged { value in
                                let frame: SitePlanFrame
                                if let gestureViewport {
                                    frame = SitePlanFrame(
                                        site: sceneStore.proposedScene,
                                        canvasSize: geometry.size,
                                        viewport: gestureViewport
                                    )
                                } else {
                                    let initialFrame = SitePlanFrame(
                                        site: sceneStore.proposedScene,
                                        canvasSize: geometry.size
                                    )
                                    gestureViewport = initialFrame.viewport
                                    frame = initialFrame
                                }

                                if interactionMode == .drawRoad {
                                    updateRoadConstruction(
                                        from: value.startLocation,
                                        to: value.location,
                                        in: frame
                                    )
                                    return
                                }

                                if dragSession == nil {
                                    if boundaryResizeSession == nil,
                                       let handle = SiteBoundaryResizeSolver.hitTest(
                                           screenPoint: value.startLocation,
                                           boundary: frame.boundary,
                                           viewport: frame.viewport
                                       ) {
                                        let startWorldPoint = frame.viewport.worldPoint(
                                            from: value.startLocation
                                        )
                                        sceneStore.selection = nil
                                        sceneStore.beginHistoryTransaction(
                                            "Resize site boundary"
                                        )
                                        boundaryResizeSession = SiteBoundaryResizeSession(
                                            initialBoundary: frame.boundary,
                                            viewport: frame.viewport,
                                            handle: handle,
                                            startWorldPoint: startWorldPoint
                                        )
                                    }
                                }

                                if let boundaryResizeSession {
                                    let worldPoint = boundaryResizeSession.viewport.worldPoint(
                                        from: value.location
                                    )
                                    let boundary = SiteBoundaryResizeSolver.resolve(
                                        boundary: boundaryResizeSession.initialBoundary,
                                        handle: boundaryResizeSession.handle,
                                        currentPoint: worldPoint
                                    )
                                    sceneStore.updateBoundary(boundary)
                                    return
                                }

                                if rotationSession == nil, dragSession == nil {
                                    if case .roadRotation(let roadID) = PlanHitTester.hitTest(
                                        screenPoint: value.startLocation,
                                        in: frame,
                                        selection: sceneStore.selection
                                    ),
                                    let road = sceneStore.road(with: roadID) {
                                        let startWorldPoint = frame.viewport.worldPoint(
                                            from: value.startLocation
                                        )
                                        sceneStore.selection = .road(roadID)
                                        sceneStore.beginHistoryTransaction(
                                            "Rotate road"
                                        )
                                        rotationSession = SitePlanRotationSession(
                                            roadID: roadID,
                                            viewport: frame.viewport,
                                            center: road.position,
                                            startWorldPoint: startWorldPoint,
                                            initialRotation: road.rotation
                                        )
                                    }
                                }

                                if let rotationSession {
                                    let worldPoint = rotationSession.viewport.worldPoint(
                                        from: value.location
                                    )
                                    sceneStore.rotateRoad(
                                        id: rotationSession.roadID,
                                        to: rotationSession.rotation(at: worldPoint)
                                    )
                                    return
                                }

                                if dragSession == nil {
                                    guard let session = beginDrag(
                                        at: value.startLocation,
                                        in: frame
                                    ) else { return }
                                    dragSession = session
                                }

                                guard let dragSession else { return }
                                updateDrag(dragSession, at: value.location)
                            }
                            .onEnded { _ in
                                if interactionMode == .drawRoad {
                                    gestureViewport = nil
                                    roadConstructionGestureActive = false
                                    return
                                }

                                sceneStore.endHistoryTransaction()
                                dragSession = nil
                                rotationSession = nil
                                boundaryResizeSession = nil
                                gestureViewport = nil
                            }
                    )
                }
                .background(Color.black.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 18))
                .frame(minHeight: 420)

                if interactionMode.allowsRoadEditor,
                   let selectedRoadID {
                    RoadEditorView(
                        sceneStore: sceneStore,
                        roadID: selectedRoadID
                    )
                }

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
                    drawRoadModeButton
                    viewingScaleControls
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

    @ViewBuilder
    private var roadConstructionOverlay: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Draw Road", systemImage: "pencil.and.ruler")
                .font(.headline)

            if let session = roadConstructionSession {
                let resolution = RoadConstructionSolver.resolve(
                    startPoint: session.startPoint,
                    endPoint: session.currentPoint,
                    minimumLength: session.minimumLength
                )

                HStack(spacing: 12) {
                    Text("Length \(measurement(resolution?.length))")
                    Text("Rotation \(angle(resolution?.rotation))")
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)

                if let candidate = session.snapCandidate ?? session.startSnapCandidate {
                    Label(candidate.label, systemImage: "link")
                        .font(.caption)
                        .foregroundStyle(.green)
                }

                HStack(spacing: 8) {
                    Button("Commit") {
                        commitRoadConstruction()
                    }
                    .disabled(!session.canCommit)

                    Button("Cancel") {
                        cancelRoadConstruction()
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            } else {
                Text("Drag to preview a road, then release and press Commit")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        .padding(12)
    }

    private var drawRoadModeButton: some View {
        Button {
            if interactionMode == .drawRoad {
                cancelRoadConstruction()
                interactionMode = .select
            } else {
                sceneStore.selection = nil
                interactionMode = .drawRoad
            }
        } label: {
            Label(
                interactionMode == .drawRoad ? "Done" : "Draw Road",
                systemImage: interactionMode == .drawRoad
                    ? "xmark"
                    : "pencil.and.ruler"
            )
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.small)
        .accessibilityLabel(
            interactionMode == .drawRoad
                ? "Exit draw road mode"
                : "Enter draw road mode"
        )
    }

    private func updateRoadConstruction(
        from startScreenPoint: CGPoint,
        to currentScreenPoint: CGPoint,
        in frame: SitePlanFrame
    ) {
        guard roadConstructionGestureActive || roadConstructionSession == nil else {
            return
        }

        let startPoint = frame.viewport.worldPoint(from: startScreenPoint)
        let currentPoint = frame.viewport.worldPoint(from: currentScreenPoint)
        let roads = sceneStore.proposedScene.roads
        let startCandidate = RoadSnapSolver.resolve(
            pointer: startPoint,
            roads: roads,
            nodes: [],
            viewport: frame.viewport
        )
        var session = roadConstructionSession ?? RoadConstructionSession(
            rawStartPoint: startPoint,
            snappedTo: startCandidate
        )
        let currentCandidate = RoadSnapSolver.resolve(
            pointer: currentPoint,
            roads: roads,
            nodes: [],
            viewport: frame.viewport,
            activeCandidate: session.snapCandidate
        )
        session.updateCurrentPoint(
            currentPoint,
            snappedTo: currentCandidate
        )
        roadConstructionSession = session
        roadConstructionGestureActive = true
    }

    private func commitRoadConstruction() {
        guard
            let road = roadConstructionSession?.preview,
            sceneStore.addRoad(road) != nil
        else {
            return
        }

        sceneStore.selection = .road(road.id)
        roadConstructionSession = nil
        roadConstructionGestureActive = false
    }

    private func cancelRoadConstruction() {
        roadConstructionSession = nil
        roadConstructionGestureActive = false
        gestureViewport = nil
    }

    private func measurement(_ value: Float?) -> String {
        guard let value else { return "—" }
        return String(format: "%.1f m", value)
    }

    private func angle(_ value: Float?) -> String {
        guard let value else { return "—" }
        return String(format: "%.1f°", value * 180 / .pi)
    }

    private var viewingScaleControls: some View {
        HStack(spacing: 6) {
            Button {
                presentationStore.decreaseScale()
            } label: {
                Image(systemName: "minus")
            }
            .disabled(!presentationStore.viewingScale.canDecrease)
            .accessibilityLabel("Decrease viewing scale")

            Text(presentationStore.viewingScale.label)
                .monospacedDigit()
                .frame(minWidth: 42)
                .accessibilityLabel("Viewing scale")

            Button {
                presentationStore.increaseScale()
            } label: {
                Image(systemName: "plus")
            }
            .disabled(!presentationStore.viewingScale.canIncrease)
            .accessibilityLabel("Increase viewing scale")
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
    }

    private var selectedRoadID: UUID? {
        guard interactionMode.allowsRoadEditor else { return nil }

        switch sceneStore.selection {
        case .road(let roadID), .roadStrip(let roadID, _, _):
            return roadID
        case .object, .none:
            return nil
        }
    }

    private func beginDrag(
        at screenPoint: CGPoint,
        in frame: SitePlanFrame
    ) -> SitePlanDragSession? {
        let hit = PlanHitTester.hitTest(
            screenPoint: screenPoint,
            in: frame,
            selection: sceneStore.selection
        )
        let startWorldPoint = frame.viewport.worldPoint(from: screenPoint)

        switch hit {
        case .object(let objectID):
            guard let object = sceneStore.object(with: objectID) else {
                sceneStore.selection = nil
                return nil
            }

            sceneStore.selection = .object(objectID)
            sceneStore.beginHistoryTransaction("Move object")
            return SitePlanDragSession(
                target: .object(objectID),
                viewport: frame.viewport,
                startWorldPoint: startWorldPoint,
                initialObjectPosition: object.position,
                initialRoadPosition: nil
            )

        case .road(let roadID):
            guard let road = sceneStore.road(with: roadID) else {
                sceneStore.selection = nil
                return nil
            }

            sceneStore.selection = .road(roadID)
            sceneStore.beginHistoryTransaction("Move road")
            return SitePlanDragSession(
                target: .road(roadID),
                viewport: frame.viewport,
                startWorldPoint: startWorldPoint,
                initialObjectPosition: nil,
                initialRoadPosition: road.position
            )

        case .roadStrip(let roadID, let side, let kind):
            guard let road = sceneStore.road(with: roadID) else {
                sceneStore.selection = nil
                return nil
            }

            sceneStore.selection = .roadStrip(roadID, side, kind)
            sceneStore.beginHistoryTransaction("Move road")
            return SitePlanDragSession(
                target: .road(roadID),
                viewport: frame.viewport,
                startWorldPoint: startWorldPoint,
                initialObjectPosition: nil,
                initialRoadPosition: road.position
            )

        case .roadEnd(let roadID, let end):
            guard let road = sceneStore.road(with: roadID) else {
                return nil
            }

            sceneStore.selection = .road(roadID)
            sceneStore.beginHistoryTransaction("Resize road")
            return SitePlanDragSession(
                target: .roadEnd(roadID, end),
                viewport: frame.viewport,
                startWorldPoint: startWorldPoint,
                initialObjectPosition: nil,
                initialRoadPosition: road.position
            )

        case .roadRotation:
            return nil

        case .empty:
            sceneStore.selection = nil
            return nil
        }
    }

    private func updateDrag(
        _ session: SitePlanDragSession,
        at screenPoint: CGPoint
    ) {
        let worldPoint = session.viewport.worldPoint(from: screenPoint)
        let delta = worldPoint - session.startWorldPoint

        switch session.target {
        case .object(let objectID):
            guard let initialPosition = session.initialObjectPosition else { return }
            sceneStore.moveObject(
                id: objectID,
                to: initialPosition + SIMD3<Float>(delta.x, 0, delta.y)
            )

        case .road(let roadID):
            guard let initialPosition = session.initialRoadPosition else { return }
            sceneStore.moveRoad(
                id: roadID,
                to: initialPosition + delta
            )

        case .roadEnd(let roadID, let end):
            guard let road = sceneStore.road(with: roadID) else { return }
            let direction = SIMD2<Float>(
                sin(road.rotation),
                cos(road.rotation)
            )
            let signedDistance = simd_dot(
                worldPoint - road.position,
                direction
            )
            let length: Float

            switch end {
            case .negative:
                length = max(1, -signedDistance * 2)
            case .positive:
                length = max(1, signedDistance * 2)
            }

            sceneStore.resizeRoad(id: roadID, to: length)
        }
    }
}

private enum SitePlanRenderer {
    static func draw(
        _ frame: SitePlanFrame,
        selection: SiteSelection?,
        roadConstructionSession: RoadConstructionSession?,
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

        if let roadConstructionSession {
            drawRoadConstructionPreview(
                roadConstructionSession,
                in: &context,
                viewport: viewport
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

        drawSelectionOverlay(
            selection,
            projection: projection,
            in: &context,
            viewport: viewport,
            size: size
        )
        drawBoundaryHandles(
            frame.boundary,
            in: &context,
            viewport: viewport
        )
    }

    private static func drawRoadConstructionPreview(
        _ session: RoadConstructionSession,
        in context: inout GraphicsContext,
        viewport: PlanViewport
    ) {
        if let road = session.preview {
            var previewContext = context
            previewContext.opacity = 0.52
            drawRoad(
                RoadPlanGeometry.make(from: road),
                in: &previewContext,
                viewport: viewport,
                size: viewport.canvasSize
            )
        }

        let start = viewport.screenPoint(for: session.startPoint)
        let current = viewport.screenPoint(for: session.currentPoint)
        let rawCurrent = viewport.screenPoint(for: session.rawCurrentPoint)
        let radius: CGFloat = 7

        var guide = Path()
        guide.move(to: start)
        guide.addLine(to: current)
        context.stroke(
            guide,
            with: .color(.accentColor.opacity(0.9)),
            style: StrokeStyle(lineWidth: 2, dash: [6, 4])
        )

        if session.snapCandidate != nil {
            let snapRadius: CGFloat = 12
            let snapIndicator = Path(
                ellipseIn: CGRect(
                    x: current.x - snapRadius,
                    y: current.y - snapRadius,
                    width: snapRadius * 2,
                    height: snapRadius * 2
                )
            )
            context.stroke(
                snapIndicator,
                with: .color(.green),
                lineWidth: 3
            )

            if rawCurrent != current {
                var snapGuide = Path()
                snapGuide.move(to: rawCurrent)
                snapGuide.addLine(to: current)
                context.stroke(
                    snapGuide,
                    with: .color(.green.opacity(0.8)),
                    style: StrokeStyle(lineWidth: 1, dash: [3, 3])
                )
            }
        }

        for point in [start, current] {
            let handle = Path(
                ellipseIn: CGRect(
                    x: point.x - radius,
                    y: point.y - radius,
                    width: radius * 2,
                    height: radius * 2
                )
            )
            context.fill(handle, with: .color(.accentColor))
            context.stroke(handle, with: .color(.white), lineWidth: 1)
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

    private static func drawBoundaryHandles(
        _ boundary: SiteBoundary,
        in context: inout GraphicsContext,
        viewport: PlanViewport
    ) {
        guard !boundary.bounds.isEmpty else { return }

        for handle in SiteBoundaryHandle.allCases {
            let mapped = viewport.screenPoint(
                for: handle.worldPoint(in: boundary.bounds)
            )
            let radius: CGFloat = 7
            let handlePath = Path(
                ellipseIn: CGRect(
                    x: mapped.x - radius,
                    y: mapped.y - radius,
                    width: radius * 2,
                    height: radius * 2
                )
            )
            context.fill(handlePath, with: .color(.accentColor))
            context.stroke(handlePath, with: .color(.white), lineWidth: 1)
        }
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

    private static func drawSelectionOverlay(
        _ selection: SiteSelection?,
        projection: SitePlanProjection,
        in context: inout GraphicsContext,
        viewport: PlanViewport,
        size: CGSize
    ) {
        guard let selection else { return }

        switch selection {
        case .object(let objectID):
            guard let object = projection.objects.first(where: { $0.id == objectID }) else {
                return
            }

            let path = polygonPath(
                object.footprint,
                viewport: viewport,
                size: size
            )
            context.fill(path, with: .color(.accentColor.opacity(0.18)))
            context.stroke(
                path,
                with: .color(.accentColor),
                lineWidth: 3
            )

        case .road(let roadID):
            guard let road = projection.roads.first(where: { $0.roadID == roadID }) else {
                return
            }

            drawSelectedRoad(
                road,
                in: &context,
                viewport: viewport,
                size: size
            )

        case .roadStrip(let roadID, let side, let kind):
            guard let road = projection.roads.first(where: { $0.roadID == roadID }) else {
                return
            }

            drawSelectedRoad(
                road,
                in: &context,
                viewport: viewport,
                size: size
            )

            if let strip = road.strips.first(where: {
                $0.side == side && $0.kind == kind
            }) {
                let stripPath = polygonPath(
                    strip.polygon,
                    viewport: viewport,
                    size: size
                )
                context.fill(stripPath, with: .color(.accentColor.opacity(0.22)))
                context.stroke(
                    stripPath,
                    with: .color(.accentColor),
                    lineWidth: 3
                )
            }
        }

        if let roadID = selectedRoadID(from: selection),
           let road = projection.roads.first(where: { $0.roadID == roadID }) {
            drawRoadResizeHandles(
                for: road,
                in: &context,
                viewport: viewport
            )
            drawRoadRotationHandle(
                for: road,
                in: &context,
                viewport: viewport
            )
        }
    }

    private static func drawSelectedRoad(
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
        context.stroke(
            outerPath,
            with: .color(.accentColor),
            lineWidth: 3
        )
    }

    private static func drawRoadResizeHandles(
        for road: RoadPlanGeometry,
        in context: inout GraphicsContext,
        viewport: PlanViewport
    ) {
        for point in road.centerline {
            let mapped = viewport.screenPoint(for: point)
            let radius: CGFloat = 7
            let handle = Path(
                ellipseIn: CGRect(
                    x: mapped.x - radius,
                    y: mapped.y - radius,
                    width: radius * 2,
                    height: radius * 2
                )
            )
            context.fill(handle, with: .color(.accentColor))
            context.stroke(handle, with: .color(.white), lineWidth: 1)
        }
    }

    private static func drawRoadRotationHandle(
        for road: RoadPlanGeometry,
        in context: inout GraphicsContext,
        viewport: PlanViewport
    ) {
        let endpoint = viewport.screenPoint(for: road.centerline.last ?? .zero)
        let handle = viewport.screenPoint(for: road.rotationHandlePoint)

        var connector = Path()
        connector.move(to: endpoint)
        connector.addLine(to: handle)
        context.stroke(
            connector,
            with: .color(.orange.opacity(0.9)),
            style: StrokeStyle(lineWidth: 2, dash: [4, 3])
        )

        let radius: CGFloat = 11
        let handlePath = Path(
            ellipseIn: CGRect(
                x: handle.x - radius,
                y: handle.y - radius,
                width: radius * 2,
                height: radius * 2
            )
        )
        context.fill(handlePath, with: .color(.orange))
        context.stroke(handlePath, with: .color(.white), lineWidth: 2)

        let innerRadius: CGFloat = 4
        let innerHandlePath = Path(
            ellipseIn: CGRect(
                x: handle.x - innerRadius,
                y: handle.y - innerRadius,
                width: innerRadius * 2,
                height: innerRadius * 2
            )
        )
        context.fill(innerHandlePath, with: .color(.white))
    }

    private static func selectedRoadID(from selection: SiteSelection?) -> UUID? {
        switch selection {
        case .road(let roadID), .roadStrip(let roadID, _, _):
            return roadID
        case .object, .none:
            return nil
        }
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
