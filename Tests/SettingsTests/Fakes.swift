import BrowserSupport
import Combine
import Foundation
import RouterCore
@testable import SettingsSupport

let routerID = "com.peakercope.BrowserRouter"
let slackID = "com.tinyspeck.slackmacgap"
let edgeID = "com.microsoft.edgemac"
let safariID = "com.apple.Safari"

/// In-memory configuration store standing in for `AppState`.
@MainActor
final class FakeEditor: ConfigurationEditing {
    var configuration: AppConfiguration
    var isConfigurationWritable = true
    var storeMessage: String?
    var updateCount = 0
    /// Simulates a failing write after the mutation succeeded.
    var storeError: ConfigurationStoreError?
    private let subject = PassthroughSubject<AppConfiguration, Never>()
    var configurationPublisher: AnyPublisher<AppConfiguration, Never> { subject.eraseToAnyPublisher() }

    init(_ configuration: AppConfiguration = AppConfiguration()) {
        self.configuration = configuration
    }

    func update(_ mutation: (inout AppConfiguration) throws(RuleEditError) -> Void) throws(SettingsEditError) {
        updateCount += 1
        guard isConfigurationWritable else { throw .store(.readOnly) }
        var copy = configuration
        do { try mutation(&copy) } catch { throw .rule(error) }
        if let storeError { throw .store(storeError) }
        configuration = copy
        subject.send(copy)
    }

    /// A hand edit or reload delivered by the watcher.
    func externalChange(_ configuration: AppConfiguration, writable: Bool = true, message: String? = nil) {
        self.configuration = configuration
        isConfigurationWritable = writable
        storeMessage = message
        subject.send(configuration)
    }
}

@MainActor
final class FakeDefaultBrowser: DefaultBrowserControlling {
    var isRouterDefault = false
    var currentDefaultName = "Safari"
    var refreshCount = 0
    var makeDefaultCount = 0
    private let subject = PassthroughSubject<Void, Never>()
    var defaultBrowserChanges: AnyPublisher<Void, Never> { subject.eraseToAnyPublisher() }

    func refresh() { refreshCount += 1 }
    func makeRouterDefault() { makeDefaultCount += 1 }

    func change(isRouter: Bool, name: String) {
        isRouterDefault = isRouter
        currentDefaultName = name
        subject.send()
    }
}

final class FakeLoginItem: LoginItemControlling, @unchecked Sendable {
    struct Failure: LocalizedError { var errorDescription: String? { "Operation not permitted" } }

    var current: LoginItemStatus = .disabled
    var failNextSet = false
    var setCalls: [Bool] = []
    var openedSettings = 0

    func status() -> LoginItemStatus { current }

    func setEnabled(_ enabled: Bool) throws {
        setCalls.append(enabled)
        if failNextSet { failNextSet = false; throw Failure() }
        current = enabled ? .enabled : .disabled
    }

    func openSystemSettings() { openedSettings += 1 }
}

/// Stands in for the app's `UNUserNotificationCenter` adapter.
@MainActor
final class FakeNotificationPermission: NotificationPermissionProviding {
    var current: NotificationPermission = .notDetermined
    /// What the macOS prompt would answer.
    var grantOnRequest = true
    var requestCount = 0
    var openedSettings = 0

    func permission() async -> NotificationPermission { current }

    func requestPermission() async -> Bool {
        requestCount += 1
        current = grantOnRequest ? .allowed : .denied
        return grantOnRequest
    }

    func openNotificationSettings() { openedSettings += 1 }
}

/// Stands in for `AppState` as the Diagnostics tab's provider.
@MainActor
final class FakeDiagnostics: DiagnosticsProviding {
    var isLinkHandlerInstalled = true
    var handlers: [String: DiagnosticReport.DefaultHandler] = [
        "http": .init(name: "Browser Router", isRouter: true),
        "https": .init(name: "Browser Router", isRouter: true),
    ]
    private(set) var capture = DetectionCapture()
    private(set) var recentEvents: [RoutingEvent] = []
    var names: [String: String] = [:]
    var inputs = sampleReportInputs()
    private(set) var copied: [String] = []
    private let subject = PassthroughSubject<Void, Never>()
    var diagnosticsChanges: AnyPublisher<Void, Never> { subject.eraseToAnyPublisher() }

    func defaultHandler(forScheme scheme: String) -> DiagnosticReport.DefaultHandler {
        handlers[scheme] ?? .init(name: "None", isRouter: false)
    }

    func displayName(forBundleIdentifier id: String) -> String? { names[id] }

    func armCapture() { capture.arm(); subject.send() }
    func stopCapture() { capture.stop(); subject.send() }

    /// A link arriving while the tab is open.
    func deliver(_ detection: CapturedDetection) {
        if capture.offer(detection) { subject.send() }
    }

    func record(_ event: RoutingEvent) {
        recentEvents.insert(event, at: 0)
        subject.send()
    }

    func reportInputs(notificationPermission: String) -> DiagnosticReport.Inputs {
        var result = inputs
        result.notificationPermission = notificationPermission
        return result
    }

    func copyToPasteboard(_ text: String) { copied.append(text) }
}

func sampleReportInputs() -> DiagnosticReport.Inputs {
    DiagnosticReport.Inputs(
        appVersion: "0.9.0", appBuild: "2", macOSVersion: "27.2", architecture: "arm64",
        generatedAt: Date(timeIntervalSince1970: 1_800_000_000), homeDirectory: "/Users/tester",
        defaultBrowserForHTTP: .init(name: "Browser Router", isRouter: true),
        defaultBrowserForHTTPS: .init(name: "Browser Router", isRouter: true),
        isLinkHandlerInstalled: true,
        configurationPath: "/Users/tester/Library/Application Support/BrowserRouter/config.json",
        storeStatus: "loaded", configuration: AppConfiguration(), notificationPermission: "",
        installedIdentifiers: [safariID], browsers: [.init(name: "Safari", bundleIdentifier: safariID)],
        capture: nil, events: [])
}

struct FakeCatalog: ApplicationCatalog {
    var handlers: [URL] = []
    var preferred: [String: URL] = [:]
    var bundles: [URL: ApplicationBundleInfo] = [:]

    func applicationURLs(toOpen url: URL) -> [URL] { handlers }
    func preferredApplicationURL(forBundleIdentifier id: String) -> URL? {
        preferred.first { $0.key.caseInsensitiveCompare(id) == .orderedSame }?.value
    }
    func bundleInfo(at applicationURL: URL) -> ApplicationBundleInfo? { bundles[applicationURL] }

    mutating func install(_ id: String?, name: String, browser: Bool = false) {
        let url = URL(fileURLWithPath: "/Applications/\(name).app")
        bundles[url] = ApplicationBundleInfo(bundleIdentifier: id, name: name)
        if let id { preferred[id] = url }
        if browser { handlers.append(url) }
    }

    /// Slack and VS Code (apps), Safari and Edge (browsers).
    static var standard: FakeCatalog {
        var catalog = FakeCatalog()
        catalog.install(slackID, name: "Slack")
        catalog.install("com.microsoft.VSCode", name: "Visual Studio Code")
        catalog.install(safariID, name: "Safari", browser: true)
        catalog.install(edgeID, name: "Microsoft Edge", browser: true)
        return catalog
    }
}

struct FakeScanner: ApplicationScanning {
    var apps: [InstalledApplication]
    func scan() async -> [InstalledApplication] { apps }
}

func app(_ id: String, _ name: String, running: Bool = false) -> InstalledApplication {
    InstalledApplication(bundleIdentifier: id, name: name, url: URL(fileURLWithPath: "/Applications/\(name).app"),
                         isRunning: running)
}

/// The configuration as tests built it before rules became one list: the rules without a site
/// first, then the rules with a site, in `routingRules`. Rule positions in warnings follow that order.
extension AppConfiguration {
    init(
        routingEnabled: Bool = true,
        fallbackBrowserIdentifier: String = AppConfiguration.defaultFallbackBrowserIdentifier,
        matchAncestorApplications: Bool = false,
        rules: [Rule],
        domainRules: [Rule] = []
    ) {
        self.init(
            routingEnabled: routingEnabled, fallbackBrowserIdentifier: fallbackBrowserIdentifier,
            matchAncestorApplications: matchAncestorApplications, routingRules: rules + domainRules)
    }

    init(
        routingEnabled: Bool = true,
        fallbackBrowserIdentifier: String = AppConfiguration.defaultFallbackBrowserIdentifier,
        matchAncestorApplications: Bool = false,
        domainRules: [Rule]
    ) {
        self.init(
            routingEnabled: routingEnabled, fallbackBrowserIdentifier: fallbackBrowserIdentifier,
            matchAncestorApplications: matchAncestorApplications, routingRules: domainRules)
    }
}
