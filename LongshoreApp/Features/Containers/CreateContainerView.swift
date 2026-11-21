import SwiftUI

@MainActor
@Observable
final class CreateContainerModel {
    var spec = ContainerSpec()
    var isSubmitting = false
    var errorMessage: String?

    func create(_ client: APIClient) async -> Bool {
        isSubmitting = true
        errorMessage = nil
        defer { isSubmitting = false }
        do {
            try await client.createContainer(spec)
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }
}

struct CreateContainerView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    /// Optional container to prefill from (acts as "edit / recreate").
    var basedOn: DockerContainer?
    var onCreated: (() -> Void)?

    @State private var model = CreateContainerModel()

    var body: some View {
        NavigationStack {
            Form {
                if let error = model.errorMessage {
                    Section { ErrorBanner(message: error) }
                }

                Section("Container") {
                    TextField("Name (optional)", text: $model.spec.name)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("Image  e.g. nginx:latest", text: $model.spec.image)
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
            .navigationTitle(basedOn == nil ? "New Container" : "Recreate")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if model.isSubmitting {
                        ProgressView()
                    } else {
                        Button("Create") { Task { await submit() } }
                            .disabled(!model.spec.isValid)
                    }
                }
            }
            .onAppear(perform: prefillIfNeeded)
        }
    }

    // MARK: Sections

    private var portsSection: some View {
        Section("Port Mappings") {
            ForEach($model.spec.ports) { $port in
                HStack {
                    TextField("Host", text: $port.host).keyboardType(.numberPad)
                    Image(systemName: "arrow.right").foregroundStyle(.tertiary)
                    TextField("Container", text: $port.container).keyboardType(.numberPad)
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
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    Text("=").foregroundStyle(.tertiary)
                    TextField("value", text: $variable.value)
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
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    Image(systemName: "arrow.right").foregroundStyle(.tertiary)
                    TextField("/path/in/container", text: $volume.target)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                }
            }
            .onDelete { model.spec.volumes.remove(atOffsets: $0) }
            Button("Add volume", systemImage: "plus") {
                model.spec.volumes.append(.init())
            }
        }
    }

    // MARK: Actions

    private func prefillIfNeeded() {
        guard let base = basedOn, model.spec.image.isEmpty else { return }
        model.spec.image = base.image
        model.spec.name = base.displayName + "-copy"
        if let ports = base.ports {
            model.spec.ports = ports.map {
                .init(host: $0.publicPort.map(String.init) ?? "",
                      container: String($0.privatePort),
                      proto: $0.type ?? "tcp")
            }
        }
    }

    private func submit() async {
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
