import Combine
import Foundation
import RouterCore

/// Why a Settings edit was not saved.
public enum SettingsEditError: Error, Equatable, Sendable {
    case store(ConfigurationStoreError)
    case rule(RuleEditError)

    /// Shown inline in Settings; nothing fails silently.
    public var userMessage: String {
        switch self {
        case .store(.readOnly): "Can't save: the configuration file is read-only until it is fixed"
        case let .store(.writeFailed(message)): "Can't save: \(message)"
        case let .rule(error): error.userMessage
        }
    }
}

extension RuleEditError {
    public var userMessage: String {
        switch self {
        case .emptySource: "Choose an application"
        case .emptyTarget: "Choose a browser"
        case let .invalidBundleIdentifier(value): "“\(value)” isn't a valid bundle identifier"
        case .targetIsRouter: "Browser Router can't open links itself; choose another browser"
        case .sourceIsRouter: "Browser Router can't be a rule's source application"
        case .ruleNotFound: "That rule no longer exists; the configuration file was changed"
        case .emptyDomain: "Enter a domain"
        case .invalidDomain:
            "Enter a domain like example.com. Subdomains are included, so leave out *., https://, the path and the port."
        case .duplicateDomain: "A rule for this domain already exists"
        case .noCondition: "Choose an app or enter a site"
        case .duplicateRule: "A rule for this app and site already exists"
        }
    }
}

/// The live configuration, implemented by `AppState`.
@MainActor public protocol ConfigurationEditing: AnyObject {
    var configuration: AppConfiguration { get }
    var isConfigurationWritable: Bool { get }
    var storeMessage: String? { get }
    /// Emits after every load, reload or save, once all the properties above are up to date.
    var configurationPublisher: AnyPublisher<AppConfiguration, Never> { get }
    /// Applies `mutation` to the latest file contents and saves.
    func update(_ mutation: (inout AppConfiguration) throws(RuleEditError) -> Void) throws(SettingsEditError)
}

/// The system default browser, implemented by `AppState`.
@MainActor public protocol DefaultBrowserControlling: AnyObject {
    var isRouterDefault: Bool { get }
    var currentDefaultName: String { get }
    /// Emits after `isRouterDefault` / `currentDefaultName` change, e.g. once macOS's prompt is answered.
    var defaultBrowserChanges: AnyPublisher<Void, Never> { get }
    func refresh()
    /// Asks macOS to make Browser Router the default; macOS shows its own confirmation.
    func makeRouterDefault()
}

/// macOS notification permission as the General tab shows it.
public enum NotificationPermission: Equatable, Sendable {
    case notDetermined, denied, allowed
    /// Not running from the app bundle (debug runs): failures always use the alert.
    case unavailable
}

extension NotificationPermission {
    /// Shown in General, Diagnostics and the diagnostic report.
    public var displayText: String {
        switch self {
        case .allowed: "Allowed"
        case .notDetermined: "Not yet asked"
        case .denied: "Denied in System Settings"
        case .unavailable: "Not available outside the app bundle"
        }
    }
}

/// What the Diagnostics tab reads from the running app, implemented by `AppState`.
@MainActor public protocol DiagnosticsProviding: AnyObject {
    /// The GURL Apple Event handler was installed at launch.
    var isLinkHandlerInstalled: Bool { get }
    /// The app macOS opens `scheme` links with ("http", "https").
    func defaultHandler(forScheme scheme: String) -> DiagnosticReport.DefaultHandler
    func displayName(forBundleIdentifier id: String) -> String?
    /// Test Source Detection.
    var capture: DetectionCapture { get }
    /// This session's events, newest first.
    var recentEvents: [RoutingEvent] { get }
    /// Emits after `capture` or `recentEvents` changed.
    var diagnosticsChanges: AnyPublisher<Void, Never> { get }
    func armCapture()
    func stopCapture()
    /// Everything the report needs, gathered at click time.
    func reportInputs(notificationPermission: String) -> DiagnosticReport.Inputs
    func copyToPasteboard(_ text: String)
}

/// Notification permission for the General row, implemented by the app's `UNUserNotificationCenter`
/// adapter. Never requested at launch.
@MainActor public protocol NotificationPermissionProviding: AnyObject {
    func permission() async -> NotificationPermission
    /// Shows the macOS prompt if the user hasn't decided yet; `true` when allowed.
    func requestPermission() async -> Bool
    /// System Settings → Notifications.
    func openNotificationSettings()
}

public enum LoginItemStatus: Equatable, Sendable {
    case enabled, disabled, requiresApproval
    case unavailable(String)
}

/// `SMAppService.mainApp`. macOS is the only source of truth.
public protocol LoginItemControlling: Sendable {
    func status() -> LoginItemStatus
    func setEnabled(_ enabled: Bool) throws
    func openSystemSettings()
}
