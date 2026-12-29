import SwiftUI

@MainActor
@Observable
final class ImagesModel {
    var images: [DockerImage] = []
    var inUseImageNames: Set<String> = []
    var isLoading = false
    var isWorking = false
    var errorMessage: String?
    var statusMessage: String?
    var searchText = ""
    var filter: Filter = .all

    enum Filter: String, CaseIterable, Identifiable {
        case all, inUse, unused
        var id: String { rawValue }
        var label: String {
            switch self {
            case .all:    return "All"
            case .inUse:  return "In Use"
            case .unused: return "Unused"
            }
        }
    }

    func load(_ client: any ContainerBackend) async {
        isLoading = true
        errorMessage = nil
        async let conts = client.containers()
        do {
            images = try await client.images()
            let containers = (try? await conts) ?? []
            inUseImageNames = Set(containers.map(\.image))
        } catch {
            errorMessage = error.localizedDescription
            _ = try? await conts
        }
        isLoading = false
    }

    func isUsed(_ image: DockerImage) -> Bool {
        if image.isDangling { return false }
        return inUseImageNames.contains(image.displayTag)
    }

    func pull(_ reference: String, client: any ContainerBackend) async -> Bool {
        isWorking = true
        errorMessage = nil
        defer { isWorking = false }
        do {
            try await client.pullImage(reference)
            Haptics.notify(.success)
            statusMessage = "Pulled \(reference)"
            await load(client)
            return true
        } catch {
            Haptics.notify(.error)
            errorMessage = error.localizedDescription
            return false
        }
    }

    func remove(_ image: DockerImage, client: any ContainerBackend) async {
        isWorking = true
        errorMessage = nil
        defer { isWorking = false }
        do {
            try await client.removeImage(id: image.id)
            Haptics.notify(.success)
            images.removeAll { $0.id == image.id }
            statusMessage = "Removed \(image.displayTag)"
        } catch {
            Haptics.notify(.error)
            errorMessage = error.localizedDescription
        }
    }

    func prune(_ client: any ContainerBackend, all: Bool) async {
        isWorking = true
        errorMessage = nil
        defer { isWorking = false }
        do {
            let summary = try await client.pruneImages(all: all)
            Haptics.notify(.success)
            if summary.reclaimedBytes > 0 {
                statusMessage = "Reclaimed \(Format.bytes(summary.reclaimedBytes))."
            } else {
                statusMessage = all ? "No unused images to prune." : "No dangling images to prune."
            }
            await load(client)
        } catch {
            Haptics.notify(.error)
            errorMessage = error.localizedDescription
        }
    }

    var totalSize: Double { images.reduce(0) { $0 + $1.sizeBytes } }
    var unusedImages: [DockerImage] { images.filter { !isUsed($0) } }
    var unusedSize: Double { unusedImages.reduce(0) { $0 + $1.sizeBytes } }

    func count(for f: Filter) -> Int {
        switch f {
        case .all:    return images.count
        case .inUse:  return images.filter { isUsed($0) }.count
        case .unused: return unusedImages.count
        }
    }

    var filtered: [DockerImage] {
        images.filter { img in
            let matchesFilter: Bool
            switch filter {
            case .all:    matchesFilter = true
            case .inUse:  matchesFilter = isUsed(img)
            case .unused: matchesFilter = !isUsed(img)
            }
            let matchesSearch = searchText.isEmpty ||
                img.displayTag.localizedCaseInsensitiveContains(searchText) ||
                img.shortID.localizedCaseInsensitiveContains(searchText)
            return matchesFilter && matchesSearch
        }
    }
}

struct ImagesView: View {
    @Environment(AppState.self) private var appState
    @State private var model = ImagesModel()
    @State private var showingPull = false
    @State private var pullReference = ""
    @State private var confirmPrune = false
    @State private var pendingPruneAll = false
    @State private var imageToDelete: DockerImage?

    var body: some View {
        NavigationStack {
            List {
                if let error = model.errorMessage {
                    ErrorBanner(message: error) { Task { await reload() } }
                        .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }

                if !model.images.isEmpty {
                    summaryCard
                        .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 8, trailing: 16))
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)

                    filterBar
                        .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 8, trailing: 0))
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }

                if model.filtered.isEmpty && !model.isLoading {
                    EmptyStateView(
                        title: model.images.isEmpty ? "No Images" : "No Matches",
                        message: model.images.isEmpty
                            ? "No Docker images on this environment."
                            : "Try another search or filter.",
                        systemImage: "opticaldisc"
                    )
                    .frame(minHeight: 260)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                } else {
                    ForEach(model.filtered) { image in
                        imageCard(image)
                            .listRowInsets(EdgeInsets(top: 5, leading: 16, bottom: 5, trailing: 16))
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                            .swipeActions(edge: .trailing) {
                                Button(role: .destructive) {
                                    imageToDelete = image
                                } label: { Label("Delete", systemImage: "trash") }
                            }
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(ScreenBackground())
            .navigationTitle("Images")
            .searchable(text: $model.searchText, prompt: "Search images or SHA")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    EnvironmentMenu()
                }
                ToolbarItem(placement: .topBarTrailing) {
                    HStack(spacing: Theme.Spacing.md) {
                        if !model.unusedImages.isEmpty {
                            Menu {
                                Button {
                                    pendingPruneAll = false
                                    confirmPrune = true
                                } label: {
                                    Label("Prune Dangling Images", systemImage: "trash.slash")
                                }
                                Button(role: .destructive) {
                                    pendingPruneAll = true
                                    confirmPrune = true
                                } label: {
                                    Label("Prune Unused Images", systemImage: "trash")
                                }
                            } label: {
                                Image(systemName: "trash.slash")
                            }
                            .accessibilityLabel("Prune images")
                        }
                        Button {
                            pullReference = ""
                            showingPull = true
                        } label: {
                            Image(systemName: "arrow.down.circle")
                        }
                        .accessibilityLabel("Pull image")
                    }
                }
            }
            .sheet(isPresented: $showingPull) { pullSheet }
            .confirmationDialog(
                pendingPruneAll ? "Prune all unused images?" : "Prune dangling images?",
                isPresented: $confirmPrune,
                titleVisibility: .visible
            ) {
                Button(pendingPruneAll ? "Prune Unused" : "Prune Dangling", role: .destructive) {
                    Task { await runPrune(all: pendingPruneAll) }
                }
            } message: {
                Text(pendingPruneAll
                    ? "Removes ALL images not used by any container, including tagged ones. (up to \(Format.bytes(model.unusedSize)))"
                    : "Removes only dangling (untagged) image layers.")
            }
            .confirmationDialog(
                "Delete \(imageToDelete?.displayTag ?? "image")?",
                isPresented: Binding(
                    get: { imageToDelete != nil },
                    set: { if !$0 { imageToDelete = nil } }
                ),
                titleVisibility: .visible
            ) {
                if let img = imageToDelete {
                    Button("Delete Image", role: .destructive) {
                        Task { await runDelete(img) }
                    }
                }
            }
            .toast($model.statusMessage)
            .refreshable { await reload() }
            .task { await reload() }
        }
    }

    private var summaryCard: some View {
        Card(padding: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(Format.bytes(model.totalSize))
                        .font(.system(.title3, design: .rounded).weight(.bold))
                        .monospacedDigit()
                    Text("\(model.images.count) total image\(model.images.count == 1 ? "" : "s")")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if model.unusedSize > 0 {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(Format.bytes(model.unusedSize))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.Color.paused)
                            .monospacedDigit()
                        Text("reclaimable")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(ImagesModel.Filter.allCases) { f in
                    FilterChip(
                        title: f.label,
                        count: model.count(for: f),
                        isSelected: model.filter == f
                    ) {
                        model.filter = f
                    }
                }
            }
            .padding(.horizontal, 16)
        }
    }

    private func imageCard(_ image: DockerImage) -> some View {
        let used = model.isUsed(image)
        return Card(padding: 14) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(image.repository)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    if let tag = image.tag {
                        Pill(text: tag, tint: Theme.Color.indigo)
                    } else {
                        Pill(text: "dangling", tint: Theme.Color.paused)
                    }
                    Spacer()
                    Text(Format.bytes(image.sizeBytes))
                        .font(.caption.monospaced().weight(.medium))
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: Theme.Spacing.sm) {
                    Text(image.shortID)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.tertiary)
                    if used {
                        Label("In use", systemImage: "checkmark.circle.fill")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(Theme.Color.running)
                    }
                }
            }
        }
        .opacity(image.isDangling ? 0.72 : 1)
    }

    private var pullSheet: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("e.g. nginx:latest or ghcr.io/org/app:v2", text: $pullReference)
                        .font(.subheadline.monospaced())
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text("Image Reference")
                } footer: {
                    Text("Pulls the image into \(appState.currentEnvironmentName) from the configured registry.")
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.Color.background)
            .navigationTitle("Pull Image")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { showingPull = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if model.isWorking {
                        ProgressView()
                    } else {
                        Button("Pull") {
                            Task {
                                guard let client = appState.client else { return }
                                if await model.pull(pullReference, client: client) {
                                    showingPull = false
                                }
                            }
                        }
                        .fontWeight(.semibold)
                        .disabled(pullReference.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
            }
        }
        .presentationDetents([.medium])
    }

    private func reload() async {
        guard let client = appState.client else { return }
        await model.load(client)
    }

    private func runPrune(all: Bool) async {
        guard let client = appState.client else { return }
        await model.prune(client, all: all)
    }

    private func runDelete(_ image: DockerImage) async {
        guard let client = appState.client else { return }
        await model.remove(image, client: client)
    }
}

#Preview {
    let state = AppState(); state.enterDemoMode()
    return ImagesView().environment(state)
}
