import AppKit
import OSLog
import SettingsSupport
import URLRouting
@preconcurrency import UserNotifications

/// `UNUserNotificationCenter` behind the `UserNotificationCenter` seam, and its
/// delegate. The **only** file that imports `UserNotifications`: `UNUserNotificationCenter.current()`
/// raises outside an app bundle, so it is created only from one (`makeIfAvailable`).
@MainActor
final class UserNotificationCenterAdapter: NSObject, UserNotificationCenter, NotificationPermissionProviding {
    private enum Action {
        static let open = "open"
        static let copy = "copy"
    }

    private enum Category {
        static let copy = "failure.copy"
        static let info = "failure.info"
        static func open(_ alternativeBundleIdentifier: String) -> String { "failure.open.\(alternativeBundleIdentifier)" }
    }

    /// Delivered to `NotificationFailurePrompt.handle(_:forID:)`. Set by the app delegate.
    var onResponse: ((FailureNotificationResponse, String) -> Void)?

    private let center: UNUserNotificationCenter
    private let logger = Logger(subsystem: "com.peakercope.BrowserRouter", category: "notifications")

    private init(center: UNUserNotificationCenter) {
        self.center = center
    }

    /// `nil` unless running from an `.app` bundle with a bundle ID (tests, `swift run`).
    static func makeIfAvailable() -> UserNotificationCenterAdapter? {
        guard Bundle.main.bundleURL.pathExtension == "app", Bundle.main.bundleIdentifier != nil else { return nil }
        return UserNotificationCenterAdapter(center: .current())
    }

    /// From `applicationWillFinishLaunching`, so a response that relaunched the app is delivered
    /// (and ignored as unknown). Stale notifications from earlier runs are removed.
    func activate() {
        center.delegate = self
        removeAllDelivered()
    }

    // MARK: - UserNotificationCenter

    func authorizationStatus() async -> NotificationAuthorization {
        switch await center.notificationSettings().authorizationStatus {
        case .notDetermined: .notDetermined
        case .authorized, .provisional: .authorized
        case .denied: .denied
        @unknown default: .denied
        }
    }

    func requestAuthorization() async -> Bool {
        do {
            return try await center.requestAuthorization(options: [.alert])
        } catch {
            logger.error("Notification authorization failed: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    /// Title and body only; `userInfo` stays empty and the request identifier is the opaque id.
    func post(_ notification: FailureNotification) async throws {
        let content = UNMutableNotificationContent()
        content.title = notification.title
        content.body = notification.body
        content.categoryIdentifier = await register(category(for: notification))
        try await center.add(UNNotificationRequest(identifier: notification.id, content: content, trigger: nil))
    }

    func removeDelivered(ids: [String]) {
        center.removeDeliveredNotifications(withIdentifiers: ids)
    }

    func removeAllDelivered() {
        center.removeAllDeliveredNotifications()
    }

    // MARK: - NotificationPermissionProviding (General tab)

    func permission() async -> NotificationPermission {
        switch await authorizationStatus() {
        case .notDetermined: .notDetermined
        case .authorized: .allowed
        case .denied: .denied
        case .unavailable: .unavailable
        }
    }

    func requestPermission() async -> Bool {
        await requestAuthorization()
    }

    func openNotificationSettings() {
        let id = Bundle.main.bundleIdentifier ?? ""
        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(id)") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - Categories

    /// `failure.copy`, `failure.open.<alternative-bundle-id>` or `failure.info`, all with
    /// `.customDismissAction` so dismissal is reported.
    private func category(for notification: FailureNotification) -> UNNotificationCategory {
        let copy = UNNotificationAction(identifier: Action.copy, title: "Copy Link")
        let identifier: String
        let actions: [UNNotificationAction]
        if notification.isInformational {
            identifier = Category.info
            actions = []
        } else if let alternativeID = notification.alternativeBrowserIdentifier,
                  let alternativeName = notification.alternativeBrowserName {
            identifier = Category.open(alternativeID)
            actions = [UNNotificationAction(identifier: Action.open, title: "Open in \(alternativeName)"), copy]
        } else {
            identifier = Category.copy
            actions = [copy]
        }
        return UNNotificationCategory(
            identifier: identifier, actions: actions, intentIdentifiers: [], options: [.customDismissAction])
    }

    /// Registered on demand by merging with the existing set.
    private func register(_ category: UNNotificationCategory) async -> String {
        let existing = await center.notificationCategories()
        let same = existing.first { $0.identifier == category.identifier }
        if same?.actions.map(\.title) != category.actions.map(\.title) {
            center.setNotificationCategories(existing.filter { $0.identifier != category.identifier }.union([category]))
        }
        return category.identifier
    }

    private func deliver(actionIdentifier: String, id: String) {
        let response: FailureNotificationResponse
        switch actionIdentifier {
        case Action.open: response = .openAlternative
        case Action.copy: response = .copyLink
        case UNNotificationDefaultActionIdentifier: response = .bodyClicked
        case UNNotificationDismissActionIdentifier: response = .dismissed
        default:
            logger.notice("Ignored an unknown notification action: \(actionIdentifier, privacy: .public)")
            return
        }
        onResponse?(response, id)
    }
}

extension UserNotificationCenterAdapter: UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse
    ) async {
        let action = response.actionIdentifier
        let id = response.notification.request.identifier
        await MainActor.run { deliver(actionIdentifier: action, id: id) }
    }

    /// Shown even while Settings is frontmost.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list]
    }
}

/// Outside an app bundle (debug runs): every failure uses the alert.
@MainActor
final class UnavailableNotificationCenter: UserNotificationCenter, NotificationPermissionProviding {
    struct Unavailable: Error {}

    func authorizationStatus() async -> NotificationAuthorization { .unavailable }
    func requestAuthorization() async -> Bool { false }
    func post(_ notification: FailureNotification) async throws { throw Unavailable() }
    func removeDelivered(ids: [String]) {}
    func removeAllDelivered() {}

    func permission() async -> NotificationPermission { .unavailable }
    func requestPermission() async -> Bool { false }
    func openNotificationSettings() {}
}
