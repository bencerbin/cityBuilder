import Combine
import Foundation

@MainActor
final class AssetCatalogStore: ObservableObject {
    let definitions: [AssetDefinition]

    @Published var selectedCategory: AssetCategory = .buildings {
        didSet {
            selectedSubcategoryID = nil
        }
    }
    @Published var selectedSubcategoryID: String?

    init(definitions: [AssetDefinition] = AssetCatalog.all) {
        self.definitions = definitions
    }

    var filteredDefinitions: [AssetDefinition] {
        definitions.filter { definition in
            guard definition.category == selectedCategory else { return false }

            guard let selectedSubcategoryID else { return true }
            return definition.subcategoryID == selectedSubcategoryID
        }
    }

    var availableSubcategories: [AssetSubcategory] {
        AssetCatalog.subcategories(for: selectedCategory)
    }

}
