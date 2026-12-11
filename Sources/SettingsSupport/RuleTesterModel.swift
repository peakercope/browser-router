import BrowserSupport
import Combine
import Foundation
import RouterCore

/// What the rule tester shows for the current inputs.
public enum RuleTestResult: Equatable, Sendable {
    /// `IncomingURLError.redactedDescription`: reveals at most the scheme.
    case invalidURL(message: String)
    /// `browser`: the browser that would open the link, or that it isn't installed and the user would be asked.
    /// `note`: set when a domain rule wins over the chosen app's own rule.
    case decided(browser: String, reason: String, note: String?)
}

/// Settings → Diagnostics → Test Rules…: which browser a link would open in, and why.
///
/// Uses the saved configuration, the same validation and the same engine as real routing, with a
/// simulated high-confidence match for the chosen app. It doesn't test source detection.
///
/// Privacy: the URL lives only in `urlText` and is cleared by `dismiss()`. This model has no
/// recorder, observer, logger or pasteboard, so the URL can't reach them.
@MainActor
public final class RuleTesterModel: ObservableObject {
    /// `nil` is **Unknown sender**; otherwise an `InstalledApplication.ID` from `apps`.
    @Published public var selectedApplication: InstalledApplication.ID?
    @Published public var urlText = ""
    @Published public private(set) var apps: [InstalledApplication] = []
    @Published public private(set) var isScanning = false

    private let editor: any ConfigurationEditing
    private let registry: BrowserRegistry
    private let applications: ApplicationList
    private let engine: RoutingEngine
    private var subscriptions: Set<AnyCancellable> = []

    public init(
        editor: any ConfigurationEditing,
        registry: BrowserRegistry,
        applications: ApplicationList,
        engine: RoutingEngine
    ) {
        self.editor = editor
        self.registry = registry
        self.applications = applications
        self.engine = engine
        // The result depends on the saved configuration.
        editor.configurationPublisher
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &subscriptions)
    }

    /// Scans (or reuses the cached scan of) installed apps.
    public func loadApplications() async {
        isScanning = true
        let scanned = await applications.load()
        apps = scanned.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        isScanning = false
    }

    /// When the sheet closes: the URL is not kept.
    public func dismiss() {
        urlText = ""
    }

    /// `nil` while the URL field is empty.
    public var result: RuleTestResult? {
        let text = urlText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        let url: URL
        switch IncomingURL.validateWebURL(text) {
        case let .success(valid): url = valid
        case let .failure(error): return .invalidURL(message: error.redactedDescription)
        }

        let configuration = editor.configuration
        let app = apps.first { $0.id == selectedApplication }
        let resolution = Self.simulatedResolution(for: app)
        let decision = engine.decide(resolution: resolution, urls: [url], configuration: configuration, availability: registry)
        return .decided(
            browser: browserText(decision.outcome),
            reason: reasonText(decision.reason, app: app, configuration: configuration),
            note: appRuleNote(decision, app: app, resolution: resolution, url: url, configuration: configuration))
    }

    // MARK: - Private

    /// As if the chosen app itself had sent the link (A8).
    private static func simulatedResolution(for app: InstalledApplication?) -> SourceResolution {
        guard let app else { return .unknown(reason: "unknown sender") }
        return .identified(
            SourceApplication(bundleIdentifier: app.bundleIdentifier, name: app.name, bundlePath: app.url.path, matchedPID: 0),
            method: .senderIsApplication, confidence: .high)
    }

    private func browserText(_ outcome: RoutingDecision.Outcome) -> String {
        switch outcome {
        case let .open(id):
            return name(id)
        case let .browserUnavailable(intended, alternative?):
            return "\(name(intended)) is not installed. You would be asked whether to open the link in \(name(alternative))."
        case let .browserUnavailable(intended, nil):
            return "\(name(intended)) is not installed. You would be asked what to do; no other browser is available."
        }
    }

    private func reasonText(
        _ reason: RoutingDecision.Reason, app: InstalledApplication?, configuration: AppConfiguration
    ) -> String {
        switch reason {
        case let .domainRuleMatched(ruleID):
            let domain = configuration.domainRules.first { $0.id == ruleID }?.domain ?? "?"
            return "Domain rule \(domain)"
        case .ruleMatched:
            return "App rule for \(app?.name ?? "?")"
        case .noMatchingRule:
            return "No rule for \(app?.name ?? "?"): fallback browser"
        case .sourceUnknown:
            return "Unknown sender: fallback browser"
        case .routingDisabled:
            return "Routing is off: fallback browser"
        case .sourceAmbiguous, .ancestorMatchingDisabled, .lowConfidence:
            // Not reachable with a simulated high-confidence match; shown as real routing logs it.
            return reason.summary
        }
    }

    /// Asks the same engine what would happen without domain rules.
    private func appRuleNote(
        _ decision: RoutingDecision, app: InstalledApplication?, resolution: SourceResolution, url: URL,
        configuration: AppConfiguration
    ) -> String? {
        guard case .domainRuleMatched = decision.reason, let app else { return nil }
        var withoutDomainRules = configuration
        withoutDomainRules.domainRules = []
        let appOnly = engine.decide(
            resolution: resolution, urls: [url], configuration: withoutDomainRules, availability: registry)
        guard case .ruleMatched = appOnly.reason else { return nil }
        return "The app rule for \(app.name) was not used because a domain rule matched"
    }

    private func name(_ bundleIdentifier: String) -> String {
        registry.displayName(forBundleIdentifier: bundleIdentifier) ?? bundleIdentifier
    }
}
