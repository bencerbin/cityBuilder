import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @Environment(\.openImmersiveSpace) private var openImmersiveSpace
    @Environment(\.openWindow) private var openWindow
    @ObservedObject var project: ProjectSession
    @State private var name = ""
    @State private var naming = false
    @State private var importing = false
    @State private var isOpening = false

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Label("StreetLab", systemImage: "building.2.crop.circle")
                .font(.largeTitle)

            HStack {
                VStack(alignment: .leading) {
                    Text(project.document.metadata.name).lineLimit(1)
                    Text(project.status)
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Save") { Task { await project.save() } }
                Menu("Projects") {
                    Button("New from sample") { name = ""; naming = true }
                    Button("Import JSON") { importing = true }
                    #if DEBUG
                    Button("New terrain demo") { Task { await project.createTerrainDemo() } }
                    #endif
                    ForEach(project.projects.keys.sorted { $0.uuidString < $1.uuidString }, id: \.self) { id in
                        Button(project.projects[id] ?? "") { Task { await project.open(id) } }
                    }
                }
            }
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
        .alert("New project", isPresented: $naming) {
            TextField("Project name", text: $name)
            Button("Cancel",role: .cancel) {}
            Button("Create") { Task { await project.create(name: name) } }
        }
        .alert("Project notice", isPresented: Binding(get: { project.message != nil },
            set: { if !$0 { project.message = nil } })) {
                Button("OK") { project.message = nil }
        } message: { Text(project.message ?? "") }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            do {
                let url = try result.get()
                Task { await project.create(name: url.deletingPathExtension().lastPathComponent, url: url) }
            } catch { project.message = error.localizedDescription }
        }
        .disabled(project.switching)
        .task { await project.start() }
        .padding(32)
        .frame(width: 480)
    }
}
