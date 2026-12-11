import SwiftUI

struct ContentView: View {
    @Environment(\.openImmersiveSpace) private var openImmersiveSpace
    @Environment(\.openWindow) private var openWindow
    @State private var isOpening = false

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Label("StreetLab", systemImage: "building.2.crop.circle")
                .font(.largeTitle)

            Text("A spatial sketchbook for exploring how street proportions shape the pedestrian experience.")
                .foregroundStyle(.secondary)
                .frame(maxWidth: 420, alignment: .leading)

            Button {
                isOpening = true
                Task {
                    await openImmersiveSpace(id: "StreetLabSpace")
                    isOpening = false
                }
            } label: {
                Label(isOpening ? "Opening StreetLab…" : "Enter street", systemImage: "arrow.forward.circle.fill")
            }
            .buttonStyle(.borderedProminent)
            .disabled(isOpening)

            Button {
                openWindow(id: "AssetCatalog")
            } label: {
                Label("Open asset catalogue", systemImage: "square.grid.2x2")
            }
            .buttonStyle(.bordered)

            Button {
                openWindow(id: "StreetTools")
            } label: {
                Label("Open street tools", systemImage: "slider.horizontal.3")
            }
            .buttonStyle(.bordered)

            Button {
                openWindow(id: "SitePlan")
            } label: {
                Label("Open site plan", systemImage: "map")
            }
            .buttonStyle(.bordered)
        }
        .padding(32)
        .frame(width: 480)
    }
}
