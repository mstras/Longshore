import Foundation
#if canImport(ActivityKit)
import ActivityKit
#endif

// MARK: - Shared Live Activity attributes (no app-only dependencies)
//
// Compiled into BOTH the Longshore app and the LongshoreWidgets extension.

enum OperationKind: String, Codable, Hashable, Sendable {
    case updateAll
    case updateContainer
    case pruneImages
    case systemPrune
    case stackRedeploy
    case pullImage

    var symbolName: String {
        switch self {
        case .updateAll, .updateContainer:
            return "arrow.up.circle.fill"
        case .pruneImages, .systemPrune:
            return "sparkles"
        case .stackRedeploy:
            return "square.stack.3d.up.fill"
        case .pullImage:
            return "arrow.down.circle.fill"
        }
    }

    var shortLabel: String {
        switch self {
        case .updateAll, .updateContainer:
            return "Update"
        case .pruneImages, .systemPrune:
            return "Prune"
        case .stackRedeploy:
            return "Redeploy"
        case .pullImage:
            return "Pull"
        }
    }
}

enum OperationPhase: String, Codable, Hashable, Sendable {
    case running
    case succeeded
    case failed
}

#if canImport(ActivityKit)
struct OperationActivityAttributes: ActivityAttributes, Sendable {
    struct ContentState: Codable, Hashable, Sendable {
        var phase: OperationPhase
        var detail: String
        var completed: Int?
        var total: Int?
        var finishedAt: Date?
    }

    let kind: OperationKind
    let title: String
    let serverName: String
    let environmentName: String
    let startedAt: Date
}
#endif
