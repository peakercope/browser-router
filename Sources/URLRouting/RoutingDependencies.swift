import BrowserSupport
import Foundation
import RouterCore

/// Availability plus display names, for decisions and for the failure prompt.
public protocol BrowserDirectory: BrowserAvailability {
    func displayName(forBundleIdentifier bundleIdentifier: String) -> String?
}

extension BrowserRegistry: BrowserDirectory {}

/// The configuration in effect right now (re-read for every event, so edits apply immediately).
@MainActor
public protocol ConfigurationProviding: AnyObject {
    var configuration: AppConfiguration { get }
}

/// Why the user is being asked what to do. Carries hosts only, never full URLs.
public struct RoutingFailure: Sendable, Hashable {
    public enum Kind: Sendable, Hashable {
        /// The chosen browser isn't installed (or is this app).
        case unavailable
        /// The browser exists but opening failed; the message never contains the URL.
        case launchFailed(String)
    }

    public let kind: Kind
    public let intendedBrowserIdentifier: String
    /// Display name, or the bundle ID when the app isn't installed.
    public let intendedBrowserName: String
    public let alternativeBrowserIdentifier: String?
    public let alternativeBrowserName: String?
    /// `nil` means "an unknown app".
    public let sourceName: String?
    public let hosts: [String]

    public init(
        kind: Kind, intendedBrowserIdentifier: String, intendedBrowserName: String,
        alternativeBrowserIdentifier: String?, alternativeBrowserName: String?, sourceName: String?, hosts: [String]
    ) {
        self.kind = kind
        self.intendedBrowserIdentifier = intendedBrowserIdentifier
        self.intendedBrowserName = intendedBrowserName
        self.alternativeBrowserIdentifier = alternativeBrowserIdentifier
        self.alternativeBrowserName = alternativeBrowserName
        self.sourceName = sourceName
        self.hosts = hosts
    }
}

public enum FailurePromptChoice: Sendable, Hashable {
    case openAlternative
    case copyLink
    case cancel
}

/// Asks the user what to do when the intended browser can't be used (the app shows an NSAlert).
@MainActor
public protocol FailurePrompting {
    func chooseAction(for failure: RoutingFailure) async -> FailurePromptChoice
    /// Shown once when opening in the alternative also fails. No further retries.
    func showFinalError(for failure: RoutingFailure, message: String) async
}

// MARK: - Notifications seam. No UserNotifications import here: only the app's
// adapter imports it, because `UNUserNotificationCenter.current()` raises outside an app bundle.

public enum NotificationAuthorization: Sendable, Hashable {
    case notDetermined, denied, authorized
    /// Not running from an app bundle (tests, debug runs): always use the alert.
    case unavailable
}

public enum FailureNotificationResponse: Sendable, Hashable {
    case openAlternative, copyLink, dismissed, bodyClicked
}

/// What is posted for one routing failure. Carries no URL; `id` is an opaque UUID.
public struct FailureNotification: Sendable, Hashable {
    public let id: String
    public let title: String
    /// Source + hosts only.
    public let body: String
    /// Selects the "Open in ‹name›" action's category; `nil` → no such action.
    public let alternativeBrowserIdentifier: String?
    public let alternativeBrowserName: String?
    /// No actions.
    public let isInformational: Bool

    public init(
        id: String, title: String, body: String, alternativeBrowserIdentifier: String?,
        alternativeBrowserName: String?, isInformational: Bool
    ) {
        self.id = id
        self.title = title
        self.body = body
        self.alternativeBrowserIdentifier = alternativeBrowserIdentifier
        self.alternativeBrowserName = alternativeBrowserName
        self.isInformational = isInformational
    }
}

/// `UNUserNotificationCenter`, behind a protocol so the logic is testable with fakes.
@MainActor
public protocol UserNotificationCenter: AnyObject {
    func authorizationStatus() async -> NotificationAuthorization
    /// Shows the macOS prompt if the user hasn't decided yet; `true` when allowed.
    func requestAuthorization() async -> Bool
    func post(_ notification: FailureNotification) async throws
    func removeDelivered(ids: [String])
    func removeAllDelivered()
}

@MainActor
public protocol LinkCopying {
    /// Puts all URLs on the pasteboard, newline-separated.
    func copy(_ urls: [URL])
}

@MainActor
public protocol RoutingEventRecording: AnyObject {
    func record(_ event: RoutingEvent)
}

/// Sees every event's detection, synchronously inside `URLHandlerService.handle(_:)`, right
/// after the decision (or the rejection). Routing continues unchanged afterwards.
@MainActor
public protocol DetectionObserving: AnyObject {
    func observe(_ detection: CapturedDetection)
}
