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

/// State and validation for one Add/Edit Rule sheet.
@MainActor
public final class RuleEditorModel: ObservableObject, Identifiable {
    public enum Mode: Equatable, Sendable {
        case add
        case edit(RoutingRule.ID)
    }

    @Published public private(set) var mode: Mode
    @Published public private(set) var apps: [InstalledApplication] = []
    @Published public private(set) var isScanning = false
    @Published public var searchText = ""
    /// The rule's source, from the list, Choose… or Enter Bundle ID….
    @Published public private(set) var sourceBundleIdentifier = "" { didSet { notice = nil } }
    /// Text of the Enter Bundle ID… field.
    @Published public var manualBundleID = ""
    /// Whether the Enter Bundle ID… field is shown (view state lives here).
    @Published public var isEnteringBundleID = false
    @Published public var target = "" { didSet { notice = nil } }
    @Published public private(set) var browsers: [Browser]
    /// A failure from Choose…/Other… or from saving; cleared by the next change.
    @Published private var notice: String?

    private let editor: any ConfigurationEditing
    private let registry: BrowserRegistry
    private let applications: ApplicationList
    private let routerBundleIdentifier: String
    private var isEnabled = true
    private var subscriptions: Set<AnyCancellable> = []

    public init(
        mode: Mode,
        editor: any ConfigurationEditing,
        registry: BrowserRegistry,
        applications: ApplicationList,
        routerBundleIdentifier: String,
        prefilledSourceBundleIdentifier: String = ""
    ) {
        self.mode = mode
        self.editor = editor
        self.registry = registry
        self.applications = applications
        self.routerBundleIdentifier = routerBundleIdentifier
        browsers = registry.discoverBrowsers()
        switch mode {
        case .add: sourceBundleIdentifier = prefilledSourceBundleIdentifier  // a Recent shortcut's app
        case let .edit(id): prefill(id)
        }
        // Validation depends on the live configuration (duplicates, read-only).
        editor.configurationPublisher
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &subscriptions)
    }

    // MARK: - Presentation

    public var title: String { mode == .add ? "Add Rule" : "Edit Rule" }
    public var saveButtonTitle: String { mode == .add ? "Add Rule" : "Save" }

    public var filteredApps: [InstalledApplication] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return apps }
        return apps.filter {
            $0.name.localizedCaseInsensitiveContains(query) || $0.bundleIdentifier.localizedCaseInsensitiveContains(query)
        }
    }

    /// The list selection: the app whose bundle ID is the current source, if listed.
    public var selectedSource: InstalledApplication.ID? {
        get {
            guard !sourceBundleIdentifier.isEmpty else { return nil }
            return apps.first { $0.id == sourceBundleIdentifier.lowercased() }?.id
        }
        set {
            guard let newValue, let app = apps.first(where: { $0.id == newValue }) else { return }
            sourceBundleIdentifier = app.bundleIdentifier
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

    /// Shown under the form. `nil` while the source or target simply hasn't been chosen yet.
    public var validationMessage: String? {
        if let notice { return notice }
        switch draftError {
        case nil, .emptySource?, .emptyTarget?: return nil
        case .duplicateSource?: return "A rule for \(sourceDisplayName) already exists"
        case let error?: return error.userMessage
        }
    }

    /// Set when the source already has a rule: the sheet offers Edit Existing.
    public var duplicateRuleID: RoutingRule.ID? {
        if case let .duplicateSource(existing)? = draftError { return existing }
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
        sourceBundleIdentifier = manualBundleID.trimmingCharacters(in: .whitespacesAndNewlines)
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
        sourceBundleIdentifier = id
    }

    /// Other… in the target picker.
    public func chooseTarget(applicationAt url: URL) {
        guard let id = registry.catalog.bundleInfo(at: url)?.bundleIdentifier else {
            notice = "“\(url.deletingPathExtension().lastPathComponent)” has no bundle identifier"
            return
        }
        target = id
    }

    /// Switches the sheet to editing the rule that already exists for this source.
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
        do {
            try editor.update { config throws(RuleEditError) in
                switch mode {
                case .add: try config.addRule(draft, routerBundleIdentifier: router)
                case let .edit(id): try config.updateRule(id, with: draft, routerBundleIdentifier: router)
                }
            }
            return true
        } catch {
            notice = error.userMessage
            return false
        }
    }

    // MARK: - Private

    private var draft: RuleDraft {
        RuleDraft(sourceBundleIdentifier: sourceBundleIdentifier, targetBrowserIdentifier: target, isEnabled: isEnabled)
    }

    /// Dry run of the edit against the live configuration.
    private var draftError: RuleEditError? {
        var copy = editor.configuration
        do {
            switch mode {
            case .add: try copy.addRule(draft, routerBundleIdentifier: routerBundleIdentifier)
            case let .edit(id): try copy.updateRule(id, with: draft, routerBundleIdentifier: routerBundleIdentifier)
            }
            return nil
        } catch {
            return error
        }
    }

    private func prefill(_ id: RoutingRule.ID) {
        guard let rule = editor.configuration.rules.first(where: { $0.id == id }) else { return }
        sourceBundleIdentifier = rule.sourceBundleIdentifier
        target = rule.targetBrowserIdentifier
        isEnabled = rule.isEnabled
    }

    private func sorted(_ apps: [InstalledApplication]) -> [InstalledApplication] {
        apps.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}
