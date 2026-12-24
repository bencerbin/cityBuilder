import Foundation
import RealityKit
import simd

private struct RenderedRoadPiece: Component {
    let road: RoadSegment
}

/// Converts the canonical model into a RealityKit entity hierarchy.
/// Geometry is intentionally simple: stable entity identity matters more than mesh detail.
@MainActor
struct StreetSceneBuilder {
    let registry: EntityRegistry

    init(registry: EntityRegistry = EntityRegistry()) {
        self.registry = registry
    }

    func makeScene(from model: UrbanScene = .demo) -> Entity {
        makeScene(from: model.embeddedAsSiteScene())
    }

    func makeScene(from site: SiteScene) -> Entity {
        let root = Entity()
        root.name = "StreetLabScene"

        addBasePlate(to: root, boundary: site.boundary)
        addNetwork(to: root, site: site)
        site.urbanSceneProjection.objects.forEach { add($0, to: root) }
        addSelectionSurface(to: root, boundary: site.boundary)

        // Keep the scene close to eye level in the simulator while retaining metre units.
        root.position = [0, -0.02, 0]
        return root
    }

    /// Replaces only the derived road hierarchy. Object entities and their
    /// stable registry identities remain untouched during road edits.
    func replaceRoads(in root: Entity, roads: [RoadSegment]) {
        root.findEntity(named: "Roads")?.removeFromParent()
        addRoads(to: root, roads: roads)
    }

    /// Rebuilds only the derived site plate and its interaction surface.
    /// Canonical objects and road entities remain untouched.
    func replaceBasePlate(in root: Entity, boundary: SiteBoundary) {
        root.findEntity(named: "BasePlate")?.removeFromParent()
        root.findEntity(named: "SelectionSurface")?.removeFromParent()
        addBasePlate(to: root, boundary: boundary)
        addSelectionSurface(to: root, boundary: boundary)
    }

    /// Builds a transient visual preview for an active catalogue placement.
    ///
    /// The preview intentionally has no SceneObjectComponent, collision shape,
    /// or registry entry. It is a visual projection of PlacementSession only.
    func makePlacementPreview(
        for definition: AssetDefinition,
        session: PlacementSession,
        opacity: Float = 0.42
    ) -> Entity? {
        let preview = Entity()
        preview.name = "PlacementPreview-\(session.id.uuidString)"
        preview.position = session.position
        preview.orientation = simd_quatf(angle: session.rotation, axis: [0, 1, 0])
        preview.scale = VisualSizingPolicy.scale(
            for: session.size,
            relativeTo: definition.defaultSize
        )

        switch definition.source {
        case .procedural(let kind):
            addPreviewObject(
                kind: kind,
                size: definition.defaultSize,
                color: definition.defaultColor,
                opacity: opacity,
                to: preview
            )
        case .proceduralStreet:
            addPreviewBox(
                size: definition.defaultSize,
                color: definition.defaultColor,
                opacity: opacity,
                to: preview
            )
        case .usdZ:
            // USDZ assets are preloaded before placement begins. Keeping this
            // container empty avoids showing a misleading procedural stand-in
            // while the real model is still loading.
            break
        }

        return preview
    }

    private func addBasePlate(to root: Entity, boundary: SiteBoundary) {
        let bounds = boundary.bounds
        guard bounds.width > 0, bounds.depth > 0 else { return }

        let plate = Entity()
        plate.name = "BasePlate"
        let surface = ModelEntity(
            mesh: .generateBox(size: [bounds.width, SiteSurface.plate.thickness, bounds.depth]),
            materials: [
                SimpleMaterial(
                    color: .init(red: 0.20, green: 0.22, blue: 0.24, alpha: 1),
                    isMetallic: false
                )
            ]
        )
        surface.name = "BasePlateSurface"
        surface.position = [
            (bounds.minX + bounds.maxX) / 2,
            SiteSurface.plate.center,
            (bounds.minZ + bounds.maxZ) / 2
        ]
        plate.addChild(surface)
        root.addChild(plate)
    }

    private func addSelectionSurface(to root: Entity, boundary: SiteBoundary) {
        let bounds = boundary.bounds
        let width = max(bounds.width, 100)
        let depth = max(bounds.depth, 100)
        let centerX = bounds.isEmpty ? 0 : (bounds.minX + bounds.maxX) / 2
        let centerZ = bounds.isEmpty ? 0 : (bounds.minZ + bounds.maxZ) / 2
        let surface = Entity()
        surface.name = "SelectionSurface"
        surface.position = [centerX, SiteSurface.selection.center, centerZ]
        surface.components.set(BackgroundSurfaceComponent())
        surface.components.set(InputTargetComponent())
        surface.components.set(
            CollisionComponent(
                shapes: [.generateBox(size: [width, SiteSurface.selection.thickness, depth])]
            )
        )
        root.addChild(surface)
    }

    func replaceRoads(in root: Entity, site: SiteScene) {
        addNetwork(to: root, site: site)
    }

    private func addNetwork(to root: Entity, site: SiteScene) {
        let surface = JunctionSurface(site)
        let parent: Entity
        if let existing = root.findEntity(named: "Roads") {
            parent = existing
            // Compare the final pieces, since neighboring junctions can change
            // the cuts even when a canonical road hasn't been edited.
            var reusable = [UUID:Entity]()
            for child in Array(existing.children) {
                guard let piece = child.components[RenderedRoadPiece.self] else {
                    child.removeFromParent()
                    continue
                }
                reusable[piece.road.id] = child
            }
            for road in surface.pieces {
                let previous = reusable.removeValue(forKey: road.id)
                if previous?.components[RenderedRoadPiece.self]?.road == road { continue }
                previous?.removeFromParent()
                addRoad(road,to: existing)
            }
            for child in reusable.values { child.removeFromParent() }
        } else {
            addRoads(to: root, roads: surface.pieces)
            guard let container = root.findEntity(named: "Roads") else { return }
            parent = container
        }
        let sidewalk = SiteSurface.road(.sidewalk).top
        let pavement = SiteSurface.road(.vehicleLane).top
        var curbVertices = [SIMD3<Float>]()
        for curb in surface.curbs {
            let a = SiteCoordinates.world(curb.a, elevation: sidewalk)
            let b = SiteCoordinates.world(curb.b, elevation: sidewalk)
            let down = SIMD3<Float>(0,pavement-sidewalk,0)
            curbVertices += [a,b,b+down,a,b+down,a+down]
        }
        if !curbVertices.isEmpty {
            var mesh = MeshDescriptor()
            mesh.positions = MeshBuffers.Positions(curbVertices)
            mesh.primitives = .triangles(curbVertices.indices.map { UInt32($0) })
            do {
                let entity = ModelEntity(mesh: try MeshResource.generate(from: [mesh]), materials: [material(.trim)])
                entity.name = "JunctionCurbs"
                parent.addChild(entity)
            } catch { assertionFailure("Curb mesh: \(error)") }
        }
        for walk in [false,true] {
            let points = surface.faces.filter { $0.sidewalk == walk }.flatMap { $0.points.reversed() }
            guard !points.isEmpty else { continue }
            var mesh = MeshDescriptor()
            mesh.positions = MeshBuffers.Positions(points.map {
                SiteCoordinates.world($0, elevation: walk ? sidewalk : pavement)
            })
            mesh.primitives = .triangles(points.indices.map { UInt32($0) })
            do {
                let entity = ModelEntity(mesh: try MeshResource.generate(from: [mesh]),
                    materials: [material(walk ? .sidewalk : .road)])
                entity.name = walk ? "JunctionSidewalks" : "JunctionPavement"
                parent.addChild(entity)
            } catch { assertionFailure("Junction mesh: \(error)") }
        }
    }

    private func addRoads(to root: Entity, roads: [RoadSegment]) {
        let roadsEntity = Entity()
        roadsEntity.name = "Roads"

        for road in roads {
            addRoad(road, to: roadsEntity)
        }

        root.addChild(roadsEntity)
    }

    private func addRoad(_ road: RoadSegment, to parent: Entity) {
        let street = Entity()
        street.name = "Road-\(road.id.uuidString)"
        street.components.set(RenderedRoadPiece(road: road))
        street.position = SiteCoordinates.world(road.position, elevation: road.elevation)
        street.orientation = simd_quatf(angle: road.rotation, axis: [0, 1, 0])

        let samples = road.alignment == .straight ? [] : road.samples()
        for segment in road.crossSection.segments {
            let layer = SiteSurface.road(segment.kind)
            let height = layer.thickness
            let y = layer.center
            let color: UrbanColor

            switch segment.kind {
            case .sidewalk:
                color = .sidewalk
            case .bikeLane:
                color = .bikeLane
            case .parking:
                color = .parking
            case .vehicleLane:
                color = .road
            }

            let centerX = (segment.minX + segment.maxX) / 2
            let name = "\(segment.kind.rawValue)-\(segment.side.rawValue)"
            if !samples.isEmpty {
                addCurvedStrip(segment, name: name, samples: samples, road: road,
                               top: layer.top, height: height, color: color, to: street)
                continue
            }
            let strip = addBox(
                name: name,
                size: [segment.width, height, road.length],
                position: [centerX, y, 0],
                color: color,
                to: street
            )
            guard segment.width > 0.2 else { continue }
            let edge = (segment.side == .negativeX ? Float(1) : -1) * (segment.width / 2 - 0.07)
            func stripe(_ name: String, _ x: Float, _ z: Float, _ width: Float, _ length: Float, _ paint: UrbanColor) {
                addBox(name: name, size: [width,SiteSurface.markingThickness,length], position: [x,height / 2 + SiteSurface.markingThickness/2,z], color: paint, to: strip)
            }
            switch segment.kind {
            case .sidewalk:
                stripe("Curb",edge,0,0.13,road.length,.trim)
            case .bikeLane:
                stripe("CycleLine",edge,0,0.09,road.length,.sidewalk)
            case .parking, .vehicleLane:
                let parking = segment.kind == .parking
                guard parking || segment.side == .positiveX else { continue }
                let count = Int(min(128,road.length / (parking ? 5.5 : 4)))
                for index in 0..<count {
                    let z = road.length * ((Float(index) + 0.5) / Float(count) - 0.5)
                    if parking { stripe("BayLine",0,z,segment.width * 0.9,0.09,.sidewalk) }
                    else { stripe("CenterDash",edge,z,0.11,1.8,.trim) }
                }
            }
        }

        parent.addChild(street)
    }

    private func addCurvedStrip(_ segment: StreetSectionSegment, name: String,
                                samples: [RoadSample], road: RoadSegment, top: Float,
                                height: Float, color: UrbanColor, to street: Entity) {
        let axis = SIMD2<Float>(sin(road.rotation),cos(road.rotation))
        let right = SIMD2<Float>(axis.y,-axis.x)
        func vertex(_ s: RoadSample, _ x: Float, _ y: Float) -> SIMD3<Float> {
            let p = s.offset(x)-road.position
            return [simd_dot(p,right),y,simd_dot(p,axis)]
        }
        var vertices = [SIMD3<Float>]()
        func quad(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>, _ d: SIMD3<Float>) {
            vertices += [a,b,c,a,c,d]
        }
        func emit(_ label: String, _ paint: UrbanColor, parent: Entity) -> Entity? {
            guard !vertices.isEmpty else { return nil }
            var mesh = MeshDescriptor()
            mesh.positions = MeshBuffers.Positions(vertices)
            mesh.primitives = .triangles(vertices.indices.map { UInt32($0) })
            do {
                let model = ModelEntity(mesh: try MeshResource.generate(from: [mesh]), materials: [material(paint)])
                model.name = label
                parent.addChild(model)
                vertices.removeAll(keepingCapacity: true)
                return model
            } catch { assertionFailure("Curved road mesh: \(error)"); return nil }
        }
        let l = segment.minX, r = segment.maxX
        for (a,b) in zip(samples,samples.dropFirst()) {
            quad(vertex(a,l,top),vertex(b,l,top),vertex(b,r,top),vertex(a,r,top))
            let bottom = top-height
            quad(vertex(a,l,bottom),vertex(b,l,bottom),vertex(b,l,top),vertex(a,l,top))
            quad(vertex(a,r,top),vertex(b,r,top),vertex(b,r,bottom),vertex(a,r,bottom))
        }
        guard let strip = emit(name,color,parent: street), segment.width > 0.2 else { return }
        let edge = segment.side == .negativeX ? r-0.07 : l+0.07
        let length = road.centerline.length
        var label: String, width: Float, paint: UrbanColor
        var ranges = [ClosedRange<Float>]()
        switch segment.kind {
        case .sidewalk, .bikeLane:
            let walk = segment.kind == .sidewalk
            label = walk ? "Curb" : "CycleLine"
            width = walk ? 0.13 : 0.09
            paint = walk ? .trim : .sidewalk
            ranges = [0...length]
        case .vehicleLane, .parking:
            let bay = segment.kind == .parking
            guard bay || segment.side == .positiveX else { return }
            let count = Int(min(128,length / (bay ? 5.5 : 4)))
            label = bay ? "BayLine" : "CenterDash"
            width = bay ? segment.width*0.9 : 0.11
            paint = bay ? .sidewalk : .trim
            let half: Float = bay ? 0.045 : 0.9
            for i in 0..<count {
                let mid = length*(Float(i)+0.5)/Float(count)
                ranges.append((mid-half)...(mid+half))
            }
        }
        let x = segment.kind == .parking ? (l+r)/2 : edge
        for (a,b) in zip(samples,samples.dropFirst()) {
            for range in ranges {
                let start = max(a.distance,range.lowerBound), end = min(b.distance,range.upperBound)
                guard end > start else { continue }
                func mark(_ distance: Float, _ offset: Float) -> SIMD3<Float> {
                    let p = vertex(a,offset,top+SiteSurface.markingThickness), q = vertex(b,offset,top+SiteSurface.markingThickness)
                    return p + (q-p)*((distance-a.distance)/(b.distance-a.distance))
                }
                quad(mark(start,x-width/2),mark(end,x-width/2),mark(end,x+width/2),mark(start,x+width/2))
            }
        }
        _ = emit(label,paint,parent: strip)
    }

    @discardableResult
    func add(_ object: UrbanObject, to root: Entity) -> Entity {
        let entity = Entity()
        entity.name = "\(object.kind.rawValue)-\(object.id.uuidString)"
        entity.components.set(SceneObjectComponent(objectID: object.id))
        entity.components.set(InputTargetComponent())
        entity.components.set(CollisionComponent(shapes: [interactionShape(for: object)]))
        entity.components.set(HoverEffectComponent())
        entity.position = object.position
        entity.orientation = simd_quatf(angle: object.rotation, axis: [0, 1, 0])

        switch object.kind {
        case .building:
            addBox(name: "Building", size: object.size, position: .zero, color: object.color, to: entity)
        case .warmMidRise:
            addWarmMidRise(to: entity, size: object.size, color: object.color)
        case .apartmentBlock:
            if object.assetID == nil {
                addApartmentBlock(to: entity, size: object.size, color: object.color)
            }
        case .tree:
            let trunk = ModelEntity(mesh: .generateCylinder(height: object.size.y, radius: object.size.x * 0.18), materials: [material(.trunk)])
            trunk.position.y = object.size.y / 2
            entity.addChild(trunk)

            let canopy = ModelEntity(mesh: .generateSphere(radius: object.size.x), materials: [material(.tree)])
            canopy.position.y = object.size.y + object.size.x * 0.55
            entity.addChild(canopy)
        case .bench:
            break
        case .sidewalk, .road:
            addBox(name: object.kind.rawValue, size: object.size, position: .zero, color: object.color, to: entity)
        }

        if object.assetID == nil {
            details(object.kind, object.size, in: entity, opacity: nil)
        }
        addSelectionIndicator(for: object, to: entity)

        root.addChild(entity)
        registry.register(entity, for: object.id)
        return entity
    }

    private func addPreviewObject(
        kind: UrbanObjectKind,
        size: SIMD3<Float>,
        color: UrbanColor,
        opacity: Float,
        to parent: Entity
    ) {
        switch kind {
        case .building:
            addPreviewBox(size: size, color: color, opacity: opacity, to: parent)
        case .warmMidRise:
            addPreviewWarmMidRise(to: parent, size: size, color: color, opacity: opacity)
        case .apartmentBlock:
            addPreviewApartmentBlock(to: parent, size: size, color: color, opacity: opacity)
        case .tree:
            let trunk = ModelEntity(
                mesh: .generateCylinder(height: size.y, radius: size.x * 0.18),
                materials: [previewMaterial(.trunk, opacity: opacity)]
            )
            trunk.position.y = size.y / 2
            parent.addChild(trunk)

            let canopy = ModelEntity(
                mesh: .generateSphere(radius: size.x),
                materials: [previewMaterial(.tree, opacity: opacity)]
            )
            canopy.position.y = size.y + size.x * 0.55
            parent.addChild(canopy)
        case .bench:
            break
        case .sidewalk, .road:
            addPreviewBox(size: size, color: color, opacity: opacity, to: parent)
        }
        details(kind, size, in: parent, opacity: opacity)
    }

    // The same local coordinates drive the placement ghost and the finished model.
    private func details(_ kind: UrbanObjectKind, _ size: SIMD3<Float>, in parent: Entity, opacity: Float?) {
        func part(_ name: String, _ dimensions: SIMD3<Float>, _ center: SIMD3<Float>, _ color: UrbanColor) {
            if let opacity {
                addPreviewBox(size: dimensions * size, position: center * size, color: color, opacity: opacity, to: parent)
            } else {
                addBox(name: name, size: dimensions * size, position: center * size, color: color, to: parent)
            }
        }
        switch kind {
        case .bench:
            for z: Float in [-0.32, 0, 0.32] {
                part("BenchSeat", [1,0.075,0.29], [0,0,z], .bench)
            }
            for y: Float in [0.23,0.41] {
                part("BenchBack", [1,0.15,0.1], [0,y,-0.4], .bench)
            }
            for x: Float in [-0.36,0.36] {
                part("BenchLeg", [0.055,0.47,0.7], [x,-0.265,0], .window)
                part("BenchPost", [0.04,0.53,0.07], [x,0.21,-0.46], .window)
            }
        case .building:
            part("Cornice", [1.02,0.045,1.02], [0,0.48,0], .trim)
            part("Shopfront", [0.88,0.32,0.015], [0,-0.34,0.501], .window)
            part("Awning", [0.94,0.035,0.11], [0,-0.16,0.55], .trim)
            for x: Float in [-0.3,0,0.3] {
                part("ShopPier", [0.024,0.32,0.02], [x,-0.34,0.505], .trim)
                part("UpperWindow", [0.19,0.29,0.015], [x,0.16,0.501], .window)
                part("Sill", [0.22,0.025,0.04], [x,0.01,0.51], .trim)
            }
        case .apartmentBlock:
            for side: Float in [-1,1] {
                for floor in 0..<5 {
                    let y = -0.412 + Float(floor) * 0.176
                    part("SideGlazing", [0.012,0.087,0.62], [side * 0.5,y,0], .window)
                    part("RearGlazing", [0.32,0.087,0.012], [side * 0.23,y,-0.5], .window)
                }
                part("SidePier", [0.024,0.88,0.08], [side * 0.5,-0.06,0], .trim)
            }
        case .tree:
            for side: Float in [-1,1] {
                let crown = ModelEntity(mesh: .generateSphere(radius: size.x * 0.61),
                    materials: [material(.tree)])
                if let opacity { crown.model?.materials = [previewMaterial(.tree, opacity: opacity)] }
                crown.position = [side * size.x * 0.48, size.y + size.x * (0.6 + side * 0.27), size.z * 0.32]
                parent.addChild(crown)
            }
        default: break
        }
    }

    private func addWarmMidRise(
        to parent: Entity,
        size: SIMD3<Float>,
        color: UrbanColor
    ) {
        let floorCount = max(3, min(8, Int(size.y / 2.4)))
        let mainHeight = size.y * 0.82
        let floorHeight = mainHeight / Float(floorCount)
        let topHeight = size.y - mainHeight

        addBox(
            name: "WarmMidRiseMass",
            size: [size.x, mainHeight, size.z],
            position: [0, -size.y / 2 + mainHeight / 2, 0],
            color: color,
            to: parent
        )

        let columnCount = max(2, min(5, Int(size.x / 1.7)))
        let windowWidth = min(size.x * 0.14, 0.95)
        let windowHeight = min(floorHeight * 0.46, 0.9)
        let columnSpacing = size.x / Float(columnCount + 1)
        let frontZ = size.z / 2 + 0.045

        for floor in 0..<floorCount {
            let y = -size.y / 2 + floorHeight * (Float(floor) + 0.5)

            for column in 0..<columnCount {
                let x = -size.x / 2 + columnSpacing * Float(column + 1)

                addBox(name: "WarmMidRiseWindowFront", size: [windowWidth, windowHeight, 0.08], position: [x, y, frontZ], color: .window, to: parent)
                addBox(name: "WarmMidRiseWindowBack", size: [windowWidth, windowHeight, 0.08], position: [x, y, -frontZ], color: .window, to: parent)
            }

            if floor > 0 {
                addBox(name: "WarmMidRiseFloorBand", size: [size.x * 1.02, 0.07, size.z * 1.02], position: [0, y - floorHeight / 2, 0], color: .trim, to: parent)
            }
        }

        addBox(name: "WarmMidRiseTopSetback", size: [size.x * 0.82, topHeight * 0.82, size.z * 0.82], position: [0, size.y / 2 - topHeight * 0.55, 0], color: color, to: parent)
        addBox(name: "WarmMidRiseRoofCap", size: [size.x * 0.9, 0.16, size.z * 0.9], position: [0, size.y / 2 - 0.08, 0], color: .trim, to: parent)

        let doorwayHeight = floorHeight * 0.72
        addBox(name: "WarmMidRiseEntry", size: [size.x * 0.18, doorwayHeight, 0.1], position: [0, -size.y / 2 + doorwayHeight / 2 + 0.04, frontZ + 0.04], color: .window, to: parent)
        addBox(name: "WarmMidRiseCanopy", size: [size.x * 0.34, 0.16, 0.75], position: [0, -size.y / 2 + floorHeight * 0.9, frontZ + 0.35], color: .tree, to: parent)
    }

    private func addPreviewWarmMidRise(
        to parent: Entity,
        size: SIMD3<Float>,
        color: UrbanColor,
        opacity: Float
    ) {
        let floorCount = max(3, min(8, Int(size.y / 2.4)))
        let mainHeight = size.y * 0.82
        let floorHeight = mainHeight / Float(floorCount)
        let topHeight = size.y - mainHeight

        addPreviewBox(size: [size.x, mainHeight, size.z], position: [0, -size.y / 2 + mainHeight / 2, 0], color: color, opacity: opacity, to: parent)

        let columnCount = max(2, min(5, Int(size.x / 1.7)))
        let windowWidth = min(size.x * 0.14, 0.95)
        let windowHeight = min(floorHeight * 0.46, 0.9)
        let columnSpacing = size.x / Float(columnCount + 1)
        let frontZ = size.z / 2 + 0.045

        for floor in 0..<floorCount {
            let y = -size.y / 2 + floorHeight * (Float(floor) + 0.5)

            for column in 0..<columnCount {
                let x = -size.x / 2 + columnSpacing * Float(column + 1)

                addPreviewBox(size: [windowWidth, windowHeight, 0.08], position: [x, y, frontZ], color: .window, opacity: opacity, to: parent)
                addPreviewBox(size: [windowWidth, windowHeight, 0.08], position: [x, y, -frontZ], color: .window, opacity: opacity, to: parent)
            }

            if floor > 0 {
                addPreviewBox(size: [size.x * 1.02, 0.07, size.z * 1.02], position: [0, y - floorHeight / 2, 0], color: .trim, opacity: opacity, to: parent)
            }
        }

        addPreviewBox(size: [size.x * 0.82, topHeight * 0.82, size.z * 0.82], position: [0, size.y / 2 - topHeight * 0.55, 0], color: color, opacity: opacity, to: parent)
        addPreviewBox(size: [size.x * 0.9, 0.16, size.z * 0.9], position: [0, size.y / 2 - 0.08, 0], color: .trim, opacity: opacity, to: parent)

        let doorwayHeight = floorHeight * 0.72
        addPreviewBox(size: [size.x * 0.18, doorwayHeight, 0.1], position: [0, -size.y / 2 + doorwayHeight / 2 + 0.04, frontZ + 0.04], color: .window, opacity: opacity, to: parent)
        addPreviewBox(size: [size.x * 0.34, 0.16, 0.75], position: [0, -size.y / 2 + floorHeight * 0.9, frontZ + 0.35], color: .tree, opacity: opacity, to: parent)
    }

    /// A richer apartment-block archetype inspired by modular five-story
    /// residential buildings: repeated bays, balconies, pilasters, a plinth,
    /// parapet, and a small rooftop volume.
    private func addApartmentBlock(
        to parent: Entity,
        size: SIMD3<Float>,
        color: UrbanColor
    ) {
        let floorCount = 5
        let bodyHeight = size.y * 0.88
        let floorHeight = bodyHeight / Float(floorCount)
        let frontZ = size.z / 2 + 0.05
        let columnCount = 6
        let columnSpacing = size.x / Float(columnCount + 1)
        let windowWidth = min(size.x * 0.105, 0.72)
        let windowHeight = min(floorHeight * 0.52, 1.15)

        addBox(name: "ApartmentBlockMass", size: [size.x, bodyHeight, size.z], position: [0, -size.y / 2 + bodyHeight / 2, 0], color: color, to: parent)
        addBox(name: "ApartmentBlockPlinth", size: [size.x * 1.04, 0.34, size.z * 1.04], position: [0, -size.y / 2 + 0.17, 0], color: .trim, to: parent)

        for floor in 0..<floorCount {
            let y = -size.y / 2 + floorHeight * (Float(floor) + 0.5)

            for column in 0..<columnCount {
                let x = -size.x / 2 + columnSpacing * Float(column + 1)
                addBox(name: "ApartmentWindowFront", size: [windowWidth, windowHeight, 0.08], position: [x, y, frontZ], color: .window, to: parent)
                addBox(name: "ApartmentWindowBack", size: [windowWidth, windowHeight, 0.08], position: [x, y, -frontZ], color: .window, to: parent)
            }

            if floor > 0 && floor < floorCount - 1 {
                for column in stride(from: 1, through: columnCount, by: 2) {
                    let x = -size.x / 2 + columnSpacing * Float(column)
                    addBalcony(to: parent, x: x, y: y, frontZ: frontZ)
                }
            }

            if floor > 0 {
                addBox(name: "ApartmentFloorBand", size: [size.x * 1.01, 0.06, size.z * 1.01], position: [0, y - floorHeight / 2, 0], color: .trim, to: parent)
            }
        }

        for column in 1...4 {
            let x = -size.x / 2 + size.x * Float(column) / 5
            addBox(name: "ApartmentPilaster", size: [0.12, bodyHeight, 0.14], position: [x, -size.y / 2 + bodyHeight / 2, frontZ + 0.02], color: .trim, to: parent)
        }

        addBox(name: "ApartmentRoofParapet", size: [size.x * 1.04, 0.3, size.z * 1.04], position: [0, bodyHeight - size.y / 2 + 0.15, 0], color: .trim, to: parent)
        addBox(name: "ApartmentRoofVolume", size: [size.x * 0.3, 0.7, size.z * 0.36], position: [0, bodyHeight - size.y / 2 + 0.65, 0], color: color, to: parent)

        let entryHeight = floorHeight * 0.72
        addBox(name: "ApartmentEntry", size: [size.x * 0.18, entryHeight, 0.1], position: [0, -size.y / 2 + entryHeight / 2 + 0.04, frontZ + 0.04], color: .window, to: parent)
        addBox(name: "ApartmentEntryCanopy", size: [size.x * 0.3, 0.16, 0.9], position: [0, -size.y / 2 + floorHeight * 0.9, frontZ + 0.42], color: .tree, to: parent)
    }

    private func addBalcony(
        to parent: Entity,
        x: Float,
        y: Float,
        frontZ: Float
    ) {
        addBox(name: "BalconySlab", size: [1.35, 0.12, 1.0], position: [x, y - 0.18, frontZ + 0.42], color: .trim, to: parent)
        addBox(name: "BalconyRailTop", size: [1.35, 0.08, 0.08], position: [x, y + 0.48, frontZ + 0.88], color: .trim, to: parent)
        addBox(name: "BalconyRailLeft", size: [0.08, 0.7, 0.08], position: [x - 0.64, y + 0.15, frontZ + 0.88], color: .trim, to: parent)
        addBox(name: "BalconyRailRight", size: [0.08, 0.7, 0.08], position: [x + 0.64, y + 0.15, frontZ + 0.88], color: .trim, to: parent)
    }

    private func addPreviewApartmentBlock(
        to parent: Entity,
        size: SIMD3<Float>,
        color: UrbanColor,
        opacity: Float
    ) {
        let floorCount = 5
        let bodyHeight = size.y * 0.88
        let floorHeight = bodyHeight / Float(floorCount)
        let frontZ = size.z / 2 + 0.05
        let columnCount = 6
        let columnSpacing = size.x / Float(columnCount + 1)
        let windowWidth = min(size.x * 0.105, 0.72)
        let windowHeight = min(floorHeight * 0.52, 1.15)

        addPreviewBox(size: [size.x, bodyHeight, size.z], position: [0, -size.y / 2 + bodyHeight / 2, 0], color: color, opacity: opacity, to: parent)
        addPreviewBox(size: [size.x * 1.04, 0.34, size.z * 1.04], position: [0, -size.y / 2 + 0.17, 0], color: .trim, opacity: opacity, to: parent)

        for floor in 0..<floorCount {
            let y = -size.y / 2 + floorHeight * (Float(floor) + 0.5)

            for column in 0..<columnCount {
                let x = -size.x / 2 + columnSpacing * Float(column + 1)
                addPreviewBox(size: [windowWidth, windowHeight, 0.08], position: [x, y, frontZ], color: .window, opacity: opacity, to: parent)
                addPreviewBox(size: [windowWidth, windowHeight, 0.08], position: [x, y, -frontZ], color: .window, opacity: opacity, to: parent)
            }

            if floor > 0 && floor < floorCount - 1 {
                for column in stride(from: 1, through: columnCount, by: 2) {
                    let x = -size.x / 2 + columnSpacing * Float(column)
                    addPreviewBalcony(to: parent, x: x, y: y, frontZ: frontZ, opacity: opacity)
                }
            }

            if floor > 0 {
                addPreviewBox(size: [size.x * 1.01, 0.06, size.z * 1.01], position: [0, y - floorHeight / 2, 0], color: .trim, opacity: opacity, to: parent)
            }
        }

        for column in 1...4 {
            let x = -size.x / 2 + size.x * Float(column) / 5
            addPreviewBox(size: [0.12, bodyHeight, 0.14], position: [x, -size.y / 2 + bodyHeight / 2, frontZ + 0.02], color: .trim, opacity: opacity, to: parent)
        }

        addPreviewBox(size: [size.x * 1.04, 0.3, size.z * 1.04], position: [0, bodyHeight - size.y / 2 + 0.15, 0], color: .trim, opacity: opacity, to: parent)
        addPreviewBox(size: [size.x * 0.3, 0.7, size.z * 0.36], position: [0, bodyHeight - size.y / 2 + 0.65, 0], color: color, opacity: opacity, to: parent)

        let entryHeight = floorHeight * 0.72
        addPreviewBox(size: [size.x * 0.18, entryHeight, 0.1], position: [0, -size.y / 2 + entryHeight / 2 + 0.04, frontZ + 0.04], color: .window, opacity: opacity, to: parent)
        addPreviewBox(size: [size.x * 0.3, 0.16, 0.9], position: [0, -size.y / 2 + floorHeight * 0.9, frontZ + 0.42], color: .tree, opacity: opacity, to: parent)
    }

    private func addPreviewBalcony(
        to parent: Entity,
        x: Float,
        y: Float,
        frontZ: Float,
        opacity: Float
    ) {
        addPreviewBox(size: [1.35, 0.12, 1.0], position: [x, y - 0.18, frontZ + 0.42], color: .trim, opacity: opacity, to: parent)
        addPreviewBox(size: [1.35, 0.08, 0.08], position: [x, y + 0.48, frontZ + 0.88], color: .trim, opacity: opacity, to: parent)
        addPreviewBox(size: [0.08, 0.7, 0.08], position: [x - 0.64, y + 0.15, frontZ + 0.88], color: .trim, opacity: opacity, to: parent)
        addPreviewBox(size: [0.08, 0.7, 0.08], position: [x + 0.64, y + 0.15, frontZ + 0.88], color: .trim, opacity: opacity, to: parent)
    }

    private func interactionShape(for object: UrbanObject) -> ShapeResource {
        switch object.kind {
        case .building:
            return .generateBox(size: object.size)
        case .warmMidRise:
            return .generateBox(size: object.size)
        case .apartmentBlock:
            return .generateBox(size: object.size)
        case .tree:
            return .generateBox(size: [object.size.x * 2.2, object.size.y * 3.0, object.size.z * 2.2])
        case .bench:
            return .generateBox(size: object.size)
        case .sidewalk, .road:
            return .generateBox(size: object.size)
        }
    }

    private func addSelectionIndicator(for object: UrbanObject, to parent: Entity) {
        let indicator = ModelEntity(
            mesh: .generateBox(size: [object.size.x * 1.12, 0.035, object.size.z * 1.12]),
            materials: [SimpleMaterial(color: .yellow, isMetallic: false)]
        )
        indicator.name = "SelectionIndicator"
        indicator.components.set(SelectionIndicatorComponent())
        indicator.position.y = -object.size.y / 2
        indicator.isEnabled = false
        parent.addChild(indicator)
    }

    @discardableResult
    private func addBox(name: String, size: SIMD3<Float>, position: SIMD3<Float>, color: UrbanColor, to parent: Entity) -> ModelEntity {
        let entity = ModelEntity(mesh: .generateBox(size: size), materials: [material(color)])
        entity.name = name
        entity.position = position
        parent.addChild(entity)
        return entity
    }

    private func addPreviewBox(
        size: SIMD3<Float>,
        color: UrbanColor,
        opacity: Float,
        to parent: Entity
    ) {
        addPreviewBox(
            size: size,
            position: .zero,
            color: color,
            opacity: opacity,
            to: parent
        )
    }

    private func addPreviewBox(
        size: SIMD3<Float>,
        position: SIMD3<Float>,
        color: UrbanColor,
        opacity: Float,
        to parent: Entity
    ) {
        let entity = ModelEntity(
            mesh: .generateBox(size: size),
            materials: [previewMaterial(color, opacity: opacity)]
        )
        entity.position = position
        parent.addChild(entity)
    }

    private func material(_ color: UrbanColor) -> SimpleMaterial {
        SimpleMaterial(color: color.value, isMetallic: false)
    }

    private func previewMaterial(_ color: UrbanColor, opacity: Float) -> UnlitMaterial {
        var material = UnlitMaterial(color: color.value)
        material.blending = .transparent(opacity: .init(floatLiteral: opacity))
        return material
    }
}

private extension UrbanColor {
    var value: SimpleMaterial.Color {
        switch self {
        case .warmBuilding: return .init(red: 0.72, green: 0.43, blue: 0.28, alpha: 1)
        case .coolBuilding: return .init(red: 0.28, green: 0.45, blue: 0.66, alpha: 1)
        case .tree: return .init(red: 0.18, green: 0.48, blue: 0.26, alpha: 1)
        case .bench: return .init(red: 0.50, green: 0.27, blue: 0.12, alpha: 1)
        case .sidewalk: return .init(red: 0.56, green: 0.58, blue: 0.60, alpha: 1)
        case .bikeLane: return .init(red: 0.18, green: 0.42, blue: 0.48, alpha: 1)
        case .parking: return .init(red: 0.28, green: 0.30, blue: 0.33, alpha: 1)
        case .road: return .init(red: 0.12, green: 0.13, blue: 0.15, alpha: 1)
        case .trunk: return .init(red: 0.30, green: 0.16, blue: 0.08, alpha: 1)
        case .window: return .init(red: 0.08, green: 0.14, blue: 0.18, alpha: 1)
        case .trim: return .init(red: 0.78, green: 0.68, blue: 0.50, alpha: 1)
        }
    }
}
