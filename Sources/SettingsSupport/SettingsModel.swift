import BrowserSupport
import Combine
import Foundation
import RouterCore

public enum SettingsTab: Hashable, Sendable {
    case general, rules, diagnostics
}

/// One row of the Rules table: a rule, or the fallback row at the end.
public struct RuleRow: Identifiable, Equatable, Sendable {
    public let id: Rule.ID
    /// From: the app's name, or `nil` for Any app.
    public let sourceName: String?
    /// `nil` for Any app.
    public let sourceBundleIdentifier: String?
    public let sourceApplicationURL: URL?
    /// Links to: the site as stored in the configuration file, or `nil` for Any website.
    public let site: String?
    public let targetBundleIdentifier: String
    public let targetOptions: [BrowserChoice]
    public let isEnabled: Bool
    public let isSourceInstalled: Bool
    public let isTargetInstalled: Bool
    /// The fallback row: Any app · Any website, the same setting as General's fallback browser.
    /// It can't be selected, turned off, edited in the sheet or deleted.
    public let isFallback: Bool
    /// ⚠ help text: configuration warnings and installation checks; `nil` when all is well.
    public let warning: String?
}

/// Backs both Settings tabs. Views bind to its published state and call its intents; they
/// never mutate configuration directly.
@MainActor
public final class SettingsModel: ObservableObject {
    @Published public var selectedTab: SettingsTab = .general
    /// The id of the fallback row; never a rule's id.
    public static let fallbackRowID = UUID(uuidString: "00000000-0000-0000-0000-000000000000")!

    /// The Rules table selection (kept here because `@State` is unavailable). Never the fallback row.
    @Published public var selectedRuleIDs: Set<Rule.ID> = [] {
        // Only when needed: setting a `@Published` property in its own `didSet` calls it again.
        didSet { if selectedRuleIDs.contains(Self.fallbackRowID) { selectedRuleIDs.remove(Self.fallbackRowID) } }
    }
    /// The Add/Edit sheet, when shown.
    @Published public var ruleEditor: RuleEditorModel?

    @Published public private(set) var configuration: AppConfiguration
    /// The rules in check order (`RuleOrder`), without the fallback row.
    @Published public private(set) var rows: [RuleRow] = []
    /// The last row of the table.
    @Published public private(set) var fallbackRow: RuleRow
    @Published public private(set) var fallbackOptions: [BrowserChoice] = []
    @Published public private(set) var isEditable: Bool
    @Published public private(set) var banner: String?
    @Published public private(set) var lastError: String?

    @Published public private(set) var isRouterDefault: Bool
    @Published public private(set) var currentDefaultName: String

    @Published public private(set) var loginItem: LoginItemStatus
    @Published public private(set) var loginItemError: String?

    /// `nil` until the first check finishes.
    @Published public private(set) var notificationPermission: NotificationPermission?

    private let editor: any ConfigurationEditing
    private let defaultBrowser: any DefaultBrowserControlling
    private let loginItemController: any LoginItemControlling
    private let notifications: any NotificationPermissionProviding
    private let registry: BrowserRegistry
    private let applications: ApplicationList
    private let routerBundleIdentifier: String
    private var browsers: [Browser] = []
    private var subscriptions: Set<AnyCancellable> = []

    public init(
        editor: any ConfigurationEditing,
        defaultBrowser: any DefaultBrowserControlling,
        loginItem: any LoginItemControlling,
        notifications: any NotificationPermissionProviding,
        registry: BrowserRegistry,
        applications: ApplicationList,
        routerBundleIdentifier: String
    ) {
        self.editor = editor
        self.defaultBrowser = defaultBrowser
        self.loginItemController = loginItem
        self.notifications = notifications
        self.registry = registry
        self.applications = applications
        self.routerBundleIdentifier = routerBundleIdentifier
        configuration = editor.configuration
        isEditable = editor.isConfigurationWritable
        fallbackRow = Self.placeholderFallbackRow
        isRouterDefault = defaultBrowser.isRouterDefault
        currentDefaultName = defaultBrowser.currentDefaultName
        self.loginItem = loginItem.status()
        browsers = registry.discoverBrowsers()
        applyEditorState()

        editor.configurationPublisher
            .sink { [weak self] _ in self?.applyEditorState() }
            .store(in: &subscriptions)
        defaultBrowser.defaultBrowserChanges
            .sink { [weak self] in self?.applyDefaultBrowserState() }
            .store(in: &subscriptions)
    }

    // MARK: - Derived state

    public var fallbackName: String {
        fallbackOptions.first { same($0.bundleIdentifier, configuration.fallbackBrowserIdentifier) }?.title
            ?? configuration.fallbackBrowserIdentifier
    }

    /// The toggle shows on while macOS waits for approval.
    public var isLaunchAtLoginOn: Bool {
        loginItem == .enabled || loginItem == .requiresApproval
    }

    public var canChangeLaunchAtLogin: Bool {
        if case .unavailable = loginItem { return false }
        return true
    }

    public var loginItemNote: String? {
        switch loginItem {
        case .enabled, .disabled: nil
        case .requiresApproval: "Approve in System Settings → General → Login Items"
        case let .unavailable(reason): reason
        }
    }

    /// The permission state next to the notifications toggle.
    public var notificationPermissionText: String? {
        notificationPermission?.displayText
    }

    // MARK: - General intents

    public func setRoutingEnabled(_ enabled: Bool) {
        perform { config in config.routingEnabled = enabled }
    }

    public func setFallback(_ bundleIdentifier: String) {
        let router = routerBundleIdentifier
        perform { config throws(RuleEditError) in try config.setFallbackBrowser(bundleIdentifier, routerBundleIdentifier: router) }
    }

    /// Other… in the fallback picker.
    public func setFallback(applicationAt url: URL) {
        guard let id = bundleIdentifier(ofApplicationAt: url) else { return }
        setFallback(id)
    }

    public func setMatchAncestors(_ enabled: Bool) {
        perform { config in config.matchAncestorApplications = enabled }
    }

    public func makeDefault() {
        defaultBrowser.makeRouterDefault()
    }

    public func setLaunchAtLogin(_ enabled: Bool) {
        refreshLoginItem()
        guard canChangeLaunchAtLogin else { return }
        do {
            try loginItemController.setEnabled(enabled)
            loginItemError = nil
        } catch {
            loginItemError = error.localizedDescription
        }
        refreshLoginItem()  // snap back to what macOS reports
    }

    public func openLoginItemsSettings() {
        loginItemController.openSystemSettings()
    }

    /// Read per failure, so the change applies to the next failure.
    public func setShowNotificationsOnRoutingErrors(_ enabled: Bool) {
        perform { config in config.showNotificationsOnRoutingErrors = enabled }
    }

    /// Allow Notifications…: shows the macOS prompt, then the answer.
    public func allowNotifications() async {
        _ = await notifications.requestPermission()
        await refreshNotificationPermission()
    }

    /// Open Notification Settings… (shown when denied).
    public func openNotificationSettings() {
        notifications.openNotificationSettings()
    }

    /// Reads the permission without ever requesting it.
    public func refreshNotificationPermission() async {
        notificationPermission = await notifications.permission()
    }

    /// When the window appears or the app becomes active.
    public func refreshOnAppear() {
        defaultBrowser.refresh()
        applyDefaultBrowserState()
        refreshLoginItem()
        browsers = registry.discoverBrowsers()
        applyEditorState()
        // The permission can change in System Settings while the window is closed.
        Task { await refreshNotificationPermission() }
    }

    // MARK: - Rules intents

    /// The fallback row can't be turned off: no change.
    public func setRuleEnabled(_ id: Rule.ID, _ enabled: Bool) {
        guard id != Self.fallbackRowID else { return }
        perform { config throws(RuleEditError) in try config.setRoutingRuleEnabled(id, enabled) }
    }

    /// Inline target picker. App, site and enabled state are kept. The fallback row sets the
    /// fallback browser, as General does.
    public func setRuleTarget(_ id: Rule.ID, _ target: String) {
        guard id != Self.fallbackRowID else { return setFallback(target) }
        let router = routerBundleIdentifier
        perform { config throws(RuleEditError) in
            guard let rule = config.routingRules.first(where: { $0.id == id }) else { throw .ruleNotFound(id) }
            try config.updateRoutingRule(id, with: RoutingRuleDraft(
                sourceBundleIdentifier: rule.sourceBundleIdentifier, domain: rule.domain,
                targetBrowserIdentifier: target, isEnabled: rule.isEnabled), routerBundleIdentifier: router)
        }
    }

    /// Other… in a rule's target picker.
    public func setRuleTarget(_ id: Rule.ID, applicationAt url: URL) {
        guard let target = bundleIdentifier(ofApplicationAt: url) else { return }
        setRuleTarget(id, target)
    }

    /// The fallback row is never deleted.
    public func deleteRules(_ ids: Set<Rule.ID>) {
        let ids = ids.subtracting([Self.fallbackRowID])
        guard !ids.isEmpty, perform({ config in config.removeRoutingRules(ids) }) else { return }
        selectedRuleIDs.subtract(ids)
    }

    /// The Rules tab's Refresh: rediscover browsers and rescan apps next time the sheet opens.
    public func refreshBrowsers() {
        browsers = registry.discoverBrowsers()
        applications.invalidate()
        applyEditorState()
    }

    public func addRule() {
        presentRuleEditor(.add)
    }

    /// The fallback row isn't edited in the sheet.
    public func editRule(_ id: Rule.ID) {
        guard id != Self.fallbackRowID else { return }
        presentRuleEditor(.edit(id))
    }

    /// Closes the sheet. After Add or Save, the rule is selected.
    public func dismissRuleEditor() {
        if let saved = ruleEditor?.savedRuleID { selectedRuleIDs = [saved] }
        ruleEditor = nil
    }

    // MARK: - Menu deep links

    /// Edit Rules….
    public func showRules() {
        selectedTab = .rules
    }

    /// Clicking a rule in the menu's Rules submenu: Rules tab with that rule selected.
    public func showRule(_ id: Rule.ID) {
        selectedTab = .rules
        selectedRuleIDs = [id]
    }

    /// A Recent entry's New/Edit Rule item: Rules tab with that sheet, prefilled and not saved.
    /// Read-only: only the tab, as for "No rules — Add Rule…".
    public func openRecentShortcut(_ action: RecentRuleShortcut.Action) {
        selectedTab = .rules
        ruleEditor = nil
        guard isEditable else { return }
        switch action {
        case let .newAppRule(source): presentRuleEditor(.add, prefilledSource: source)
        case let .editAppRule(id): presentRuleEditor(.edit(id))
        case let .newDomainRule(domain): presentRuleEditor(.add, prefilledSite: domain)
        case let .editDomainRule(id): presentRuleEditor(.edit(id))
        case let .newAppAndDomainRule(source, domain): presentRuleEditor(.add, prefilledSource: source, prefilledSite: domain)
        case let .editAppAndDomainRule(id): presentRuleEditor(.edit(id))
        }
    }

    /// "No rules — Add Rule…": Rules tab with the Add sheet, unless the file is read-only.
    public func showAddRule() {
        selectedTab = .rules
        if isEditable { addRule() }
    }

    // MARK: - Private

    private func presentRuleEditor(_ mode: RuleEditorModel.Mode, prefilledSource: String = "", prefilledSite: String = "") {
        ruleEditor = RuleEditorModel(
            mode: mode, editor: editor, registry: registry, applications: applications,
            routerBundleIdentifier: routerBundleIdentifier, prefilledSourceBundleIdentifier: prefilledSource,
            prefilledSite: prefilledSite)
    }

    /// Runs a mutation through the editor. Read-only: no-op with a message.
    @discardableResult
    private func perform(_ mutation: (inout AppConfiguration) throws(RuleEditError) -> Void) -> Bool {
        guard isEditable else {
            lastError = SettingsEditError.store(.readOnly).userMessage
            return false
        }
        do {
            try editor.update(mutation)
            lastError = nil
            return true
        } catch {
            lastError = error.userMessage
            return false
        }
    }

    private func bundleIdentifier(ofApplicationAt url: URL) -> String? {
        guard let id = registry.catalog.bundleInfo(at: url)?.bundleIdentifier else {
            lastError = "“\(url.deletingPathExtension().lastPathComponent)” has no bundle identifier"
            return nil
        }
        return id
    }

    private func refreshLoginItem() {
        loginItem = loginItemController.status()
    }

    private func applyDefaultBrowserState() {
        isRouterDefault = defaultBrowser.isRouterDefault
        currentDefaultName = defaultBrowser.currentDefaultName
    }

    private func applyEditorState() {
        configuration = editor.configuration
        isEditable = editor.isConfigurationWritable
        banner = isEditable ? nil : (editor.storeMessage ?? "The configuration file can't be edited")
        fallbackOptions = options(current: configuration.fallbackBrowserIdentifier)
        let warnings = configuration.validationWarnings(routerBundleIdentifier: routerBundleIdentifier)
        let ruleIDs = configuration.routingRules.map(\.id)
        /// The messages of the warnings about the rule with this id (positions are in `routingRules`).
        func messages(forRule id: UUID) -> [String] {
            warnings.filter { $0.ruleIndices.contains { ruleIDs[$0] == id } }.map(\.message)
        }
        let ordered = RuleOrder.sorted(configuration.routingRules) { registry.displayName(forBundleIdentifier: $0) }
        rows = ordered.map { makeRow($0, warnings: messages(forRule: $0.id)) }
        selectedRuleIDs.formIntersection(rows.map(\.id))
        let fallbackWarnings = warnings.filter { warning in
            switch warning {
            case .fallbackIsRouter, .emptyFallback: true
            default: false
            }
        }
        fallbackRow = makeFallbackRow(warnings: fallbackWarnings.map(\.message))
    }

    private func makeRow(_ rule: Rule, warnings: [String]) -> RuleRow {
        let source = rule.sourceBundleIdentifier
        let isTargetInstalled = registry.isInstalled(bundleIdentifier: rule.targetBrowserIdentifier)
        var messages = warnings
        if !isTargetInstalled, !rule.targetBrowserIdentifier.isEmpty, !same(rule.targetBrowserIdentifier, routerBundleIdentifier) {
            messages.append("\(rule.targetBrowserIdentifier) is not installed; links use the fallback browser")
        }
        return RuleRow(
            id: rule.id,
            sourceName: source.map { $0.isEmpty ? "(no source)" : (registry.displayName(forBundleIdentifier: $0) ?? $0) },
            sourceBundleIdentifier: source,
            sourceApplicationURL: source.flatMap {
                $0.isEmpty ? nil : registry.catalog.preferredApplicationURL(forBundleIdentifier: $0)
            },
            site: rule.domain,
            targetBundleIdentifier: rule.targetBrowserIdentifier,
            targetOptions: options(current: rule.targetBrowserIdentifier),
            isEnabled: rule.isEnabled,
            isSourceInstalled: source.map { registry.isInstalled(bundleIdentifier: $0) } ?? true,
            isTargetInstalled: isTargetInstalled,
            isFallback: false,
            warning: messages.isEmpty ? nil : messages.joined(separator: "\n"))
    }

    private func makeFallbackRow(warnings: [String]) -> RuleRow {
        let target = configuration.fallbackBrowserIdentifier
        return RuleRow(
            id: Self.fallbackRowID, sourceName: nil, sourceBundleIdentifier: nil, sourceApplicationURL: nil, site: nil,
            targetBundleIdentifier: target, targetOptions: fallbackOptions, isEnabled: true, isSourceInstalled: true,
            isTargetInstalled: registry.isInstalled(bundleIdentifier: target), isFallback: true,
            warning: warnings.isEmpty ? nil : warnings.joined(separator: "\n"))
    }

    /// Replaced by `applyEditorState` before `init` returns.
    private static let placeholderFallbackRow = RuleRow(
        id: fallbackRowID, sourceName: nil, sourceBundleIdentifier: nil, sourceApplicationURL: nil, site: nil,
        targetBundleIdentifier: "", targetOptions: [], isEnabled: true, isSourceInstalled: true, isTargetInstalled: false,
        isFallback: true, warning: nil)

    private func options(current: String) -> [BrowserChoice] {
        BrowserChoices.options(
            browsers: browsers, current: current, catalog: registry.catalog, routerBundleIdentifier: routerBundleIdentifier)
    }

    private func same(_ lhs: String, _ rhs: String) -> Bool {
        lhs.caseInsensitiveCompare(rhs) == .orderedSame
    }
}
