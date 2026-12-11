import AppKit
import ApplicationDetector
import BrowserSupport
import RouterCore
import SettingsSupport
import URLRouting

enum AppIdentity {
    /// Hard-coded rather than read from `Bundle.main` so loop protection also holds when the
    /// binary runs outside its bundle (debug runs). Must match Resources/Info.plist.
    static let bundleIdentifier = "com.peakercope.BrowserRouter"
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let state: AppState
    let settingsModel: SettingsModel
    let diagnosticsModel: DiagnosticsModel
    private let eventHandler: AppleEventHandler
    /// `nil` outside an app bundle; failures then always use the alert.
    private let notificationAdapter: UserNotificationCenterAdapter?
    private let notificationPrompt: NotificationFailurePrompt

    override init() {
        let registry = BrowserRegistry(ownBundleIdentifier: AppIdentity.bundleIdentifier)
        let state = AppState(
            store: ConfigurationStore(fileURL: ConfigurationStore.defaultFileURL()),
            registry: registry)
        // Notification or alert, chosen per failure.
        let adapter = UserNotificationCenterAdapter.makeIfAvailable()
        let center: any UserNotificationCenter & NotificationPermissionProviding =
            adapter ?? UnavailableNotificationCenter()
        let alert = FailurePrompt()
        // Real routing and the rule tester share one engine, so they can't disagree.
        let engine = RoutingEngine(routerBundleIdentifier: AppIdentity.bundleIdentifier)
        // The rule sheet and the rule tester share one scan of installed apps.
        let applications = ApplicationList(scanner: ApplicationScanner(ownBundleIdentifier: AppIdentity.bundleIdentifier))
        let notificationPrompt = NotificationFailurePrompt(center: center, alert: alert)
        adapter?.onResponse = { [weak notificationPrompt] response, id in
            notificationPrompt?.handle(response, forID: id)
        }
        let service = URLHandlerService(
            resolver: AppleEventSourceResolver(
                inspector: LiveProcessInspector(), ownPID: ProcessInfo.processInfo.processIdentifier),
            engine: engine,
            browsers: registry,
            launcher: BrowserLauncher(ownBundleIdentifier: AppIdentity.bundleIdentifier),
            configuration: state,
            prompter: FailurePromptSelector(
                configuration: state, center: center, notification: notificationPrompt, alert: alert),
            pasteboard: SystemPasteboard(),
            recorder: state,
            observer: state)
        self.state = state
        self.notificationAdapter = adapter
        self.notificationPrompt = notificationPrompt
        self.settingsModel = SettingsModel(
            editor: state,
            defaultBrowser: state,
            loginItem: LoginItemController(),
            notifications: center,
            registry: registry,
            applications: applications,
            routerBundleIdentifier: AppIdentity.bundleIdentifier)
        self.diagnosticsModel = DiagnosticsModel(
            diagnostics: state, editor: state, defaultBrowser: state, notifications: center)
        // No recorder, observer, logger or pasteboard: the tested URL goes nowhere.
        self.diagnosticsModel.ruleTester = RuleTesterModel(
            editor: state, registry: registry, applications: applications, engine: engine)
        let eventHandler = AppleEventHandler(service: service)
        state.eventHandler = eventHandler
        self.eventHandler = eventHandler
        super.init()
    }

    /// Installed before launch finishes so the GURL event that cold-launched the app is delivered
    /// to us instead of AppKit/SwiftUI's default handler.
    /// The notification delegate is set here too, so a response that relaunched the app is
    /// delivered (and ignored as unknown); stale notifications are removed.
    func applicationWillFinishLaunching(_ notification: Notification) {
        eventHandler.install()
        notificationAdapter?.activate()
    }

    /// Pending choices become Cancel (recorded as cancelled); their notifications are removed.
    func applicationWillTerminate(_ notification: Notification) {
        notificationPrompt.cancelAll()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        state.start()
        #if DEBUG
        runLauncherSmokeTestIfRequested()
        #endif
    }

    /// Local HTML files (odoc), including several at once.
    func application(_ application: NSApplication, open urls: [URL]) {
        eventHandler.handleOpenDocuments(urls)
    }

    #if DEBUG
    /// Debug-only headless launcher check: `BrowserRouter --open-in <bundle-id> <url>`
    /// opens the URL through BrowserLauncher, prints the result, and quits.
    private func runLauncherSmokeTestIfRequested() {
        let args = CommandLine.arguments
        guard let flag = args.firstIndex(of: "--open-in"), args.count > flag + 2 else { return }
        let browser = args[flag + 1]
        let raw = args[flag + 2]
        Task { @MainActor in
            switch IncomingURL.validateWebURL(raw) {
            case let .failure(error):
                print("LAUNCH-TEST invalid url: \(error.redactedDescription)")
            case let .success(url):
                do throws(BrowserLaunchError) {
                    try await BrowserLauncher(ownBundleIdentifier: AppIdentity.bundleIdentifier)
                        .open([url], inBrowser: browser)
                    print("LAUNCH-TEST ok browser=\(browser) url=\(url.absoluteString)")
                } catch {
                    print("LAUNCH-TEST error browser=\(browser): \(error)")
                }
            }
            fflush(stdout)
            NSApp.terminate(nil)
        }
    }
    #endif
}

