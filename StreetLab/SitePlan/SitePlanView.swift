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
    @State private var startNode: UUID?
    @State private var previewPoint: SIMD2<Float>?
    @State private var message: String?
    @State private var interactionMode: SitePlanInteractionMode = .select
    @State private var gestureViewport: PlanViewport?

    @State private var stroke: TerrainStroke?
    @State private var brush = TerrainBrush.raise
    @State private var radius: Float = 5
    @State private var strength: Float = 0.5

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
                            drawElevation(frame.viewport, in: &context)
                            SitePlanRenderer.draw(
                                frame,
                                selection: interactionMode == .select
                                    ? sceneStore.selection
                                    : nil,
                                startNode: startNode, previewPoint: previewPoint,
                                in: &context
                            )
                            if let stroke {
                                let center = frame.viewport.screenPoint(for: stroke.point)
                                let r = CGFloat(stroke.radius / frame.viewport.worldDistance(forScreenDistance: 1))
                                let ring = Path(ellipseIn: CGRect(x: center.x-r,y: center.y-r,width: 2*r,height: 2*r))
                                context.stroke(ring,with: .color(.white),lineWidth: 2)
                            }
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

                                if interactionMode == .terrain {
                                    if stroke == nil {
                                        stroke = TerrainStroke(site: sceneStore.proposedScene,
                                            start: frame.viewport.worldPoint(from: value.startLocation),
                                            tool: brush,radius: radius,strength: strength)
                                    }
                                    let p = frame.viewport.worldPoint(from: value.location)
                                    message = stroke?.contains(p) == true ? nil : "Paint inside the terrain grid."
                                    stroke?.move(to: p)
                                    return
                                }
                                if interactionMode != .select {
                                    updateNetwork(value, viewport: frame.viewport, ended: false)
                                    return
                                }

                                // A zero-distance drag is also our tap
                                // recognizer. Wait for a very small movement
                                // before starting any canonical mutation.
                                // The tap path below selects without moving.
                                if dragSession == nil,
                                   rotationSession == nil,
                                   boundaryResizeSession == nil,
                                   !SitePlanGesturePolicy.hasPassedManipulationThreshold(
                                       value.translation
                                   ) {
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
                            .onEnded { value in
                                if interactionMode == .terrain {
                                    if var finished = stroke, let gestureViewport {
                                        finished.move(to: gestureViewport.worldPoint(from: value.location))
                                        sceneStore.commitTerrain(finished)
                                    }
                                    stroke = nil
                                    gestureViewport = nil
                                    return
                                }
                                if interactionMode != .select {
                                    if let gestureViewport {
                                        updateNetwork(value, viewport: gestureViewport, ended: true)
                                    }
                                    gestureViewport = nil
                                    return
                                }

                                if dragSession == nil,
                                   rotationSession == nil,
                                   boundaryResizeSession == nil,
                                   !SitePlanGesturePolicy.hasPassedManipulationThreshold(
                                       value.translation
                                   ) {
                                    let frame = SitePlanFrame(
                                        site: sceneStore.proposedScene,
                                        canvasSize: geometry.size,
                                        viewport: gestureViewport
                                    )
                                    selectPlanItem(
                                        at: value.startLocation,
                                        in: frame
                                    )
                                }

                                if let session = dragSession, session.isBending {
                                    updateDrag(session, at: value.location)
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
                .frame(minHeight: 240)

                networkControls.font(.caption)
                    .onChange(of: sceneStore.proposedScene.id) { changeMode(.select) }
                if interactionMode.allowsRoadEditor,
                   dragSession == nil || dragSession?.isBending == true,
                   rotationSession == nil,
                   boundaryResizeSession == nil,
                   let selectedRoadID {
                    ScrollView {
                        RoadEditorView(sceneStore: sceneStore, roadID: selectedRoadID)
                    }
                    .frame(maxHeight: 190)
                }

                HStack(spacing: 16) {
                    Button("Select") { changeMode(.select) }
                    Button("Add Node") { changeMode(.addNode) }
                        .tint(interactionMode == .addNode ? Color.accentColor : .secondary)
                    Button("Connect Nodes") { changeMode(.drawRoad) }
                        .tint(interactionMode == .drawRoad ? Color.accentColor : .secondary)
                    Button("Terrain") { changeMode(.terrain) }
                        .tint(interactionMode == .terrain ? Color.accentColor : .secondary)
                    Spacer()
                    viewingScaleControls
                }
                .font(.caption)
            }
            .padding(20)
            .navigationTitle("Site Plan")
        }
        .frame(minWidth: 600, minHeight: 500)
    }

    @ViewBuilder
    private var networkControls: some View {
        let site = sceneStore.proposedScene
        let net = site.roadNetwork
        if interactionMode == .terrain {
            VStack {
                HStack {
                    Picker("Brush",selection: $brush) {
                        ForEach(TerrainBrush.allCases,id: \.self) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.segmented)
                    Button("Done") { changeMode(.select) }
                }
                HStack {
                    Text("Radius \(radius, specifier: "%.0f") m")
                    Slider(value: $radius, in: 1...30, step: 1)
                    Text("Strength \(strength * 100, specifier: "%.0f")%")
                    Slider(value: $strength, in: 0.05...1, step: 0.05)
                }
                Text(message ?? "Drag to sculpt. Release to update 3D. Orange above zero · Blue below zero")
            }
        } else if interactionMode != .select {
            HStack {
                Text(message ?? (interactionMode == .addNode
                    ? "Tap the site, a road or a crossing to place a node."
                    : startNode == nil ? "Tap two nodes or drag between them." : "Choose the destination node."))
                Spacer()
                Button("Cancel") { changeMode(.select) }
            }
        } else if case .node(let id) = sceneStore.selection, let node = net.node(id) {
            let links = net.links(id)
            let surface = JunctionSurface(site)
            VStack(alignment: .leading) {
                HStack {
                    Text(node.name).bold()
                    Text(surface.types[id] ?? "")
                    let corridors = Set(links.compactMap { net.edge($0.roadID)?.corridorID })
                    Text("\(corridors.count) streets · \(links.count) arms")
                    Spacer()
                    Button("Connect") { changeMode(.drawRoad); startNode = id }
                    Button("Delete", role: .destructive) { sceneStore.disconnect(id) }
                }
                if surface.unsupported.contains(id) {
                    Text("Insufficient space or unsupported angle. Showing untrimmed roads.").foregroundStyle(.orange)
                }
                if !links.isEmpty { Text("Drag this node to reshape its connected segments.") }
                ScrollView(.horizontal) {
                    HStack {
                        if surface.faces.contains(where: { $0.node == id }) {
                            Toggle("Join sidewalks", isOn: Binding(
                                get: { node.continuousSidewalks },
                                set: { sceneStore.setSidewalks($0, at: id) }))
                            Button("Reset corners") { sceneStore.setSidewalks(true, at: id) }
                        }
                        ForEach(links, id: \.roadID) { link in
                            if let i = site.roads.firstIndex(where: { $0.id == link.roadID }) {
                                Button("Disconnect segment \(i+1)") { sceneStore.disconnect(id, road: link.roadID) }
                            }
                        }
                    }
                }
            }
            .controlSize(.small)
        }
    }

    // Bounded overview. Exact elevations and normals always come from TerrainSampler.
    private func drawElevation(_ viewport: PlanViewport, in context: inout GraphicsContext) {
        let site = sceneStore.proposedScene
        guard let field = stroke?.field ?? site.terrain.heightfield else { return }
        let values = stroke?.heights ?? field.heights
        let b = site.boundary.bounds
        let top = viewport.screenPoint(for: [b.minX,b.maxZ])
        let bottom = viewport.screenPoint(for: [b.maxX,b.minZ])
        var layer = context
        layer.clip(to: Path(CGRect(x: top.x,y: top.y,width: bottom.x-top.x,height: bottom.y-top.y)))
        let step = max(1,(max(field.columns,field.rows)+127)/128)
        for z in stride(from: 0,to: field.rows,by: step) {
            for x in stride(from: 0,to: field.columns,by: step) {
                let h = values[z*field.columns+x]
                guard h != 0 else { continue }
                let p = field.frame.sitePoint(column: x,row: z)
                let half = field.frame.spacing*Float(step)/2
                let a = viewport.screenPoint(for: p-half)
                let c = viewport.screenPoint(for: p+half)
                let rect = CGRect(x: a.x,y: c.y,width: c.x-a.x,height: a.y-c.y)
                let color: Color = h > 0 ? .orange : .cyan
                layer.fill(Path(rect),with: .color(color.opacity(min(0.85,0.12+abs(Double(h))*0.22))))
            }
        }
    }

    private func changeMode(_ mode: SitePlanInteractionMode) {
        stroke = nil
        gestureViewport = nil
        startNode = nil
        previewPoint = nil
        message = nil
        sceneStore.selection = nil
        interactionMode = mode
    }

    private func nearest(_ point: CGPoint, _ viewport: PlanViewport) -> RoadNode? {
        let p = viewport.worldPoint(from: point)
        let radius = viewport.worldDistance(forScreenDistance: 18)
        return sceneStore.proposedScene.roadNetwork.visibleNodes.filter {
            simd_distance($0.position,p) <= radius
        }.min { simd_distance($0.position,p) < simd_distance($1.position,p) }
    }

    private func updateNetwork(_ value: DragGesture.Value, viewport: PlanViewport, ended: Bool) {
        let site = sceneStore.proposedScene
        let p = viewport.worldPoint(from: value.location)
        if interactionMode == .addNode {
            previewPoint = site.nodeTarget(p, radius: viewport.worldDistance(forScreenDistance: 14))
            if ended {
                if let point = previewPoint, let id = sceneStore.placeNode(point) {
                    changeMode(.select)
                    sceneStore.selection = .node(id)
                } else { message = "Choose a point inside the site." }
            }
            return
        }
        if let id = startNode, site.roadNetwork.node(id) == nil { startNode = nil }
        let hit = nearest(value.location, viewport)
        let origin = nearest(value.startLocation, viewport)
        if startNode == nil {
            startNode = origin?.id
            if startNode != nil { message = nil }
        }
        previewPoint = hit?.position ?? p
        guard ended else { return }
        previewPoint = nil
        guard let startNode, let hit else {
            message = "Choose an existing node."
            return
        }
        if hit.id == startNode { message = "Choose the destination node."; return }
        guard sceneStore.connectNodes(startNode, hit.id) != nil else {
            message = "Road is too short or overlaps an existing road."
            return
        }
        changeMode(.select)
        sceneStore.selection = .node(hit.id)
    }

    private func selectPlanItem(
        at screenPoint: CGPoint,
        in frame: SitePlanFrame
    ) {
        switch PlanHitTester.hitTest(
            screenPoint: screenPoint,
            in: frame,
            selection: sceneStore.selection
        ) {
        case .node(let id): sceneStore.selection = .node(id)
        case .object(let objectID):
            sceneStore.selection = .object(objectID)
        case .road(let roadID):
            sceneStore.selection = .road(roadID)
        case .roadStrip(let roadID, let side, let kind):
            sceneStore.selection = .roadStrip(roadID, side, kind)
        case .curvature(let roadID), .roadEnd(let roadID, _), .roadRotation(let roadID):
            sceneStore.selection = .road(roadID)
        case .empty:
            sceneStore.selection = nil
        }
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
        case .node, .object, .none:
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
        case .node(let id):
            guard let node = sceneStore.proposedScene.roadNetwork.node(id) else { return nil }
            sceneStore.selection = .node(id)
            sceneStore.beginHistoryTransaction("Move node")
            return SitePlanDragSession(target: .node(id), viewport: frame.viewport,
                startWorldPoint: startWorldPoint, initialObjectPosition: nil, initialRoadPosition: node.position)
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

        case .curvature(let id):
            guard let road = sceneStore.road(with: id) else { return nil }
            sceneStore.beginHistoryTransaction("Bend road")
            return SitePlanDragSession(target: .curvature(road), viewport: frame.viewport,
                startWorldPoint: startWorldPoint, initialObjectPosition: nil, initialRoadPosition: nil)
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
        case .curvature(let road):
            let snap = session.viewport.worldDistance(forScreenDistance: 4)
            if let shape = RoadCurveSolver.resolve(road, delta: delta, snap: snap) {
                sceneStore.setRoadAlignment(id: road.id, to: shape)
            }
        case .node(let id):
            if let start = session.initialRoadPosition { sceneStore.moveNode(id, to: start + delta) }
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

enum SitePlanRenderer {
    static func draw(
        _ frame: SitePlanFrame,
        selection: SiteSelection?,
        startNode: UUID?, previewPoint: SIMD2<Float>?,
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

        for piece in projection.surface.pieces {
            drawRoad(
                RoadPlanGeometry.make(from: piece),
                in: &context,
                viewport: viewport,
                size: size
            )
        }

        // Fill each material once to avoid antialiasing seams along internal edges.
        for walk in [false,true] {
            var path = Path()
            for face in projection.surface.faces where face.sidewalk == walk {
                path.addPath(polygonPath(face.points, viewport: viewport, size: size))
            }
            context.fill(path, with: .color(walk ? .yellow : .gray))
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
        if let previewPoint {
            let end = viewport.screenPoint(for: previewPoint)
            if let startNode, let start = projection.network.node(startNode) {
                var line = Path()
                line.move(to: viewport.screenPoint(for: start.position))
                line.addLine(to: end)
                context.stroke(line, with: .color(.green), style: StrokeStyle(lineWidth: 3, dash: [6,4]))
            }
            context.stroke(Path(ellipseIn: CGRect(x: end.x-12,y: end.y-12,width: 24,height: 24)),
                with: .color(.green), lineWidth: 2)
        }
        for node in projection.network.visibleNodes {
            let p = viewport.screenPoint(for: node.position)
            let active = selection == .node(node.id) || startNode == node.id
            let circle = Path(ellipseIn: CGRect(x: p.x-8,y: p.y-8,width: 16,height: 16))
            context.fill(circle, with: .color(active ? .orange : projection.network.links(node.id).isEmpty ? .black : .blue))
            context.stroke(circle, with: .color(.white), lineWidth: active ? 3 : 1.5)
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
        case .node(let id):
            for link in projection.network.links(id) {
                if let road = projection.roads.first(where: { $0.roadID == link.roadID }) {
                    drawSelectedRoad(road, in: &context, viewport: viewport, size: size)
                }
            }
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
            let p = viewport.screenPoint(for: road.curveHandle)
            var diamond = Path()
            diamond.move(to: CGPoint(x: p.x,y: p.y-10))
            diamond.addLine(to: CGPoint(x: p.x+10,y: p.y))
            diamond.addLine(to: CGPoint(x: p.x,y: p.y+10))
            diamond.addLine(to: CGPoint(x: p.x-10,y: p.y))
            diamond.closeSubpath()
            context.fill(diamond,with: .color(.purple))
            context.stroke(diamond,with: .color(.white),lineWidth: 2)
            guard !projection.network.connected(roadID) else { return }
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
        for point in [road.centerline.first,road.centerline.last].compactMap({ $0 }) {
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
        case .node, .object, .none:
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
