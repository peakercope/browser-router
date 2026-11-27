import RouterCore

/// Picks the notification or the modal alert for each routing failure.
///
/// The setting and the permission are read for **every** failure, so a change (or a permission
/// revoked in System Settings) applies to the next failure without a restart.
@MainActor
public final class FailurePromptSelector: FailurePrompting {
    private let configuration: any ConfigurationProviding
    private let center: any UserNotificationCenter
    private let notification: any FailurePrompting
    private let alert: any FailurePrompting

    public init(
        configuration: any ConfigurationProviding, center: any UserNotificationCenter,
        notification: any FailurePrompting, alert: any FailurePrompting
    ) {
        self.configuration = configuration
        self.center = center
        self.notification = notification
        self.alert = alert
    }

    public func chooseAction(for failure: RoutingFailure) async -> FailurePromptChoice {
        await usesNotification(mayRequest: true)
            ? await notification.chooseAction(for: failure)
            : await alert.chooseAction(for: failure)
    }

    /// Informational notification on the notification path, critical alert otherwise.
    /// Never asks for permission here: `chooseAction` already did for this failure.
    public func showFinalError(for failure: RoutingFailure, message: String) async {
        if await usesNotification(mayRequest: false) {
            await notification.showFinalError(for: failure, message: message)
        } else {
            await alert.showFinalError(for: failure, message: message)
        }
    }

    private func usesNotification(mayRequest: Bool) async -> Bool {
        guard configuration.configuration.showNotificationsOnRoutingErrors else { return false }
        switch await center.authorizationStatus() {
        case .authorized:
            return true
        case .notDetermined:
            // Asked in context, at the first failure; this link waits for the answer.
            return mayRequest ? await center.requestAuthorization() : false
        case .denied, .unavailable:
            return false
        }
    }
}
