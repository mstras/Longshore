import SwiftUI
import UIKit

@MainActor
@Observable
final class ImagesModel {
    var images: [DockerImage] = []
    var inUseImageNames: Set<String> = []
    var inUseImageIDs: Set<String> = []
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

    static func normalizedReference(_ raw: String) -> String {
        var ref = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let at = ref.firstIndex(of: "@") {
            ref = String(ref[..<at])
        }
        ref = ref.lowercased()
        for prefix in ["registry-1.docker.io/library/", "docker.io/library/", "docker.io/", "library/"] {
            if ref.hasPrefix(prefix) {
                ref = String(ref.dropFirst(prefix.count))
                break
            }
        }
        let lastSlash = ref.lastIndex(of: "/")
        let lastColon = ref.lastIndex(of: ":")
        let hasTag = lastColon.map { colon in lastSlash == nil || colon > lastSlash! } ?? false
        if !hasTag && !ref.isEmpty {
            ref += ":latest"
        }
        return ref
    }

    static func normalizedImageID(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "sha256:", with: "")
    }

    func load(_ client: any ContainerBackend) async {
        isLoading = true
        errorMessage = nil
        async let conts = client.containers()
        do {
            let freshImages = try await client.images()
            let containers = (try? await conts) ?? []
            var names: Set<String> = []
            var ids: Set<String> = []
            for container in containers {
                names.insert(container.image)
                names.insert(Self.normalizedReference(container.image))
                if let imgID = container.imageID, !imgID.isEmpty {
                    ids.insert(Self.normalizedImageID(imgID))
                }
                if container.image.lowercased().hasPrefix("sha256:") {
                    ids.insert(Self.normalizedImageID(container.image))
                }
            }
            images = freshImages
            inUseImageNames = names
            inUseImageIDs = ids
        } catch {
            errorMessage = error.localizedDescription
            _ = try? await conts
        }
        isLoading = false
    }

    func isUsed(_ image: DockerImage) -> Bool {
        if image.inUse == true || (image.containerCount ?? 0) > 0 {
            return true
        }
        let cleanID = Self.normalizedImageID(image.id)
        if !cleanID.isEmpty {
            let short = String(cleanID.prefix(12))
            if inUseImageIDs.contains(where: { $0 == cleanID || $0.hasPrefix(short) || cleanID.hasPrefix($0) }) {
                return true
            }
        }
        if image.isDangling { return false }
        let tags = (image.repoTags ?? []).filter { $0 != "<none>:<none>" }
        if !tags.isEmpty {
            return tags.contains { tag in
                inUseImageNames.contains(tag) || inUseImageNames.contains(Self.normalizedReference(tag))
            }
        }
        return inUseImageNames.contains(image.displayTag)
            || inUseImageNames.contains(Self.normalizedReference(image.displayTag))
    }

    func pull(
        _ reference: String,
        client: any ContainerBackend,
        serverName: String = "Longshore",
        environmentName: String = "Default"
    ) async -> Bool {
        let cleanRef = reference.trimmingCharacters(in: .whitespacesAndNewlines)
        isWorking = true
        errorMessage = nil
        let handle = OperationActivityManager.shared.start(
            kind: .pullImage,
            title: "Pulling \(cleanRef)",
            detail: "Downloading layers…",
            serverName: serverName,
            environmentName: environmentName
        )
        defer {
            handle.cancelIfUnfinished()
            isWorking = false
        }
        do {
            try await client.pullImage(reference)
            Haptics.notify(.success)
            statusMessage = "Pulled \(cleanRef)"
            await load(client)
            await handle.succeed(detail: "Pulled \(cleanRef)")
            return true
        } catch {
            Haptics.notify(.error)
            errorMessage = error.localizedDescription
            await handle.fail(detail: error.localizedDescription)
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

    func prune(
        _ client: any ContainerBackend,
        all: Bool,
        serverName: String = "Longshore",
        environmentName: String = "Default"
    ) async {
        isWorking = true
        errorMessage = nil
        let handle = OperationActivityManager.shared.start(
            kind: .pruneImages,
            title: all ? "Pruning unused images" : "Pruning dangling images",
            detail: "Reclaiming disk space…",
            serverName: serverName,
            environmentName: environmentName
        )
        defer {
            handle.cancelIfUnfinished()
            isWorking = false
        }
        do {
            let summary = try await client.pruneImages(all: all)
            // Always re-fetch fresh images + containers so reclaimable space
            // is recomputed from post-prune server state (e.g. drops to 0 B).
            await load(client)
            Haptics.notify(.success)
            let detail: String
            if summary.reclaimedBytes > 0 {
                detail = "Reclaimed \(Format.bytes(summary.reclaimedBytes))"
                statusMessage = "\(detail)."
            } else {
                detail = all ? "No unused images to prune" : "No dangling images to prune"
                statusMessage = "\(detail)."
            }
            await handle.succeed(detail: detail)
        } catch {
            Haptics.notify(.error)
            errorMessage = error.localizedDescription
            await handle.fail(detail: error.localizedDescription)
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
    var isEmbeddedInSplit = false

    @State private var model = ImagesModel()
    @State private var isSearchPresented = false
    @State private var showingPull = false
    @State private var pullReference = ""
    @State private var confirmPrune = false
    @State private var pendingPruneAll = false
    @State private var imageToDelete: DockerImage?

    var body: some View {
        @Bindable var state = appState
        if isEmbeddedInSplit {
            imagesList
        } else {
            NavigationStack {
                imagesList
                    .navigationDestination(item: $state.selectedImage) { image in
                        ImageDetailView(image: image)
                    }
            }
        }
    }

    private var imagesList: some View {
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
                    Button {
                        if isEmbeddedInSplit { Haptics.selection() }
                        appState.selectedImage = image
                    } label: {
                        imageCard(image)
                    }
                    .buttonStyle(.plain)
                    .pointerHover()
                    .listRowInsets(EdgeInsets(top: 5, leading: 16, bottom: 5, trailing: 16))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .swipeActions(edge: .trailing) {
                        if !appState.isReadOnly {
                            Button(role: .destructive) {
                                imageToDelete = image
                            } label: { Label("Delete", systemImage: "trash") }
                        }
                    }
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(ScreenBackground())
        .navigationTitle("Images")
        .searchable(
            text: $model.searchText,
            isPresented: $isSearchPresented,
            prompt: "Search images or SHA"
        )
        .toolbar {
            if !isEmbeddedInSplit {
                ToolbarItem(placement: .topBarLeading) {
                    EnvironmentMenu()
                }
                .plainToolbarChrome()
            }
            ToolbarItem(placement: .topBarTrailing) {
                if !appState.isReadOnly {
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
                            .hoverEffect(.highlight)
                            .accessibilityLabel("Prune images")
                        }
                        Button {
                            pullReference = ""
                            showingPull = true
                        } label: {
                            Image(systemName: "arrow.down.circle")
                        }
                        .hoverEffect(.highlight)
                        .accessibilityLabel("Pull image")
                    }
                }
            }
            .plainToolbarChrome()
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
        .onChange(of: appState.refreshTrigger) { _, _ in
            guard appState.selectedTab == .images else { return }
            Task { await reload() }
        }
        .onChange(of: appState.searchFocusTrigger) { _, _ in
            guard appState.selectedTab == .images else { return }
            isSearchPresented = true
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
                VStack(alignment: .trailing, spacing: 2) {
                    Text(Format.bytes(model.unusedSize))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(model.unusedSize > 0 ? Theme.Color.paused : .secondary)
                        .monospacedDigit()
                    Text("reclaimable")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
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
        let isSelected = isEmbeddedInSplit && appState.selectedImage?.id == image.id
        return Card(
            padding: 14,
            background: isSelected ? Theme.Color.accentSoft : Theme.Color.surface,
            border: isSelected ? Theme.Color.accentBorder : Theme.Color.border
        ) {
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
                            guard !appState.isReadOnly else {
                                model.statusMessage = AppState.readOnlyMessage
                                showingPull = false
                                return
                            }
                            Task {
                                guard let client = appState.client else { return }
                                if await model.pull(
                                    pullReference,
                                    client: client,
                                    serverName: appState.activeServerTitle,
                                    environmentName: appState.currentEnvironmentName
                                ) {
                                    showingPull = false
                                }
                            }
                        }
                        .fontWeight(.semibold)
                        .disabled(pullReference.trimmingCharacters(in: .whitespaces).isEmpty || appState.isReadOnly)
                    }
                }
            }
        }
        .presentationDetents([.medium])
    }

    private func reload() async {
        guard let client = appState.client else { return }
        await model.load(client)
        if let selected = appState.selectedImage,
           let refreshed = model.images.first(where: { $0.id == selected.id }) {
            appState.selectedImage = refreshed
        }
    }

    private func runPrune(all: Bool) async {
        guard !appState.isReadOnly else {
            model.statusMessage = AppState.readOnlyMessage
            return
        }
        guard let client = appState.client else { return }
        await model.prune(
            client,
            all: all,
            serverName: appState.activeServerTitle,
            environmentName: appState.currentEnvironmentName
        )
    }

    private func runDelete(_ image: DockerImage) async {
        guard !appState.isReadOnly else {
            model.statusMessage = AppState.readOnlyMessage
            return
        }
        guard let client = appState.client else { return }
        await model.remove(image, client: client)
        if appState.selectedImage?.id == image.id {
            appState.selectedImage = nil
        }
    }
}

// MARK: - Image Detail (3-column iPad detail & compact push destination)

struct ImageDetailView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    let image: DockerImage

    @State private var matchingContainers: [DockerContainer] = []
    @State private var isLoading = false
    @State private var confirmDelete = false
    @State private var errorMessage: String?
    @State private var toastMessage: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.lg) {
                headerSection

                if let errorMessage {
                    ErrorBanner(message: errorMessage)
                }

                metadataCard
                usageSection

                if !appState.isReadOnly {
                    Button(role: .destructive) {
                        confirmDelete = true
                    } label: {
                        Label("Delete Image", systemImage: "trash.fill")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                    }
                    .buttonStyle(.bordered)
                    .tint(Theme.Color.error)
                    .pointerHover(cornerRadius: Theme.Radius.md)
                }
            }
            .padding(.horizontal, Theme.Layout.horizontalPadding(for: horizontalSizeClass))
            .padding(.top, Theme.Spacing.xs)
            .padding(.bottom, Theme.Spacing.xl)
            .readableWidth(Theme.Layout.readableMaxWidth)
        }
        .background(ScreenBackground())
        .navigationTitle(image.repository)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if let tag = image.tag {
                    Pill(text: tag, tint: Theme.Color.indigo)
                } else {
                    Pill(text: "dangling", tint: Theme.Color.paused)
                }
            }
            .plainToolbarChrome()
        }
        .confirmationDialog(
            "Delete \(image.displayTag)?",
            isPresented: $confirmDelete,
            titleVisibility: .visible
        ) {
            Button("Delete Image", role: .destructive) {
                Task { await deleteImage() }
            }
        } message: {
            Text("Removes this image from \(appState.currentEnvironmentName).")
        }
        .toast($toastMessage)
        .task { await loadUsage() }
        .onChange(of: appState.refreshTrigger) { _, _ in
            guard appState.selectedTab == .images else { return }
            Task { await loadUsage() }
        }
    }

    private var headerSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(image.displayTag)
                .font(.headline.monospaced())
                .textSelection(.enabled)
            Text("\(Format.bytes(image.sizeBytes)) · \(image.shortID)")
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
        }
    }

    private var metadataCard: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            SectionHeader(title: "Details")
            Card {
                VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                    InfoRow(label: "Repository", value: image.repository, monospaced: true)
                    HairlineDivider()
                    InfoRow(label: "Tag", value: image.tag ?? "<none>", monospaced: true)
                    HairlineDivider()
                    InfoRow(label: "Size", value: Format.bytes(image.sizeBytes), monospaced: true)
                    HairlineDivider()
                    HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.md) {
                        Text("Image ID")
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button {
                            UIPasteboard.general.string = image.id
                            Haptics.notify(.success)
                            toastMessage = "Copied image ID"
                        } label: {
                            HStack(spacing: 4) {
                                Text(image.shortID)
                                    .font(.subheadline.monospaced().weight(.medium))
                                Image(systemName: "doc.on.doc")
                                    .font(.caption2)
                            }
                            .foregroundStyle(Theme.Color.accent)
                        }
                        .buttonStyle(.plain)
                        .hoverEffect(.highlight)
                    }
                    .font(.subheadline)
                    if let created = image.created {
                        HairlineDivider()
                        InfoRow(
                            label: "Created",
                            value: created.formatted(date: .abbreviated, time: .shortened)
                        )
                    }
                }
            }
        }
    }

    private var usageSection: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            SectionHeader(title: "Containers Using Image (\(matchingContainers.count))")
            if isLoading && matchingContainers.isEmpty {
                Card {
                    HStack {
                        ProgressView().controlSize(.small)
                        Text("Checking container usage…")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            } else if matchingContainers.isEmpty {
                Card {
                    Text("No containers are currently using this image tag.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else {
                Card(padding: 0) {
                    VStack(spacing: 0) {
                        ForEach(Array(matchingContainers.enumerated()), id: \.element.id) { idx, container in
                            NavigationLink {
                                ContainerDetailView(container: container)
                            } label: {
                                CompactContainerRow(container: container)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 12)
                            }
                            .buttonStyle(.plain)
                            .pointerHover(cornerRadius: Theme.Radius.md)

                            if idx < matchingContainers.count - 1 {
                                HairlineDivider(inset: 14)
                            }
                        }
                    }
                }
            }
        }
    }

    private func loadUsage() async {
        guard let client = appState.client, !image.isDangling else {
            matchingContainers = []
            return
        }
        isLoading = true
        defer { isLoading = false }
        let all = (try? await client.containers()) ?? []
        let tags = Set((image.repoTags ?? []).filter { $0 != "<none>:<none>" })
        matchingContainers = all.filter { $0.image == image.displayTag || tags.contains($0.image) }
    }

    private func deleteImage() async {
        guard !appState.isReadOnly else {
            toastMessage = AppState.readOnlyMessage
            return
        }
        guard let client = appState.client else { return }
        errorMessage = nil
        do {
            try await client.removeImage(id: image.id)
            Haptics.notify(.success)
            if appState.selectedImage?.id == image.id {
                appState.selectedImage = nil
            }
            if horizontalSizeClass == .compact {
                dismiss()
            }
        } catch {
            Haptics.notify(.error)
            errorMessage = error.localizedDescription
        }
    }
}

#Preview {
    let state = AppState(); state.enterDemoMode()
    return ImagesView().environment(state)
}
