import SwiftUI

@MainActor
@Observable
final class StacksModel {
    var stacks: [ComposeStack] = []
    var isLoading = false
    var errorMessage: String?

    func load(_ client: APIClient) async {
        isLoading = true; errorMessage = nil
        do { stacks = try await client.stacks() }
        catch { errorMessage = error.localizedDescription }
        isLoading = false
    }

    func toggle(_ stack: ComposeStack, client: APIClient) async {
        do {
            try await client.setStack(stack.name, running: !(stack.state.isRunning))
            await load(client)
        } catch { errorMessage = error.localizedDescription }
    }
}

struct StacksView: View {
    @Environment(AppState.self) private var appState
    @State private var model = StacksModel()

    var body: some View {
        NavigationStack {
            Group {
                if model.stacks.isEmpty && !model.isLoading {
                    EmptyStateView(title: "No Stacks",
                                   message: "No Compose stacks found on this environment.",
                                   systemImage: "square.stack.3d.up")
                } else {
                    List {
                        if let error = model.errorMessage {
                            ErrorBanner(message: error).listRowInsets(EdgeInsets())
                        }
                        ForEach(model.stacks) { stack in
                            stackRow(stack)
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.Color.background)
            .navigationTitle("Stacks")
            .refreshable { await reload() }
            .task { await reload() }
        }
    }

    private func stackRow(_ stack: ComposeStack) -> some View {
        HStack(spacing: Theme.Spacing.md) {
            Image(systemName: "square.stack.3d.up.fill")
                .foregroundStyle(stack.state.color)
                .font(.title3)
            VStack(alignment: .leading, spacing: 2) {
                Text(stack.name).font(.body.weight(.medium))
                Text("\(stack.serviceCount ?? 0) service\(stack.serviceCount == 1 ? "" : "s")")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button {
                Task {
                    guard let client = appState.client else { return }
                    await model.toggle(stack, client: client)
                }
            } label: {
                Image(systemName: stack.state.isRunning ? "stop.fill" : "play.fill")
            }
            .buttonStyle(.bordered)
            .tint(stack.state.isRunning ? Theme.Color.error : Theme.Color.running)
        }
        .padding(.vertical, 2)
    }

    private func reload() async {
        guard let client = appState.client else { return }
        await model.load(client)
    }
}

#Preview {
    let state = AppState(); state.enterDemoMode()
    return StacksView().environment(state)
}
