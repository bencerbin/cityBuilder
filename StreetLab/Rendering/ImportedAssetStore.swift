import RealityKit

/// Loads and caches imported RealityKit assets.
///
/// The cached entity is a template. Callers receive recursive clones so the
/// same USDZ can appear independently in a preview and in the saved scene.
@MainActor
final class ImportedAssetStore {
    typealias Loader = @MainActor (String) async throws -> Entity

    private let loader: Loader
    private var templates: [String: Entity] = [:]
    private var loadingTasks: [String: Task<Entity, Error>] = [:]

    init(loader: @escaping Loader = ImportedAssetStore.loadEntity) {
        self.loader = loader
    }

    func preload(resourceName: String) async throws {
        _ = try await template(named: resourceName)
    }

    func instance(named resourceName: String) async throws -> Entity {
        let template = try await template(named: resourceName)
        return template.clone(recursive: true)
    }

    private func template(named resourceName: String) async throws -> Entity {
        if let template = templates[resourceName] {
            return template
        }

        if let loadingTask = loadingTasks[resourceName] {
            return try await loadingTask.value
        }

        let loader = loader
        let loadingTask = Task { @MainActor in
            try await loader(resourceName)
        }
        loadingTasks[resourceName] = loadingTask

        do {
            let template = try await loadingTask.value
            templates[resourceName] = template
            loadingTasks[resourceName] = nil
            return template
        } catch {
            loadingTasks[resourceName] = nil
            throw error
        }
    }

    private static func loadEntity(named resourceName: String) async throws -> Entity {
        try await Entity(named: resourceName, in: .main)
    }
}
