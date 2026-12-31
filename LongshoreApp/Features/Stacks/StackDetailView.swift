import SwiftUI

@MainActor
@Observable
final class StackDetailModel {
    var stack: ComposeStack
    var containers: [DockerContainer] = []
    var composeYAML = ""
    var isLoading = false
    var isBusy = false
    var isSavingYAML = false
    var errorMessage: String?
    var statusMessage: String?

    init(stack: ComposeStack) {
        self.stack = stack
    }

    func load(client: any ContainerBackend) async {
        isLoading = true
        errorMessage = nil
        async let conts = client.containers()
        async let yaml = client.stackCompose(name: stack.name)
        let all = (try? await conts) ?? []
        containers = all.filter { $0.stackName?.caseInsensitiveCompare(stack.name) == .orderedSame }
        if let loaded = try? await yaml, !loaded.isEmpty {
            composeYAML = loaded
        } else if let embedded = stack.composeYAML {
            composeYAML = embedded
        }
        isLoading = false
    }

    func setRunning(_ running: Bool, client: any ContainerBackend) async {
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }
        do {
            try await client.setStack(stack.name, running: running)
            Haptics.notify(.success)
            stack.statusRaw = running ? "running" : "exited"
            statusMessage = running ? "Stack started." : "Stack stopped."
            await load(client: client)
        } catch {
            Haptics.notify(.error)
            errorMessage = error.localizedDescription
        }
    }

    func restart(client: any ContainerBackend) async {
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }
        do {
            try await client.restartStack(stack.name)
            Haptics.notify(.success)
            statusMessage = "Stack restarted."
            await load(client: client)
        } catch {
            Haptics.notify(.error)
            errorMessage = error.localizedDescription
        }
    }

    func update(
        client: any ContainerBackend,
        serverName: String = "Longshore",
        environmentName: String = "Default"
    ) async {
        isBusy = true
        errorMessage = nil
        let handle = OperationActivityManager.shared.start(
            kind: .stackRedeploy,
            title: "Redeploying \(stack.name)",
            detail: "Pulling images & recreating services…",
            serverName: serverName,
            environmentName: environmentName
        )
        defer {
            handle.cancelIfUnfinished()
            isBusy = false
        }
        do {
            try await client.updateStack(stack.name)
            Haptics.notify(.success)
            statusMessage = "Stack images updated."
            await load(client: client)
            await handle.succeed(detail: "\(stack.name) updated")
        } catch {
            Haptics.notify(.error)
            errorMessage = error.localizedDescription
            await handle.fail(detail: error.localizedDescription)
        }
    }

    func saveCompose(client: any ContainerBackend) async -> Bool {
        isSavingYAML = true
        errorMessage = nil
        defer { isSavingYAML = false }
        do {
            try await client.saveStackCompose(name: stack.name, yaml: composeYAML)
            Haptics.notify(.success)
            statusMessage = "Compose file saved."
            return true
        } catch {
            Haptics.notify(.error)
            errorMessage = error.localizedDescription
            return false
        }
    }
}

struct StackDetailView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var model: StackDetailModel
    @State private var isEditingYAML = false

    private var stack: ComposeStack { model.stack }

    init(stack: ComposeStack) {
        _model = State(initialValue: StackDetailModel(stack: stack))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.lg) {
                if let error = model.errorMessage {
                    ErrorBanner(message: error)
                }

                if canWrite {
                    actionBar
                }
                servicesSection
                composeSection
            }
            .padding(.horizontal, Theme.Layout.horizontalPadding(for: horizontalSizeClass))
            .padding(.top, Theme.Spacing.xs)
            .padding(.bottom, Theme.Spacing.xl)
            .readableWidth(Theme.Layout.readableMaxWidth)
        }
        .background(ScreenBackground())
        .navigationTitle(stack.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                StatusPill(text: stack.state.label, color: stack.state.color)
            }
            .plainToolbarChrome()
        }
        .toast($model.statusMessage)
        .task {
            guard let client = appState.client else { return }
            await model.load(client: client)
        }
        .onChange(of: appState.refreshTrigger) { _, _ in
            guard appState.selectedTab == .stacks, let client = appState.client else { return }
            Task { await model.load(client: client) }
        }
    }

    private var canWrite: Bool {
        appState.capabilities.contains(.stacksWrite) && !appState.isReadOnly
    }

    private var canUpdate: Bool {
        appState.capabilities.contains(.stackUpdate) && !appState.isReadOnly
    }

    private var actionBar: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            SectionHeader(title: "Stack Actions")
            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: canUpdate ? 3 : 2),
                spacing: 8
            ) {
                if stack.state.isRunning {
                    IconActionButton(label: "Stop", systemImage: "stop.fill", tint: Theme.Color.error, isDisabled: model.isBusy) {
                        Task { await setRunning(false) }
                    }
                } else {
                    IconActionButton(label: "Start", systemImage: "play.fill", tint: Theme.Color.running, isDisabled: model.isBusy) {
                        Task { await setRunning(true) }
                    }
                }
                IconActionButton(label: "Restart", systemImage: "arrow.clockwise", isDisabled: model.isBusy) {
                    Task { await restart() }
                }
                if canUpdate {
                    IconActionButton(label: "Pull & Up", systemImage: "arrow.up.circle.fill", isDisabled: model.isBusy) {
                        Task { await update() }
                    }
                }
            }
        }
    }

    private var servicesSection: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            SectionHeader(title: "Containers (\(model.containers.count))")
            if model.containers.isEmpty && !model.isLoading {
                Card {
                    Text("No containers reported for this stack.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else {
                Card(padding: 0) {
                    VStack(spacing: 0) {
                        ForEach(Array(model.containers.enumerated()), id: \.element.id) { idx, container in
                            NavigationLink {
                                ContainerDetailView(container: container)
                            } label: {
                                CompactContainerRow(container: container)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 12)
                            }
                            .buttonStyle(.plain)
                            .pointerHover(cornerRadius: Theme.Radius.md)

                            if idx < model.containers.count - 1 {
                                HairlineDivider(inset: 14)
                            }
                        }
                    }
                }
            }
        }
    }

    private var composeSection: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            SectionHeader(title: "compose.yaml") {
                if isEditingYAML {
                    HStack(spacing: 12) {
                        Button("Cancel") { isEditingYAML = false }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Button {
                            Task { await saveCompose() }
                        } label: {
                            if model.isSavingYAML {
                                ProgressView().controlSize(.mini)
                            } else {
                                Text("Save")
                                    .font(.caption.weight(.bold))
                            }
                        }
                        .foregroundStyle(Theme.Color.accent)
                        .disabled(model.isSavingYAML)
                    }
                } else if canWrite && !model.composeYAML.isEmpty {
                    Button("Edit") {
                        Haptics.selection()
                        isEditingYAML = true
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.Color.accent)
                } else if appState.isReadOnly {
                    Pill(text: "Read-only", tint: Theme.Color.paused, systemImage: "lock.fill")
                }
            }

            if !appState.capabilities.contains(.stacksWrite) && model.composeYAML.isEmpty {
                Card {
                    Text("This stack is grouped read-only from container Compose labels. Compose files cannot be viewed or edited directly over the Docker Engine API.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else if isEditingYAML {
                TextEditor(text: $model.composeYAML)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(Color(white: 0.9))
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: 260)
                    .padding(12)
                    .background(Theme.Color.console)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                            .stroke(Theme.Color.accentBorder, lineWidth: 1)
                    )
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    Text(model.composeYAML.isEmpty ? "Compose file unavailable." : model.composeYAML)
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(model.composeYAML.isEmpty ? Theme.Color.stopped : Color(white: 0.86))
                        .textSelection(.enabled)
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .background(Theme.Color.console)
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                        .stroke(Theme.Color.border, lineWidth: 1)
                )
            }
        }
    }

    private func setRunning(_ running: Bool) async {
        guard !appState.isReadOnly else {
            model.statusMessage = AppState.readOnlyMessage
            return
        }
        guard let client = appState.client else { return }
        await model.setRunning(running, client: client)
    }

    private func restart() async {
        guard !appState.isReadOnly else {
            model.statusMessage = AppState.readOnlyMessage
            return
        }
        guard let client = appState.client else { return }
        await model.restart(client: client)
    }

    private func update() async {
        guard !appState.isReadOnly else {
            model.statusMessage = AppState.readOnlyMessage
            return
        }
        guard let client = appState.client else { return }
        await model.update(
            client: client,
            serverName: appState.activeServerTitle,
            environmentName: appState.currentEnvironmentName
        )
    }

    private func saveCompose() async {
        guard !appState.isReadOnly else {
            model.statusMessage = AppState.readOnlyMessage
            return
        }
        guard let client = appState.client else { return }
        if await model.saveCompose(client: client) {
            isEditingYAML = false
        }
    }
}
