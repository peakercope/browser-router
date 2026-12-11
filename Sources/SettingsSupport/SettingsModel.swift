import BrowserSupport
import Combine
import Foundation
import RouterCore

public enum SettingsTab: Hashable, Sendable {
    case general, rules, diagnostics
}

/// One row of the Rules table.
public struct RuleRow: Identifiable, Equatable, Sendable {
    public let id: RoutingRule.ID
    public let sourceName: String
    public let sourceBundleIdentifier: String
    public let sourceApplicationURL: URL?
    public let targetBundleIdentifier: String
    public let targetOptions: [BrowserChoice]
    public let isEnabled: Bool
    public let isSourceInstalled: Bool
    public let isTargetInstalled: Bool
    /// ⚠ help text: configuration warnings and installation checks; `nil` when all is well.
    public let warning: String?
}

/// One row of the Domains table.
public struct DomainRuleRow: Identifiable, Equatable, Sendable {
    public let id: DomainRule.ID
    /// As stored in the configuration file.
    public let domain: String
    public let targetBundleIdentifier: String
    public let targetOptions: [BrowserChoice]
    public let isEnabled: Bool
    public let isTargetInstalled: Bool
    /// ⚠ help text: configuration warnings and installation checks; `nil` when all is well.
    public let warning: String?
}

/// Backs both Settings tabs. Views bind to its published state and call its intents; they
/// never mutate configuration directly.
@MainActor
public final class SettingsModel: ObservableObject {
    @Published public var selectedTab: SettingsTab = .general
    /// The Rules table selection (kept here because `@State` is unavailable).
    @Published public var selectedRuleIDs: Set<RoutingRule.ID> = []
    /// The Add/Edit sheet, when shown.
    @Published public var ruleEditor: RuleEditorModel?
    /// The Domains table selection.
    @Published public var selectedDomainRuleIDs: Set<DomainRule.ID> = []
    /// The Add/Edit Domain Rule sheet, when shown.
    @Published public var domainRuleEditor: DomainRuleEditorModel?

    @Published public private(set) var configuration: AppConfiguration
    @Published public private(set) var rows: [RuleRow] = []
    @Published public private(set) var domainRows: [DomainRuleRow] = []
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

    public func setRuleEnabled(_ id: RoutingRule.ID, _ enabled: Bool) {
        perform { config throws(RuleEditError) in try config.setRuleEnabled(id, enabled) }
    }

    /// Inline target picker. Source and enabled state are kept.
    public func setRuleTarget(_ id: RoutingRule.ID, _ target: String) {
        let router = routerBundleIdentifier
        perform { config throws(RuleEditError) in
            guard let rule = config.rules.first(where: { $0.id == id }) else { throw .ruleNotFound(id) }
            try config.updateRule(id, with: RuleDraft(
                sourceBundleIdentifier: rule.sourceBundleIdentifier, targetBrowserIdentifier: target,
                isEnabled: rule.isEnabled), routerBundleIdentifier: router)
        }
    }

    /// Other… in a rule's target picker.
    public func setRuleTarget(_ id: RoutingRule.ID, applicationAt url: URL) {
        guard let target = bundleIdentifier(ofApplicationAt: url) else { return }
        setRuleTarget(id, target)
    }

    public func deleteRules(_ ids: Set<RoutingRule.ID>) {
        guard perform({ config in config.removeRules(ids) }) else { return }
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

    public func editRule(_ id: RoutingRule.ID) {
        presentRuleEditor(.edit(id))
    }

    public func dismissRuleEditor() {
        ruleEditor = nil
    }

    // MARK: - Domain rules intents

    public func setDomainRuleEnabled(_ id: DomainRule.ID, _ enabled: Bool) {
        perform { config throws(RuleEditError) in try config.setDomainRuleEnabled(id, enabled) }
    }

    /// Inline target picker. Domain and enabled state are kept.
    public func setDomainRuleTarget(_ id: DomainRule.ID, _ target: String) {
        let router = routerBundleIdentifier
        perform { config throws(RuleEditError) in
            guard let rule = config.domainRules.first(where: { $0.id == id }) else { throw .domainRuleNotFound(id) }
            try config.updateDomainRule(id, with: DomainRuleDraft(
                domain: rule.domain, targetBrowserIdentifier: target, isEnabled: rule.isEnabled),
                routerBundleIdentifier: router)
        }
    }

    /// Other… in a domain rule's target picker.
    public func setDomainRuleTarget(_ id: DomainRule.ID, applicationAt url: URL) {
        guard let target = bundleIdentifier(ofApplicationAt: url) else { return }
        setDomainRuleTarget(id, target)
    }

    public func deleteDomainRules(_ ids: Set<DomainRule.ID>) {
        guard perform({ config in config.removeDomainRules(ids) }) else { return }
        selectedDomainRuleIDs.subtract(ids)
    }

    public func addDomainRule() {
        presentDomainRuleEditor(.add)
    }

    public func editDomainRule(_ id: DomainRule.ID) {
        presentDomainRuleEditor(.edit(id))
    }

    public func dismissDomainRuleEditor() {
        domainRuleEditor = nil
    }

    // MARK: - Menu deep links

    /// Edit Rules….
    public func showRules() {
        selectedTab = .rules
    }

    /// Clicking a rule in the menu's Rules submenu: Rules tab with that rule selected.
    public func showRule(_ id: RoutingRule.ID) {
        selectedTab = .rules
        selectedRuleIDs = [id]
    }

    /// Clicking a domain rule in the menu's Rules submenu: Rules tab with that rule selected.
    public func showDomainRule(_ id: DomainRule.ID) {
        selectedTab = .rules
        selectedDomainRuleIDs = [id]
    }

    /// A Recent entry's New/Edit Rule item: Rules tab with that sheet, prefilled and not saved.
    /// Read-only: only the tab, as for "No rules — Add Rule…".
    public func openRecentShortcut(_ action: RecentRuleShortcut.Action) {
        selectedTab = .rules
        ruleEditor = nil
        domainRuleEditor = nil
        guard isEditable else { return }
        switch action {
        case let .newAppRule(source): presentRuleEditor(.add, prefilledSource: source)
        case let .editAppRule(id): presentRuleEditor(.edit(id))
        case let .newDomainRule(domain):
            presentDomainRuleEditor(.add)
            domainRuleEditor?.domain = domain
        case let .editDomainRule(id): presentDomainRuleEditor(.edit(id))
        }
    }

    /// "No rules — Add Rule…": Rules tab with the Add sheet, unless the file is read-only.
    public func showAddRule() {
        selectedTab = .rules
        if isEditable { addRule() }
    }

    // MARK: - Private

    private func presentRuleEditor(_ mode: RuleEditorModel.Mode, prefilledSource: String = "") {
        ruleEditor = RuleEditorModel(
            mode: mode, editor: editor, registry: registry, applications: applications,
            routerBundleIdentifier: routerBundleIdentifier, prefilledSourceBundleIdentifier: prefilledSource)
    }

    private func presentDomainRuleEditor(_ mode: DomainRuleEditorModel.Mode) {
        domainRuleEditor = DomainRuleEditorModel(
            mode: mode, editor: editor, registry: registry, routerBundleIdentifier: routerBundleIdentifier)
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
        rows = configuration.rules.enumerated().map { index, rule in makeRow(rule, index: index, warnings: warnings) }
        selectedRuleIDs.formIntersection(rows.map(\.id))
        domainRows = configuration.domainRules.enumerated().map { index, rule in
            makeDomainRow(rule, index: index, warnings: warnings)
        }
        selectedDomainRuleIDs.formIntersection(domainRows.map(\.id))
    }

    private func makeRow(_ rule: RoutingRule, index: Int, warnings: [ConfigurationWarning]) -> RuleRow {
        let source = rule.sourceBundleIdentifier
        let isTargetInstalled = registry.isInstalled(bundleIdentifier: rule.targetBrowserIdentifier)
        var messages = warnings.filter { warning in
            switch warning {
            case let .duplicateRules(id): rule.isEnabled && same(id, source)
            case let .ruleTargetsRouter(id): same(id, source)
            case let .emptySource(i), let .emptyTarget(i): i == index
            case .fallbackIsRouter, .emptyFallback: false
            case .emptyDomain, .invalidDomain, .emptyDomainRuleTarget, .domainRuleTargetsRouter, .duplicateDomainRules: false
            }
        }.map(\.message)
        if !isTargetInstalled, !rule.targetBrowserIdentifier.isEmpty, !same(rule.targetBrowserIdentifier, routerBundleIdentifier) {
            messages.append("\(rule.targetBrowserIdentifier) is not installed; links use the fallback browser")
        }
        return RuleRow(
            id: rule.id,
            sourceName: source.isEmpty ? "(no source)" : (registry.displayName(forBundleIdentifier: source) ?? source),
            sourceBundleIdentifier: source,
            sourceApplicationURL: source.isEmpty ? nil : registry.catalog.preferredApplicationURL(forBundleIdentifier: source),
            targetBundleIdentifier: rule.targetBrowserIdentifier,
            targetOptions: options(current: rule.targetBrowserIdentifier),
            isEnabled: rule.isEnabled,
            isSourceInstalled: registry.isInstalled(bundleIdentifier: source),
            isTargetInstalled: isTargetInstalled,
            warning: messages.isEmpty ? nil : messages.joined(separator: "\n"))
    }

    private func makeDomainRow(_ rule: DomainRule, index: Int, warnings: [ConfigurationWarning]) -> DomainRuleRow {
        let isTargetInstalled = registry.isInstalled(bundleIdentifier: rule.targetBrowserIdentifier)
        let name = DomainName(rule.domain)
        var messages = warnings.filter { warning in
            switch warning {
            case let .duplicateDomainRules(domain): rule.isEnabled && name != nil && DomainName(domain) == name
            case let .domainRuleTargetsRouter(domain): domain == rule.domain && same(rule.targetBrowserIdentifier, routerBundleIdentifier)
            case let .emptyDomain(i), let .invalidDomain(i), let .emptyDomainRuleTarget(i): i == index
            case .duplicateRules, .ruleTargetsRouter, .emptySource, .emptyTarget, .fallbackIsRouter, .emptyFallback: false
            }
        }.map(\.message)
        if !isTargetInstalled, !rule.targetBrowserIdentifier.isEmpty, !same(rule.targetBrowserIdentifier, routerBundleIdentifier) {
            messages.append("\(rule.targetBrowserIdentifier) is not installed; links use the fallback browser")
        }
        return DomainRuleRow(
            id: rule.id,
            domain: rule.domain,
            targetBundleIdentifier: rule.targetBrowserIdentifier,
            targetOptions: options(current: rule.targetBrowserIdentifier),
            isEnabled: rule.isEnabled,
            isTargetInstalled: isTargetInstalled,
            warning: messages.isEmpty ? nil : messages.joined(separator: "\n"))
    }

    private func options(current: String) -> [BrowserChoice] {
        BrowserChoices.options(
            browsers: browsers, current: current, catalog: registry.catalog, routerBundleIdentifier: routerBundleIdentifier)
    }

    private func same(_ lhs: String, _ rhs: String) -> Bool {
        lhs.caseInsensitiveCompare(rhs) == .orderedSame
    }
}
