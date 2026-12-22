import SwiftUI

/// Compact editor for the selected RoadSegment.
///
/// The editor changes canonical SiteScene.roads through SceneStore. Selecting
/// a row highlights that cross-section strip in the plan; selecting it again
/// returns selection to the whole road.
struct RoadEditorView: View {
    @ObservedObject var sceneStore: SceneStore
    let roadID: UUID

    @State private var activeHistoryLabel: String?
    @State private var symmetryLocked = false

    private let orderedKinds: [StreetSectionKind] = [
        .vehicleLane,
        .bikeLane,
        .parking,
        .sidewalk
    ]

    var body: some View {
        Group {
            if let road = sceneStore.road(with: roadID) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Label("Road editor", systemImage: "road.lanes")
                            .font(.headline)
                        Spacer()
                        VStack(alignment: .trailing, spacing: 2) {
                            Text("\(road.centerline.length, specifier: "%.1f") m long")
                            Text("\(road.crossSection.totalWidth, specifier: "%.1f") m wide")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    HStack {
                        Image(systemName: "diamond.fill").foregroundStyle(.purple)
                        Text("Drag the diamond to bend")
                        Spacer()
                        Text("\(RoadCurveSolver.offset(road), specifier: "%.1f") m offset")
                            .monospacedDigit()
                    }.font(.caption)
                    HStack {
                        Button("Straighten") { sceneStore.setRoadAlignment(id: roadID, to: .straight) }
                            .disabled(road.alignment == .straight)
                        Spacer()
                        Button("Delete road", role: .destructive) { sceneStore.deleteRoad(roadID) }
                    }
                    if sceneStore.proposedScene.roadNetwork.connected(roadID) {
                        Text("Move endpoint nodes to reshape this road. Disconnect to edit freely.").font(.caption)
                    } else {
                    HStack(spacing: 16) {
                        Text(road.alignment == .straight ? "Length" : "Chord")
                            .frame(width: 54, alignment: .leading)
                        Slider(
                            value: lengthBinding,
                            in: 1...100,
                            onEditingChanged: {
                                handleEditingChange(
                                    $0,
                                    label: "Resize road"
                                )
                            }
                        )
                        Text("\(road.length, specifier: "%.1f") m")
                            .monospacedDigit()
                            .frame(width: 62, alignment: .trailing)
                    }

                    }
                    HStack {
                        Text("Cross-section")
                            .font(.subheadline)
                        Spacer()
                        Text("center → curb")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Button {
                        symmetryLocked.toggle()
                    } label: {
                        Label(
                            symmetryLocked ? "Symmetry locked" : "Symmetry unlocked",
                            systemImage: symmetryLocked ? "lock.fill" : "lock.open"
                        )
                    }
                    .buttonStyle(.bordered)
                    .tint(symmetryLocked ? .accentColor : .secondary)
                    .accessibilityHint("When locked, changing a cross-section width mirrors it to both sides of the road.")

                    ForEach(StreetSectionSide.allCases, id: \.self) { side in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(label(for: side))
                                .font(.caption)
                                .foregroundStyle(.secondary)

                            ForEach(orderedKinds, id: \.self) { kind in
                                widthRow(for: kind, side: side)
                            }
                        }
                    }
                }
                .padding(14)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                .onDisappear {
                    finishEditing()
                }
            }
        }
    }

    private var lengthBinding: Binding<Float> {
        Binding(
            get: { sceneStore.road(with: roadID)?.length ?? 1 },
            set: { sceneStore.resizeRoad(id: roadID, to: $0) }
        )
    }

    private func widthRow(
        for kind: StreetSectionKind,
        side: StreetSectionSide
    ) -> some View {
        let selected = isSelected(kind: kind, side: side)

        return HStack(spacing: 8) {
            Button {
                toggleSelection(kind: kind, side: side)
            } label: {
                Text(title(for: kind))
                    .frame(width: 88, alignment: .leading)
            }
            .buttonStyle(.plain)
            .foregroundStyle(selected ? Color.accentColor : Color.primary)

            Slider(
                value: widthBinding(for: kind, side: side),
                in: 0...20,
                onEditingChanged: {
                    handleEditingChange(
                        $0,
                        label: "Edit road cross-section"
                    )
                }
            )

            Text("\(width(for: kind, side: side), specifier: "%.1f") m")
                .monospacedDigit()
                .frame(width: 62, alignment: .trailing)
                .foregroundStyle(selected ? Color.accentColor : Color.secondary)
        }
        .padding(.vertical, 2)
    }

    private func widthBinding(
        for kind: StreetSectionKind,
        side: StreetSectionSide
    ) -> Binding<Float> {
        Binding(
            get: { width(for: kind, side: side) },
            set: {
                sceneStore.updateRoadWidth(
                    id: roadID,
                    side: side,
                    kind: kind,
                    width: $0,
                    symmetryLocked: symmetryLocked
                )
            }
        )
    }

    private func width(
        for kind: StreetSectionKind,
        side: StreetSectionSide
    ) -> Float {
        guard let road = sceneStore.road(with: roadID) else { return 0 }

        switch side {
        case .negativeX:
            return road.crossSection.negativeX.width(for: kind)
        case .positiveX:
            return road.crossSection.positiveX.width(for: kind)
        }
    }

    private func toggleSelection(
        kind: StreetSectionKind,
        side: StreetSectionSide
    ) {
        if isSelected(kind: kind, side: side) {
            sceneStore.selection = .road(roadID)
        } else {
            sceneStore.selection = .roadStrip(roadID, side, kind)
        }
    }

    private func isSelected(
        kind: StreetSectionKind,
        side: StreetSectionSide
    ) -> Bool {
        guard case .roadStrip(let selectedRoadID, let selectedSide, let selectedKind) = sceneStore.selection else {
            return false
        }
        return selectedRoadID == roadID
            && selectedSide == side
            && selectedKind == kind
    }

    private func handleEditingChange(_ isEditing: Bool, label: String) {
        if isEditing {
            if activeHistoryLabel == nil {
                activeHistoryLabel = label
                sceneStore.beginHistoryTransaction(label)
            }
        } else {
            finishEditing()
        }
    }

    private func finishEditing() {
        guard activeHistoryLabel != nil else { return }
        activeHistoryLabel = nil
        sceneStore.endHistoryTransaction()
    }

    private func label(for side: StreetSectionSide) -> String {
        switch side {
        case .negativeX: return "Negative X side"
        case .positiveX: return "Positive X side"
        }
    }

    private func title(for kind: StreetSectionKind) -> String {
        switch kind {
        case .vehicleLane: return "Vehicle lane"
        case .bikeLane: return "Bike lane"
        case .parking: return "Parking"
        case .sidewalk: return "Sidewalk"
        }
    }
}
