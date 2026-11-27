import Foundation
import OSLog
import RouterCore

/// A routing failure as an actionable notification.
///
/// Suspends the event's `Task` instead of blocking the main thread, so other links keep routing.
/// The URL never leaves this process: the notification carries an opaque id, and the URLs stay
/// in the suspended `Task`. Each pending choice is resumed exactly once (remove, then resume).
@MainActor
public final class NotificationFailurePrompt: FailurePrompting {
    private struct Pending {
        let failure: RoutingFailure
        let continuation: CheckedContinuation<FailureNotificationResponse, Never>
    }

    private let center: any UserNotificationCenter
    /// The modal alert: for a body click and when posting fails.
    private let alert: any FailurePrompting
    private var pending: [String: Pending] = [:]
    /// Ids whose `post` hasn't returned yet…
    private var postingIDs: Set<String> = []
    /// …and the first response that arrived for one of them meanwhile.
    private var earlyResponses: [String: FailureNotificationResponse] = [:]
    private let logger = Logger(subsystem: "com.peakercope.BrowserRouter", category: "notifications")

    public init(center: any UserNotificationCenter, alert: any FailurePrompting) {
        self.center = center
        self.alert = alert
    }

    public func chooseAction(for failure: RoutingFailure) async -> FailurePromptChoice {
        let id = UUID().uuidString
        postingIDs.insert(id)
        do {
            try await center.post(Self.notification(for: failure, id: id))
        } catch {
            postingIDs.remove(id)
            earlyResponses.removeValue(forKey: id)
            logger.error("Posting the failure notification failed: \(error.localizedDescription, privacy: .public)")
            return await alert.chooseAction(for: failure)
        }

        postingIDs.remove(id)
        let response: FailureNotificationResponse
        if let early = earlyResponses.removeValue(forKey: id) {
            response = early
        } else {
            response = await withCheckedContinuation { pending[id] = Pending(failure: failure, continuation: $0) }
        }
        center.removeDelivered(ids: [id])

        return switch response {
        case .openAlternative: .openAlternative
        case .copyLink: .copyLink
        case .dismissed: .cancel
        case .bodyClicked: await alert.chooseAction(for: failure)  // All three choices
        }
    }

    /// The alternative also failed. Informational only (no actions); nothing waits for it.
    public func showFinalError(for failure: RoutingFailure, message: String) async {
        let notification = FailureNotification(
            id: UUID().uuidString,
            title: "Couldn't open link in \(failure.alternativeBrowserName ?? "the alternative browser")",
            body: "\(message)\n\nThe link was not opened. Use Copy Link next time to keep it.",
            alternativeBrowserIdentifier: nil, alternativeBrowserName: nil, isInformational: true)
        do {
            try await center.post(notification)
        } catch {
            logger.error("Posting the final-error notification failed: \(error.localizedDescription, privacy: .public)")
            await alert.showFinalError(for: failure, message: message)
        }
    }

    /// Called by the adapter's delegate. Unknown ids are stale: logged, removed, ignored.
    public func handle(_ response: FailureNotificationResponse, forID id: String) {
        if let entry = pending.removeValue(forKey: id) {
            entry.continuation.resume(returning: response)
        } else if postingIDs.contains(id) {
            if earlyResponses[id] == nil { earlyResponses[id] = response }  // the first one wins
        } else {
            logger.notice("Ignored a response for an unknown notification")
            center.removeDelivered(ids: [id])
        }
    }

    /// The app is quitting. Every pending choice becomes Cancel; their notifications are removed.
    public func cancelAll() {
        for id in postingIDs where earlyResponses[id] == nil {
            earlyResponses[id] = .dismissed
        }
        let entries = pending
        pending = [:]
        center.removeDelivered(ids: Array(entries.keys))
        for entry in entries.values {
            entry.continuation.resume(returning: .dismissed)
        }
    }

    /// The same information the alert shows. No URL.
    static func notification(for failure: RoutingFailure, id: String) -> FailureNotification {
        let source = failure.sourceName ?? "an unknown app"
        let hosts = failure.hosts.isEmpty ? "a link" : failure.hosts.joined(separator: ", ")
        return FailureNotification(
            id: id,
            title: "Couldn't open link in \(failure.intendedBrowserName)",
            body: "From \(source): \(hosts)",
            alternativeBrowserIdentifier: failure.alternativeBrowserIdentifier,
            alternativeBrowserName: failure.alternativeBrowserName,
            isInformational: false)
    }
}
