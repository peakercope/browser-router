import AppKit
import BrowserSupport
import Combine
import OSLog
import RouterCore
import SettingsSupport
import URLRouting

/// Observable app state for the menu, and the live configuration/event sink for the coordinator.
/// Settings edits go through it too (`ConfigurationEditing`), so a saved change
/// applies to the next routed link.
@MainActor
final class AppState: ObservableObject, ConfigurationProviding, RoutingEventRecording,
    ConfigurationEditing, DefaultBrowserControlling, DetectionObserving, DiagnosticsProviding {
    struct DefaultBrowserStatus: Equatable {
        var isRouter: Bool
        var name: String
    }

    @Published private(set) var configuration: AppConfiguration
    @Published private(set) var storeMessage: String?
    @Published private(set) var isConfigurationWritable: Bool
    @Published private(set) var warnings: [ConfigurationWarning] = []
    @Published private(set) var eventLog = RoutingEventLog()
    /// Test Source Detection.
    @Published private(set) var capture = DetectionCapture()
    @Published private(set) var browsers: [Browser] = []
    @Published private(set) var defaultBrowser = DefaultBrowserStatus(isRouter: false, name: "Unknown")
    @Published private(set) var actionError: String?

    let store: ConfigurationStore
    let registry: BrowserRegistry
    /// Set by the app delegate; reports whether the GURL handler is installed (Diagnostics).
    weak var eventHandler: AppleEventHandler?
    private var watcher: ConfigurationWatcher?
    private let configurationSubject = PassthroughSubject<AppConfiguration, Never>()
    private let defaultBrowserSubject = PassthroughSubject<Void, Never>()
    private let diagnosticsSubject = PassthroughSubject<Void, Never>()
    private let logger = Logger(subsystem: AppIdentity.bundleIdentifier, category: "app")

    init(store: ConfigurationStore, registry: BrowserRegistry) {
        self.store = store
        self.registry = registry
        store.load()
        configuration = store.configuration
        storeMessage = store.status.message
        isConfigurationWritable = store.isWritable
        warnings = store.configuration.validationWarnings(routerBundleIdentifier: AppIdentity.bundleIdentifier)
        logger.notice("Configuration loaded: \(String(describing: store.status), privacy: .public)")
    }

    /// Starts file watching and the initial browser discovery. Call once after launch.
    func start() {
        refreshBrowsers()
        refreshDefaultBrowser()
        let watcher = ConfigurationWatcher(fileURL: store.fileURL) { [weak self] in
            self?.reloadIfChanged()
        }
        watcher.start()
        self.watcher = watcher
        // The MenuBarExtra menu begins tracking each time it opens: recompute the default browser then.
        NotificationCenter.default.addObserver(
            forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshDefaultBrowser() }
        }
    }

    // MARK: - RoutingEventRecording

    func record(_ event: RoutingEvent) {
        eventLog.append(event)
        diagnosticsSubject.send()
    }

    // MARK: - DetectionObserving

    /// Called for every event; only publishes when a capture was armed.
    func observe(_ detection: CapturedDetection) {
        var updated = capture
        if updated.offer(detection) {
            capture = updated
            diagnosticsSubject.send()
        }
    }

    // MARK: - DiagnosticsProviding

    var isLinkHandlerInstalled: Bool { eventHandler?.isInstalled ?? false }
    var recentEvents: [RoutingEvent] { eventLog.events }
    /// Emits after `capture` or the event log changed (unlike `@Published`, which emits before).
    var diagnosticsChanges: AnyPublisher<Void, Never> { diagnosticsSubject.eraseToAnyPublisher() }

    func armCapture() {
        capture.arm()
        diagnosticsSubject.send()
    }

    func stopCapture() {
        capture.stop()
        diagnosticsSubject.send()
    }

    func displayName(forBundleIdentifier id: String) -> String? {
        registry.displayName(forBundleIdentifier: id)
    }

    /// The app macOS currently opens `scheme` links with.
    func defaultHandler(forScheme scheme: String) -> DiagnosticReport.DefaultHandler {
        guard let probe = URL(string: "\(scheme)://example.invalid"),
              let appURL = NSWorkspace.shared.urlForApplication(toOpen: probe) else {
            return DiagnosticReport.DefaultHandler(name: "None", isRouter: false)
        }
        let info = registry.catalog.bundleInfo(at: appURL)
        let isRouter = info?.bundleIdentifier?.caseInsensitiveCompare(AppIdentity.bundleIdentifier) == .orderedSame
        return DiagnosticReport.DefaultHandler(
            name: info?.name ?? appURL.deletingPathExtension().lastPathComponent, isRouter: isRouter)
    }

    func reportInputs(notificationPermission: String) -> DiagnosticReport.Inputs {
        let info = Bundle.main.infoDictionary ?? [:]
        let config = configuration
        let referenced = [config.fallbackBrowserIdentifier] + config.rules.map(\.targetBrowserIdentifier)
            + config.domainRules.map(\.targetBrowserIdentifier)
        var captured: CapturedDetection?
        if case let .captured(detection) = capture.state { captured = detection }
        #if arch(arm64)
        let architecture = "arm64"
        #else
        let architecture = "x86_64"
        #endif
        return DiagnosticReport.Inputs(
            appVersion: info["CFBundleShortVersionString"] as? String ?? "unknown",
            appBuild: info["CFBundleVersion"] as? String ?? "unknown",
            macOSVersion: ProcessInfo.processInfo.operatingSystemVersionString,
            architecture: architecture,
            generatedAt: Date(),
            homeDirectory: FileManager.default.homeDirectoryForCurrentUser.path,
            defaultBrowserForHTTP: defaultHandler(forScheme: "http"),
            defaultBrowserForHTTPS: defaultHandler(forScheme: "https"),
            isLinkHandlerInstalled: isLinkHandlerInstalled,
            configurationPath: store.fileURL.path,
            storeStatus: String(describing: store.status),
            configuration: config,
            notificationPermission: notificationPermission,
            installedIdentifiers: Set(referenced.filter { isInstalled($0) }),
            browsers: browsers.map { DiagnosticReport.BrowserLine(name: $0.name, bundleIdentifier: $0.bundleIdentifier) },
            capture: captured,
            events: eventLog.events)
    }

    // MARK: - Configuration

    func reloadConfiguration() {
        store.load()
        applyStoreState()
    }

    private func reloadIfChanged() {
        if store.reloadIfChanged() { applyStoreState() }
    }

    private func applyStoreState() {
        configuration = store.configuration
        storeMessage = store.status.message
        isConfigurationWritable = store.isWritable
        warnings = configuration.validationWarnings(routerBundleIdentifier: AppIdentity.bundleIdentifier)
        logger.notice("Configuration reloaded: \(String(describing: self.store.status), privacy: .public)")
        configurationSubject.send(configuration)
    }

    // MARK: - ConfigurationEditing

    /// Emits after `applyStoreState` has updated every property (unlike `@Published`, which emits before).
    var configurationPublisher: AnyPublisher<AppConfiguration, Never> {
        configurationSubject.eraseToAnyPublisher()
    }

    func update(_ mutation: (inout AppConfiguration) throws(RuleEditError) -> Void) throws(SettingsEditError) {
        defer { applyStoreState() }
        do {
            try store.update(mutation)
        } catch {
            switch error {
            case let .store(storeError): throw .store(storeError)
            case let .mutation(ruleError): throw .rule(ruleError)
            }
        }
    }

    /// Applied to the latest file contents.
    func setRoutingEnabled(_ enabled: Bool) {
        do {
            try store.update { $0.routingEnabled = enabled }
            actionError = nil
        } catch {
            switch error {
            case .store(.readOnly):
                actionError = "Can't save: the configuration file is read-only until it is fixed"
            case let .store(.writeFailed(message)):
                actionError = "Can't save: \(message)"
            }
        }
        applyStoreState()
    }

    func openConfigurationFile() {
        let url = store.fileURL
        if !NSWorkspace.shared.open(url) {
            // No app claims .json: fall back to TextEdit.
            if let textEdit = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.TextEdit") {
                NSWorkspace.shared.open(
                    [url], withApplicationAt: textEdit, configuration: NSWorkspace.OpenConfiguration(),
                    completionHandler: nil)
            }
        }
    }

    // MARK: - Browsers

    func refreshBrowsers() {
        browsers = registry.discoverBrowsers()
    }

    /// Display name for any installed app, or the bundle ID itself if it isn't installed.
    func name(forBundleIdentifier id: String) -> String {
        registry.displayName(forBundleIdentifier: id) ?? id
    }

    func isInstalled(_ id: String) -> Bool {
        registry.isInstalled(bundleIdentifier: id)
    }

    func refreshDefaultBrowser() {
        let handler = defaultHandler(forScheme: "https")
        defaultBrowser = DefaultBrowserStatus(isRouter: handler.isRouter, name: handler.name)
        defaultBrowserSubject.send()
    }

    // MARK: - DefaultBrowserControlling

    var isRouterDefault: Bool { defaultBrowser.isRouter }
    var currentDefaultName: String { defaultBrowser.name }
    var defaultBrowserChanges: AnyPublisher<Void, Never> { defaultBrowserSubject.eraseToAnyPublisher() }
    func refresh() { refreshDefaultBrowser() }
    func makeRouterDefault() { makeDefaultBrowser() }

    /// Asks macOS to make this app the default browser; macOS shows its own confirmation.
    func makeDefaultBrowser() {
        let appURL = Bundle.main.bundleURL
        Task { @MainActor in
            do {
                NSApp.activate(ignoringOtherApps: true)
                try await NSWorkspace.shared.setDefaultApplication(at: appURL, toOpenURLsWithScheme: "http")
                actionError = nil
            } catch {
                logger.notice("Default browser change not completed: \(error.localizedDescription, privacy: .public)")
            }
            refreshDefaultBrowser()
        }
    }

    func copyToPasteboard(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
