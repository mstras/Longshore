import SwiftUI

@MainActor
@Observable
final class ImagesModel {
    var images: [DockerImage] = []
    var isLoading = false
    var errorMessage: String?
    var searchText = ""

    func load(_ client: APIClient) async {
        isLoading = true; errorMessage = nil
        do { images = try await client.images() }
        catch { errorMessage = error.localizedDescription }
        isLoading = false
    }

    var filtered: [DockerImage] {
        searchText.isEmpty ? images :
        images.filter { $0.displayTag.localizedCaseInsensitiveContains(searchText) }
    }

    var totalSize: Double { images.reduce(0) { $0 + $1.sizeBytes } }
}

struct ImagesView: View {
    @Environment(AppState.self) private var appState
    @State private var model = ImagesModel()

    var body: some View {
        NavigationStack {
            List {
                if !model.images.isEmpty {
                    Section {
                        InfoRow(label: "Total", value: "\(model.images.count) images")
                        InfoRow(label: "Disk", value: Format.bytes(model.totalSize))
                    }
                }
                Section {
                    ForEach(model.filtered) { image in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(image.displayTag)
                                .font(.body.weight(.medium))
                                .lineLimit(1)
                            HStack(spacing: Theme.Spacing.sm) {
                                Pill(text: Format.bytes(image.sizeBytes), tint: Theme.Color.stopped)
                                Text(String(image.id.replacingOccurrences(of: "sha256:", with: "").prefix(12)))
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.Color.background)
            .navigationTitle("Images")
            .searchable(text: $model.searchText, prompt: "Search images")
            .overlay {
                if model.images.isEmpty && !model.isLoading {
                    EmptyStateView(title: "No Images", message: "No images on this environment.",
                                   systemImage: "opticaldisc")
                }
            }
            .refreshable { await reload() }
            .task { await reload() }
        }
    }

    private func reload() async {
        guard let client = appState.client else { return }
        await model.load(client)
    }
}

#Preview {
    let state = AppState(); state.enterDemoMode()
    return ImagesView().environment(state)
}
