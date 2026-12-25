import Foundation
import Combine

struct ProjectMetadata: Codable, Equatable, Identifiable {
    let id: UUID
    var name: String
    let createdAt: Date
    var modifiedAt: Date
}

struct ProjectResource: Codable, Equatable, Identifiable {
    enum Kind: String, Codable { case model, map, terrain }
    let id: UUID
    let kind: Kind
    let relativePath: String

    func resolve(in folder: URL) throws -> URL {
        try validatePath()
        let base = folder.standardizedFileURL.resolvingSymlinksInPath()
        let file = base.appendingPathComponent(relativePath).resolvingSymlinksInPath()
        guard file.path.hasPrefix(base.path + "/Resources/") else { throw ProjectError.invalid }
        return file
    }

    func validatePath() throws {
        let parts = relativePath.components(separatedBy: "/")
        guard parts.count > 1, parts.first == "Resources",
              !relativePath.contains("\\"), !relativePath.contains(":"),
              !relativePath.contains("\0"),
              parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else {
            throw ProjectError.invalid
        }
    }
}

enum ProjectError: LocalizedError, Equatable {
    case invalid, unsupported(Int), missingResource, wrongProject
    var errorDescription: String? {
        switch self {
        case .invalid: return "The project contains invalid or incomplete data."
        case .unsupported(let version): return "Unsupported project version \(version). The file was left untouched."
        case .missingResource: return "A referenced project resource is missing."
        case .wrongProject: return "The project identity does not match its folder."
        }
    }
}

struct StreetLabDocument: Codable, Equatable {
    static let currentSchemaVersion = 3
    var schemaVersion = currentSchemaVersion
    var units = SiteCoordinates.units
    var coordinateSystem = SceneCoordinateSystem.xAcrossYUpZAlong
    var metadata: ProjectMetadata
    var originalScene: SiteScene
    var proposedScene: SiteScene
    var resources: [ProjectResource] = []

    init(site: SiteScene, name: String, now: Date = Date()) {
        metadata = ProjectMetadata(id: UUID(), name: name, createdAt: now, modifiedAt: now)
        originalScene = site
        proposedScene = site
    }

    func validate() throws {
        guard schemaVersion == Self.currentSchemaVersion else { throw ProjectError.unsupported(schemaVersion) }
        guard units == SiteCoordinates.units, !metadata.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              metadata.modifiedAt >= metadata.createdAt, originalScene.id == proposedScene.id,
              Set(resources.map(\.id)).count == resources.count,
              Set(resources.map { $0.relativePath.lowercased() }).count == resources.count else { throw ProjectError.invalid }
        for resource in resources { try resource.validatePath() }
        for site in [originalScene,proposedScene] {
            let bounds = site.boundary.contentBounds
            guard site.boundary.margin >= 0, bounds.width >= 0, bounds.depth >= 0,
                  site.boundary.bounds.width.isFinite, site.boundary.bounds.depth.isFinite,
                  Set(site.objects.map(\.id)).count == site.objects.count,
                  RoadNetworkValidator.validate(site).isEmpty else { throw ProjectError.invalid }
            for object in site.objects {
                guard object.rotation.isFinite, object.size.min() > 0,
                      (0..<3).allSatisfy({ object.size[$0].isFinite && object.position[$0].isFinite })
                else { throw ProjectError.invalid }
            }
        }
    }

    func serialized() throws -> Data {
        try validate()
        return try JSONEncoder().encode(self)
    }

    static func load(_ data: Data) throws -> Self {
        struct Header: Decodable { let schemaVersion: Int }
        let decoder = JSONDecoder()
        let version = try decoder.decode(Header.self, from: data).schemaVersion
        var doc: Self
        switch version {
        case 1:
            let old = try decoder.decode(SceneDocument.self, from: data)
            guard old.units == SiteCoordinates.units else { throw ProjectError.invalid }
            doc = Self(site: old.scene.embeddedAsSiteScene(),name: "Imported street")
        case 2, currentSchemaVersion:
            doc = try decoder.decode(Self.self, from: data)
            doc.schemaVersion = currentSchemaVersion
        default: throw ProjectError.unsupported(version)
        }
        // Preserve the footprint and identity of the retired sample asset.
        for key in [\Self.originalScene,\Self.proposedScene] {
            for i in doc[keyPath: key].urbanScene.objects.indices {
                if doc[keyPath: key].urbanScene.objects[i].assetID == "building.apartment.block" {
                    doc[keyPath: key].urbanScene.objects[i].assetID = nil
                }
            }
        }
        try doc.validate()
        return doc
    }
}

/// One directory per project. A single writer rotates only verified snapshots.
struct ProjectLibrary {
    let root: URL
    var pointer: URL { root.appendingPathComponent("active") }
    func folder(_ id: UUID) -> URL { root.appendingPathComponent(id.uuidString + ".streetlab") }
    func file(_ id: UUID, backup: Bool = false) -> URL {
        folder(id).appendingPathComponent(backup ? "previous.json" : "project.json")
    }
    func ids() throws -> [UUID] {
        guard FileManager.default.fileExists(atPath: root.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(at: root,includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "streetlab" }
            .compactMap { UUID(uuidString: $0.deletingPathExtension().lastPathComponent) }
    }
    func activate(_ id: UUID) throws {
        try Data(id.uuidString.utf8).write(to: pointer,options: .atomic)
    }
    func activeID() throws -> UUID? {
        guard FileManager.default.fileExists(atPath: pointer.path) else { return nil }
        guard let id = UUID(uuidString: try String(contentsOf: pointer,encoding: .utf8)) else { throw ProjectError.invalid }
        return id
    }
    private func check(_ doc: StreetLabDocument, _ id: UUID) throws {
        guard doc.metadata.id == id else { throw ProjectError.wrongProject }
        for resource in doc.resources {
            let file = try resource.resolve(in: folder(id))
            guard try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
                throw ProjectError.missingResource
            }
        }
    }
    func read(_ id: UUID, backup: Bool = false) throws -> StreetLabDocument {
        let doc = try StreetLabDocument.load(Data(contentsOf: file(id,backup: backup)))
        try check(doc,id)
        return doc
    }
    func open(_ id: UUID) throws -> (document: StreetLabDocument, recovered: Bool) {
        do { return (try read(id),false) }
        catch ProjectError.unsupported(let version) { throw ProjectError.unsupported(version) }
        catch {
            guard let previous = try? read(id,backup: true) else { throw error }
            return (previous,true)
        }
    }
    func save(_ doc: StreetLabDocument) throws {
        let id = doc.metadata.id
        let data = try doc.serialized()
        try check(doc,id)
        try FileManager.default.createDirectory(at: folder(id),withIntermediateDirectories: true)
        if FileManager.default.fileExists(atPath: file(id).path) {
            let old = try Data(contentsOf: file(id))
            let rotate: Bool
            do {
                let previous = try StreetLabDocument.load(old)
                try check(previous,id)
                rotate = true
            } catch ProjectError.unsupported(let version) { throw ProjectError.unsupported(version) }
            catch {
                _ = try read(id,backup: true)
                rotate = false
            }
            if rotate { try old.write(to: file(id,backup: true),options: .atomic) }
        }
        try data.write(to: file(id),options: .atomic)
        if !FileManager.default.fileExists(atPath: file(id,backup: true).path) {
            try data.write(to: file(id,backup: true),options: .atomic)
        }
    }
}

/// All file operations, including validation and JSON coding, run on this
/// actor. Each commit has no suspension point between backup and activation.
actor ProjectPersistence {
    private let library: ProjectLibrary
    init(_ library: ProjectLibrary) { self.library = library }

    func index() throws -> [UUID:String] {
        var names = [UUID:String]()
        for id in try library.ids() {
            names[id] = (try? library.open(id).document.metadata.name) ?? "Unreadable \(id.uuidString.prefix(6))"
        }
        return names
    }

    func activeID() throws -> UUID? { try library.activeID() }
    func open(_ id: UUID) throws -> (document: StreetLabDocument, recovered: Bool) {
        try library.open(id)
    }
    func activate(_ id: UUID) throws { try library.activate(id) }

    func commit(_ snapshot: StreetLabDocument) throws {
        try library.save(snapshot)
        try library.activate(snapshot.metadata.id)
    }

    func create(name: String, imported: Data?, url: URL?) throws -> StreetLabDocument {
        var next: StreetLabDocument
        if let url {
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            next = try StreetLabDocument.load(Data(contentsOf: url))
        } else if let imported {
            next = try StreetLabDocument.load(imported)
        } else {
            next = StreetLabDocument(site: UrbanScene.demo.embeddedAsSiteScene(),name: name)
        }
        let now = Date()
        next.metadata = ProjectMetadata(id: UUID(),name: name,createdAt: now,modifiedAt: now)
        try library.save(next)
        return next
    }
}

enum ProjectSaveState: Equatable {
    case saved, modified, saving, failed(String)
}

@MainActor
final class ProjectSession: ObservableObject {
    let scene: SceneStore
    let placement: PlacementStore
    let presentation: SitePresentationStore
    private let persistence: ProjectPersistence
    @Published private(set) var document: StreetLabDocument
    @Published private(set) var projects: [UUID:String] = [:]
    @Published private(set) var saveState: ProjectSaveState = .saved
    @Published private(set) var switching = false
    @Published private(set) var generation = UUID()
    @Published var message: String?
    private(set) var currentRevision: UInt64 = 0
    private(set) var savedRevision: UInt64 = 0
    var dirty: Bool { currentRevision != savedRevision || failed }
    private var failed: Bool {
        if case .failed = saveState { return true }
        return false
    }
    var status: String {
        if switching { return "Opening project…" }
        switch saveState {
        case .saving: return "Saving…"
        case .modified: return "Unsaved changes"
        case .failed: return "Save failed · Retry"
        case .saved: return projects[document.metadata.id] == nil ? "Sample project" : "Saved locally"
        }
    }

    private var subscription: AnyCancellable?
    private var pending: Task<Void,Never>?
    private var writer: Task<Bool,Never>?
    private var restoring = false
    private var started = false
    private let delay: Duration
    private let beforeCommit: @Sendable () async throws -> Void

    init(scene: SceneStore, placement: PlacementStore, presentation: SitePresentationStore,
         library: ProjectLibrary = ProjectLibrary(root: URL.applicationSupportDirectory.appendingPathComponent("StreetLab")),
         delay: Duration = .milliseconds(800),
         beforeCommit: @escaping @Sendable () async throws -> Void = {}) {
        self.scene = scene
        self.placement = placement
        self.presentation = presentation
        self.persistence = ProjectPersistence(library)
        self.delay = delay
        self.beforeCommit = beforeCommit
        document = StreetLabDocument(site: scene.originalScene,name: "First street")
        document.proposedScene = scene.proposedScene
        subscription = scene.$proposedScene.dropFirst().sink { [weak self] _ in
            guard let self, !self.restoring else { return }
            self.currentRevision += 1
            if self.writer == nil { self.saveState = .modified }
            self.schedule()
        }
    }

    func start() async {
        guard !started else { return }
        started = true
        switching = true
        defer { switching = false }
        do {
            projects = try await persistence.index()
            guard let id = try await persistence.activeID(), !dirty else { return }
            let loaded = try await persistence.open(id)
            guard !dirty else { return }
            install(loaded.document,recovered: loaded.recovered)
        } catch { message = error.localizedDescription }
    }

    private func schedule() {
        pending?.cancel()
        pending = Task { [weak self,delay,generation] in
            do { try await Task.sleep(for: delay) } catch { return }
            guard let self, !Task.isCancelled, self.generation == generation else { return }
            self.pending = nil
            if self.scene.isEditing { self.schedule() }
            else if self.dirty { await self.save() }
        }
    }

    /// A caller waits for at least its own revision. Other callers join the
    /// running write and only the latest waiting snapshot needs another write.
    @discardableResult
    func save() async -> Bool {
        pending?.cancel()
        pending = nil
        let requested = currentRevision
        let token = generation
        while let active = writer {
            guard await active.value, generation == token else { return false }
            if savedRevision >= requested { return true }
        }
        let revision = currentRevision
        var snapshot = document
        snapshot.proposedScene = scene.proposedScene
        snapshot.metadata.modifiedAt = max(Date(),snapshot.metadata.modifiedAt)
        let task = Task { @MainActor in
            defer { writer = nil }
            do {
                try await beforeCommit()
                guard generation == token else { return false }
                try await persistence.commit(snapshot)
                guard generation == token else { return false }
                document = snapshot
                projects[snapshot.metadata.id] = snapshot.metadata.name
                savedRevision = revision
                saveState = currentRevision == revision ? .saved : .modified
                return true
            } catch {
                saveState = .failed(error.localizedDescription)
                message = error.localizedDescription
                return false
            }
        }
        writer = task
        saveState = .saving
        return await task.value
    }

    func flush() async {
        if dirty || writer != nil { await save() }
    }

    private func install(_ next: StreetLabDocument, recovered: Bool) {
        pending?.cancel()
        pending = nil
        restoring = true
        placement.cancelPlacement()
        presentation.setViewingScale(.standard)
        scene.restore(next)
        document = next
        generation = UUID()
        currentRevision = 0
        savedRevision = 0
        saveState = .saved
        restoring = false
        projects[next.metadata.id] = next.metadata.name
        if recovered { message = "Recovered the previous save. Recent edits may be missing." }
    }

    func open(_ id: UUID) async {
        await transition { try await self.persistence.open(id) }
    }

    #if DEBUG
    func createTerrainDemo() async {
        do {
            let demo = StreetLabDocument(site: try SiteScene.terrainDemo(),name: "Terrain demo")
            await create(name: demo.metadata.name,imported: try demo.serialized())
        } catch { message = error.localizedDescription }
    }
    #endif

    func create(name: String, imported: Data? = nil, url: URL? = nil) async {
        await transition {
            (try await self.persistence.create(name: name,imported: imported,url: url),false)
        }
    }

    private func transition(_ load: () async throws -> (StreetLabDocument,Bool)) async {
        guard !switching else { return }
        switching = true
        defer { switching = false }
        do {
            while dirty || writer != nil {
                guard await save() else { return }
            }
            let (next,recovered) = try await load()
            guard !dirty, writer == nil else { message = "Project changed. Please open again."; return }
            try await persistence.activate(next.metadata.id)
            guard !dirty, writer == nil else {
                await save()
                message = "Project changed. Please open again."
                return
            }
            install(next,recovered: recovered)
        } catch { message = error.localizedDescription }
    }
}
