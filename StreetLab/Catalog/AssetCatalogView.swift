import SwiftUI

struct AssetCatalogView: View {
    @StateObject private var catalogStore = AssetCatalogStore()
    @EnvironmentObject private var placementStore: PlacementStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openWindow) private var openWindow

    private let columns = [
        GridItem(.flexible(), spacing: 16),
        GridItem(.flexible(), spacing: 16)
    ]

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                Picker("Category", selection: $catalogStore.selectedCategory) {
                    ForEach(AssetCategory.allCases, id: \.self) { category in
                        Text(category.displayName)
                            .tag(category)
                    }
                }
                .pickerStyle(.segmented)

                if !catalogStore.availableSubcategories.isEmpty {
                    Picker("Subcategory", selection: subcategorySelection) {
                        Text("All").tag("")

                        ForEach(catalogStore.availableSubcategories) { subcategory in
                            Text(subcategory.title)
                                .tag(subcategory.id)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                ScrollView {
                    LazyVGrid(columns: columns, spacing: 16) {
                        ForEach(catalogStore.filteredDefinitions) { definition in
                            AssetCard(
                                definition: definition,
                                isSelected: placementStore.activeDefinitionID == definition.id,
                                isLoading: placementStore.isLoading
                                    && placementStore.activeDefinitionID == definition.id
                            ) {
                                if case .proceduralStreet(.road) = definition.source {
                                    placementStore.cancelPlacement()
                                    openWindow(id: "SitePlan")
                                } else {
                                    placementStore.togglePlacement(for: definition.id)
                                }
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }

                if let selectedDefinition = placementStore.activeDefinition {
                    if placementStore.isLoading {
                        Label(
                            "Loading: \(selectedDefinition.title)…",
                            systemImage: "hourglass"
                        )
                        .foregroundStyle(.secondary)
                    } else if let loadError = placementStore.loadError {
                        Label(loadError, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.red)
                    } else {
                        Label(
                            placementStore.isPlacing
                                ? "Placing: \(selectedDefinition.title)"
                                : "Selected: \(selectedDefinition.title)",
                            systemImage: "checkmark.circle.fill"
                        )
                        .foregroundStyle(.secondary)
                    }
                } else {
                    Text("Choose an asset to prepare it for placement.")
                        .foregroundStyle(.secondary)
                }
            }
            .padding(24)
            .navigationTitle("Asset Catalogue")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        dismiss()
                    } label: {
                        Label("Back", systemImage: "chevron.left")
                    }
                }
            }
        }
        .frame(minWidth: 560, minHeight: 500)
    }

    private var subcategorySelection: Binding<String> {
        Binding(
            get: { catalogStore.selectedSubcategoryID ?? "" },
            set: { catalogStore.selectedSubcategoryID = $0.isEmpty ? nil : $0 }
        )
    }
}

private struct AssetCard: View {
    let definition: AssetDefinition
    let isSelected: Bool
    let isLoading: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 18)
                        .fill(.quaternary)

                    Image(systemName: definition.systemImageName)
                        .font(.system(size: 40, weight: .medium))
                        .foregroundStyle(.tint)

                    if isLoading {
                        RoundedRectangle(cornerRadius: 18)
                            .fill(.black.opacity(0.28))

                        ProgressView()
                            .controlSize(.large)
                            .tint(.white)
                            .accessibilityLabel("Loading \(definition.title)")
                    }
                }
                .frame(height: 140)

                Text(definition.title)
                    .font(.headline)
                    .foregroundStyle(.primary)

                Text(definition.id == "street.road.standard" ? "Open Site Plan to connect nodes" : definition.sourceDescription)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
            .overlay {
                RoundedRectangle(cornerRadius: 20)
                    .stroke(
                        isSelected ? Color.accentColor : .clear,
                        lineWidth: 3
                    )
            }
        }
        .buttonStyle(.plain)
    }
}

private extension AssetCategory {
    var displayName: String {
        switch self {
        case .buildings: return "Buildings"
        case .plants: return "Plants"
        case .streets: return "Streets"
        }
    }
}

private extension AssetDefinition {
    var systemImageName: String {
        switch source {
        case .procedural(.building): return "building.2"
        case .procedural(.warmMidRise): return "building.2.crop.circle"
        case .procedural(.apartmentBlock): return "building.2.crop.circle.fill"
        case .procedural(.tree): return "tree"
        case .procedural(.bench): return "chair.lounge"
        case .procedural(.sidewalk), .procedural(.road): return "square.grid.3x3"
        case .proceduralStreet(.sidewalk): return "square.grid.3x3"
        case .proceduralStreet(.road): return "road.lanes"
        case .usdZ: return "cube"
        }
    }

    var sourceDescription: String {
        switch source {
        case .procedural:
            return "Procedural asset"
        case .proceduralStreet:
            return "Procedural street element"
        case .usdZ:
            return "Imported USDZ asset"
        }
    }
}
