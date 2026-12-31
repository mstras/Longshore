import SwiftUI

@MainActor
@Observable
final class CreateContainerModel {
    var spec = ContainerSpec()
    var isSubmitting = false
    var isLoadingTemplate = false
    var errorMessage: String?

    func create(_ client: any ContainerBackend) async -> Bool {
        isSubmitting = true
        errorMessage = nil
        defer { isSubmitting = false }
        do {
            try await client.createContainer(spec)
            Haptics.notify(.success)
            return true
        } catch {
            Haptics.notify(.error)
            errorMessage = error.localizedDescription
            return false
        }
    }

    func prefill(from base: DockerContainer, client: (any ContainerBackend)?) async {
        guard spec.image.isEmpty else { return }
        spec.image = base.image
        spec.name = base.displayName + "-copy"
        if let ports = base.ports {
            spec.ports = ports.map {
                .init(host: $0.publicPort.map(String.init) ?? "",
                      container: String($0.privatePort),
                      proto: $0.type ?? "tcp")
            }
        }
        guard let client else { return }
        isLoadingTemplate = true
        defer { isLoadingTemplate = false }
        if let inspect = try? await client.inspectContainer(id: base.id) {
            if let rp = inspect.restartPolicy,
               let parsed = ContainerSpec.RestartPolicy(rawValue: rp) {
                spec.restartPolicy = parsed
            }
            spec.env = inspect.env.map { .init(key: $0.key, value: $0.value) }
            spec.volumes = inspect.mounts.map { .init(source: $0.source, target: $0.destination) }
        }
    }
}

struct CreateContainerView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    /// Optional container to prefill from (acts as "duplicate / recreate").
    var basedOn: DockerContainer?
    var onCreated: (() -> Void)?

    @State private var model = CreateContainerModel()

    private let quickImages = ["nginx:latest", "redis:7-alpine", "postgres:16", "alpine:3.20"]

    var body: some View {
        NavigationStack {
            Form {
                if let error = model.errorMessage {
                    Section { ErrorBanner(message: error) }
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }

                Section("Container") {
                    TextField("Image  e.g. nginx:latest", text: $model.spec.image)
                        .font(.subheadline.monospaced())
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    if basedOn == nil && model.spec.image.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(quickImages, id: \.self) { preset in
                                    Button(preset) {
                                        Haptics.selection()
                                        model.spec.image = preset
                                    }
                                    .font(.caption2.monospaced().weight(.medium))
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 4)
                                    .background(Theme.Color.surfaceRaised)
                                    .clipShape(Capsule())
                                }
                            }
                        }
                        .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 8, trailing: 16))
                    }

                    TextField("Name (optional)", text: $model.spec.name)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    Picker("Restart policy", selection: $model.spec.restartPolicy) {
                        ForEach(ContainerSpec.RestartPolicy.allCases) { Text($0.label).tag($0) }
                    }
                }

                portsSection
                envSection
                volumesSection
            }
            .scrollContentBackground(.hidden)
            .background(Theme.Color.background)
            .navigationTitle(basedOn == nil ? "New Container" : "Duplicate / Recreate")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if model.isSubmitting || model.isLoadingTemplate {
                        ProgressView()
                    } else {
                        Button("Create") { Task { await submit() } }
                            .fontWeight(.semibold)
                            .disabled(!model.spec.isValid || appState.isReadOnly)
                    }
                }
            }
            .task {
                if let basedOn {
                    await model.prefill(from: basedOn, client: appState.client)
                }
            }
        }
    }

    // MARK: Sections

    private var portsSection: some View {
        Section("Port Mappings") {
            ForEach($model.spec.ports) { $port in
                HStack {
                    TextField("Host", text: $port.host)
                        .font(.subheadline.monospaced())
                        .keyboardType(.numberPad)
                    Image(systemName: "arrow.right").foregroundStyle(.tertiary)
                    TextField("Container", text: $port.container)
                        .font(.subheadline.monospaced())
                        .keyboardType(.numberPad)
                    Picker("", selection: $port.proto) {
                        Text("tcp").tag("tcp"); Text("udp").tag("udp")
                    }
                    .labelsHidden()
                }
            }
            .onDelete { model.spec.ports.remove(atOffsets: $0) }
            Button("Add port", systemImage: "plus") {
                model.spec.ports.append(.init())
            }
        }
    }

    private var envSection: some View {
        Section("Environment Variables") {
            ForEach($model.spec.env) { $variable in
                HStack {
                    TextField("KEY", text: $variable.key)
                        .font(.subheadline.monospaced())
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    Text("=").foregroundStyle(.tertiary)
                    TextField("value", text: $variable.value)
                        .font(.subheadline.monospaced())
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                }
            }
            .onDelete { model.spec.env.remove(atOffsets: $0) }
            Button("Add variable", systemImage: "plus") {
                model.spec.env.append(.init())
            }
        }
    }

    private var volumesSection: some View {
        Section("Volumes") {
            ForEach($model.spec.volumes) { $volume in
                HStack {
                    TextField("source / named vol", text: $volume.source)
                        .font(.subheadline.monospaced())
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    Image(systemName: "arrow.right").foregroundStyle(.tertiary)
                    TextField("/path/in/container", text: $volume.target)
                        .font(.subheadline.monospaced())
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                }
            }
            .onDelete { model.spec.volumes.remove(atOffsets: $0) }
            Button("Add volume", systemImage: "plus") {
                model.spec.volumes.append(.init())
            }
        }
    }

    private func submit() async {
        guard !appState.isReadOnly else {
            model.errorMessage = AppState.readOnlyMessage
            return
        }
        guard let client = appState.client else { return }
        if await model.create(client) {
            onCreated?()
            dismiss()
        }
    }
}

#Preview {
    let state = AppState(); state.enterDemoMode()
    return CreateContainerView().environment(state)
}
