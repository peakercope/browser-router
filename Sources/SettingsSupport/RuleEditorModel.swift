import BrowserSupport
import Combine
import Foundation
import RouterCore

/// The installed-app list for the source picker: scanned the first time a sheet needs it, then
/// cached until the Rules tab's Refresh.
@MainActor
public final class ApplicationList {
    private let scanner: any ApplicationScanning
    private var cached: [InstalledApplication]?

    public init(scanner: any ApplicationScanning) {
        self.scanner = scanner
    }

    public func load() async -> [InstalledApplication] {
        if let cached { return cached }
        let scanned = await scanner.scan()
        cached = scanned
        return scanned
    }

    public func invalidate() {
        cached = nil
    }
}

/// State and validation for one Add/Edit Rule sheet: From (Any app or an app), Links to (Any
/// website or a site) and Open it in.
@MainActor
public final class RuleEditorModel: ObservableObject, Identifiable {
    public enum Mode: Equatable, Sendable {
        case add
        case edit(Rule.ID)
    }

    @Published public private(set) var mode: Mode
    @Published public private(set) var apps: [InstalledApplication] = []
    @Published public private(set) var isScanning = false
    @Published public var searchText = ""
    /// From is Any app. Choosing an app sets it to `false`.
    @Published public var isAnyApp = false { didSet { notice = nil } }
    /// The rule's app when From isn't Any app: from the list, Choose… or Enter Bundle ID….
    @Published public private(set) var sourceBundleIdentifier = "" { didSet { notice = nil } }
    /// Links to is Any website; otherwise the rule's site is `site`.
    @Published public var isAnyWebsite = true { didSet { notice = nil } }
    /// The site field, as typed.
    @Published public var site = "" { didSet { notice = nil } }
    /// Text of the Enter Bundle ID… field.
    @Published public var manualBundleID = ""
    /// Whether the Enter Bundle ID… field is shown (view state lives here).
    @Published public var isEnteringBundleID = false
    @Published public var target = "" { didSet { notice = nil } }
    @Published public private(set) var browsers: [Browser]
    /// A failure from Choose…/Other… or from saving; cleared by the next change.
    @Published private var notice: String?
    /// The rule that Add or Save wrote; `nil` until then.
    public private(set) var savedRuleID: Rule.ID?

    private let editor: any ConfigurationEditing
    private let registry: BrowserRegistry
    private let applications: ApplicationList
    private let routerBundleIdentifier: String
    private var isEnabled = true
    private var subscriptions: Set<AnyCancellable> = []

    /// In add mode, a prefilled app, site or both (a Recent shortcut): an app alone links to Any
    /// website, a site alone is for Any app. With neither, no app is chosen yet and Links to is Any
    /// website.
    public init(
        mode: Mode,
        editor: any ConfigurationEditing,
        registry: BrowserRegistry,
        applications: ApplicationList,
        routerBundleIdentifier: String,
        prefilledSourceBundleIdentifier: String = "",
        prefilledSite: String = ""
    ) {
        self.mode = mode
        self.editor = editor
        self.registry = registry
        self.applications = applications
        self.routerBundleIdentifier = routerBundleIdentifier
        browsers = registry.discoverBrowsers()
        switch mode {
        case .add:
            sourceBundleIdentifier = prefilledSourceBundleIdentifier
            isAnyApp = prefilledSourceBundleIdentifier.isEmpty && !prefilledSite.isEmpty
            site = prefilledSite
            isAnyWebsite = prefilledSite.isEmpty
        case let .edit(id):
            prefill(id)
        }
        // Validation depends on the live configuration (duplicates, read-only).
        editor.configurationPublisher
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &subscriptions)
    }

    // MARK: - Presentation

    public var title: String { mode == .add ? "Add Rule" : "Edit Rule" }
    public var saveButtonTitle: String { mode == .add ? "Add" : "Save" }

    public var filteredApps: [InstalledApplication] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return apps }
        return apps.filter {
            $0.name.localizedCaseInsensitiveContains(query) || $0.bundleIdentifier.localizedCaseInsensitiveContains(query)
        }
    }

    /// The list selection: the app whose bundle ID is the current source, if listed; `nil` for Any app.
    public var selectedSource: InstalledApplication.ID? {
        get {
            guard !isAnyApp, !sourceBundleIdentifier.isEmpty else { return nil }
            return apps.first { $0.id == sourceBundleIdentifier.lowercased() }?.id
        }
        set {
            guard let newValue, let app = apps.first(where: { $0.id == newValue }) else { return }
            chooseApp(app.bundleIdentifier)
        }
    }

    public var sourceDisplayName: String {
        apps.first { $0.id == sourceBundleIdentifier.lowercased() }?.name
            ?? registry.displayName(forBundleIdentifier: sourceBundleIdentifier)
            ?? sourceBundleIdentifier
    }

    public var targetOptions: [BrowserChoice] {
        BrowserChoices.options(
            browsers: browsers, current: target, catalog: registry.catalog, routerBundleIdentifier: routerBundleIdentifier)
    }

    /// Shown under the form. `nil` while the app, site or target simply hasn't been given yet, and
    /// after a successful save (the sheet is closing; the saved rule is not a duplicate of itself).
    public var validationMessage: String? {
        if let notice { return notice }
        guard savedRuleID == nil else { return nil }
        switch draftError {
        case nil, .emptySource?, .emptyDomain?, .emptyTarget?:
            return nil
        case let .duplicateRule(existing)?:
            // Today's texts for a rule with only an app or only a site.
            switch (isAnyApp, isAnyWebsite) {
            case (false, true): return "A rule for \(sourceDisplayName) already exists"
            case (true, false): return RuleEditError.duplicateDomain(existing: existing).userMessage
            default: return RuleEditError.duplicateRule(existing: existing).userMessage
            }
        case let error?:
            return error.userMessage
        }
    }

    /// Set when the same app and site already have a rule: the sheet offers Edit Existing.
    public var duplicateRuleID: Rule.ID? {
        guard savedRuleID == nil else { return nil }
        if case let .duplicateRule(existing)? = draftError { return existing }
        return nil
    }

    public var canSave: Bool {
        editor.isConfigurationWritable && draftError == nil
    }

    // MARK: - Intents

    /// Scans (or reuses the cached scan) off the main actor.
    public func loadApplications() async {
        isScanning = true
        let scanned = await applications.load()
        let chosen = apps.filter { app in !scanned.contains { $0.id == app.id } }
        apps = sorted(scanned + chosen)
        isScanning = false
    }

    public func applyManualBundleID() {
        chooseApp(manualBundleID.trimmingCharacters(in: .whitespacesAndNewlines))
        isEnteringBundleID = false
    }

    /// Choose… (`NSOpenPanel` result). The app is added to the list so it shows as selected.
    public func chooseSource(applicationAt url: URL) {
        guard let info = registry.catalog.bundleInfo(at: url), let id = info.bundleIdentifier else {
            notice = "“\(url.deletingPathExtension().lastPathComponent)” has no bundle identifier"
            return
        }
        if !apps.contains(where: { $0.id == id.lowercased() }) {
            apps = sorted(apps + [InstalledApplication(bundleIdentifier: id, name: info.name, url: url, isRunning: false)])
        }
        chooseApp(id)
    }

    /// Other… in the target picker.
    public func chooseTarget(applicationAt url: URL) {
        guard let id = registry.catalog.bundleInfo(at: url)?.bundleIdentifier else {
            notice = "“\(url.deletingPathExtension().lastPathComponent)” has no bundle identifier"
            return
        }
        target = id
    }

    /// Switches the sheet to editing the rule that already exists for this app and site.
    public func editExisting() {
        guard let id = duplicateRuleID else { return }
        mode = .edit(id)
        prefill(id)
    }

    /// Returns `true` when saved (the sheet should close).
    public func save() -> Bool {
        guard editor.isConfigurationWritable else {
            notice = SettingsEditError.store(.readOnly).userMessage
            return false
        }
        guard draftError == nil else { return false }
        let draft = self.draft
        let router = routerBundleIdentifier
        let mode = self.mode
        var saved: Rule.ID?
        do {
            try editor.update { config throws(RuleEditError) in
                saved = try Self.apply(draft, mode: mode, to: &config, routerBundleIdentifier: router)
            }
            savedRuleID = saved
            return true
        } catch {
            notice = error.userMessage
            return false
        }
    }

    // MARK: - Private

    private var draft: RoutingRuleDraft {
        RoutingRuleDraft(
            sourceBundleIdentifier: isAnyApp ? nil : sourceBundleIdentifier, domain: isAnyWebsite ? nil : site,
            targetBrowserIdentifier: target, isEnabled: isEnabled)
    }

    /// The id of the rule added or updated.
    @discardableResult
    private static func apply(
        _ draft: RoutingRuleDraft, mode: Mode, to config: inout AppConfiguration, routerBundleIdentifier: String
    ) throws(RuleEditError) -> Rule.ID {
        switch mode {
        case .add:
            return try config.addRoutingRule(draft, routerBundleIdentifier: routerBundleIdentifier)
        case let .edit(id):
            try config.updateRoutingRule(id, with: draft, routerBundleIdentifier: routerBundleIdentifier)
            return id
        }
    }

    /// Dry run of the edit against the live configuration.
    private var draftError: RuleEditError? {
        var copy = editor.configuration
        do {
            try Self.apply(draft, mode: mode, to: &copy, routerBundleIdentifier: routerBundleIdentifier)
            return nil
        } catch {
            return error
        }
    }

    private func chooseApp(_ id: String) {
        sourceBundleIdentifier = id
        isAnyApp = false
    }

    private func prefill(_ id: Rule.ID) {
        guard let rule = editor.configuration.routingRules.first(where: { $0.id == id }) else { return }
        isAnyApp = rule.sourceBundleIdentifier == nil
        sourceBundleIdentifier = rule.sourceBundleIdentifier ?? ""
        isAnyWebsite = rule.domain == nil
        site = rule.domain ?? ""
        target = rule.targetBrowserIdentifier
        isEnabled = rule.isEnabled
    }

    private func sorted(_ apps: [InstalledApplication]) -> [InstalledApplication] {
        apps.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}
