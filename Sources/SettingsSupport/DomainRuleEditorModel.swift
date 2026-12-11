import BrowserSupport
import Combine
import Foundation
import RouterCore

/// State and validation for one Add/Edit Domain Rule sheet.
@MainActor
public final class DomainRuleEditorModel: ObservableObject, Identifiable {
    public enum Mode: Equatable, Sendable {
        case add
        case edit(DomainRule.ID)
    }

    @Published public private(set) var mode: Mode
    /// The Domain field, as typed.
    @Published public var domain = "" { didSet { notice = nil } }
    @Published public var target = "" { didSet { notice = nil } }
    @Published public private(set) var browsers: [Browser]
    /// A failure from Other… or from saving; cleared by the next change.
    @Published private var notice: String?

    private let editor: any ConfigurationEditing
    private let registry: BrowserRegistry
    private let routerBundleIdentifier: String
    private var isEnabled = true
    private var subscriptions: Set<AnyCancellable> = []

    public init(
        mode: Mode,
        editor: any ConfigurationEditing,
        registry: BrowserRegistry,
        routerBundleIdentifier: String
    ) {
        self.mode = mode
        self.editor = editor
        self.registry = registry
        self.routerBundleIdentifier = routerBundleIdentifier
        browsers = registry.discoverBrowsers()
        if case let .edit(id) = mode { prefill(id) }
        // Validation depends on the live configuration (duplicates, read-only).
        editor.configurationPublisher
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &subscriptions)
    }

    // MARK: - Presentation

    public var title: String { mode == .add ? "Add Domain Rule" : "Edit Domain Rule" }
    public var saveButtonTitle: String { mode == .add ? "Add" : "Save" }

    public var targetOptions: [BrowserChoice] {
        BrowserChoices.options(
            browsers: browsers, current: target, catalog: registry.catalog, routerBundleIdentifier: routerBundleIdentifier)
    }

    /// Shown under the form. `nil` while the domain or target simply hasn't been entered yet.
    public var validationMessage: String? {
        if let notice { return notice }
        switch draftError {
        case nil, .emptyDomain?, .emptyTarget?: return nil
        case let error?: return error.userMessage
        }
    }

    /// Set when the domain already has a rule: the sheet offers Edit Existing.
    public var duplicateRuleID: DomainRule.ID? {
        if case let .duplicateDomain(existing)? = draftError { return existing }
        return nil
    }

    public var canSave: Bool {
        editor.isConfigurationWritable && draftError == nil
    }

    // MARK: - Intents

    /// Other… in the target picker.
    public func chooseTarget(applicationAt url: URL) {
        guard let id = registry.catalog.bundleInfo(at: url)?.bundleIdentifier else {
            notice = "“\(url.deletingPathExtension().lastPathComponent)” has no bundle identifier"
            return
        }
        target = id
    }

    /// Switches the sheet to editing the rule that already exists for this domain.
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
                case .add: try config.addDomainRule(draft, routerBundleIdentifier: router)
                case let .edit(id): try config.updateDomainRule(id, with: draft, routerBundleIdentifier: router)
                }
            }
            return true
        } catch {
            notice = error.userMessage
            return false
        }
    }

    // MARK: - Private

    private var draft: DomainRuleDraft {
        DomainRuleDraft(domain: domain, targetBrowserIdentifier: target, isEnabled: isEnabled)
    }

    /// Dry run of the edit against the live configuration.
    private var draftError: RuleEditError? {
        var copy = editor.configuration
        do {
            switch mode {
            case .add: try copy.addDomainRule(draft, routerBundleIdentifier: routerBundleIdentifier)
            case let .edit(id): try copy.updateDomainRule(id, with: draft, routerBundleIdentifier: routerBundleIdentifier)
            }
            return nil
        } catch {
            return error
        }
    }

    private func prefill(_ id: DomainRule.ID) {
        guard let rule = editor.configuration.domainRules.first(where: { $0.id == id }) else { return }
        domain = rule.domain
        target = rule.targetBrowserIdentifier
        isEnabled = rule.isEnabled
    }
}
