import Foundation

/// What the Add/Edit sheet produces.
public struct RuleDraft: Equatable, Sendable {
    public var sourceBundleIdentifier: String
    public var targetBrowserIdentifier: String
    public var isEnabled: Bool = true

    public init(sourceBundleIdentifier: String, targetBrowserIdentifier: String, isEnabled: Bool = true) {
        self.sourceBundleIdentifier = sourceBundleIdentifier
        self.targetBrowserIdentifier = targetBrowserIdentifier
        self.isEnabled = isEnabled
    }
}

/// What the Add/Edit Domain Rule sheet produces.
public struct DomainRuleDraft: Equatable, Sendable {
    public var domain: String
    public var targetBrowserIdentifier: String
    public var isEnabled: Bool = true

    public init(domain: String, targetBrowserIdentifier: String, isEnabled: Bool = true) {
        self.domain = domain
        self.targetBrowserIdentifier = targetBrowserIdentifier
        self.isEnabled = isEnabled
    }
}

/// Why a rule or fallback edit was refused.
public enum RuleEditError: Error, Equatable, Sendable {
    case emptySource, emptyTarget
    /// Not reverse-DNS-ish: `[A-Za-z0-9.-]+` with at least one ".".
    case invalidBundleIdentifier(String)
    /// The UI refuses a second rule for the same source, enabled or not.
    case duplicateSource(existing: RoutingRule.ID)
    /// Routing to or from Browser Router itself would loop.
    case targetIsRouter, sourceIsRouter
    case ruleNotFound(RoutingRule.ID)
    case emptyDomain
    /// Not a valid domain name (`DomainName`), with the trimmed text.
    case invalidDomain(String)
    /// The UI refuses a second domain rule with the same canonical domain, enabled or not.
    case duplicateDomain(existing: DomainRule.ID)
    case domainRuleNotFound(DomainRule.ID)
}

/// Editing operations used by Settings. Identifiers are trimmed and stored as entered, but
/// compared case-insensitively. Installation is not required.
extension AppConfiguration {
    @discardableResult
    public mutating func addRule(
        _ draft: RuleDraft, routerBundleIdentifier: String
    ) throws(RuleEditError) -> RoutingRule.ID {
        let (source, target) = try validated(draft, editing: nil, routerBundleIdentifier: routerBundleIdentifier)
        let rule = RoutingRule(sourceBundleIdentifier: source, targetBrowserIdentifier: target, isEnabled: draft.isEnabled)
        rules.append(rule)
        return rule.id
    }

    /// Keeps the rule's id and position. The duplicate check ignores the rule being edited.
    public mutating func updateRule(
        _ id: RoutingRule.ID, with draft: RuleDraft, routerBundleIdentifier: String
    ) throws(RuleEditError) {
        guard let index = rules.firstIndex(where: { $0.id == id }) else { throw .ruleNotFound(id) }
        let (source, target) = try validated(draft, editing: id, routerBundleIdentifier: routerBundleIdentifier)
        rules[index].sourceBundleIdentifier = source
        rules[index].targetBrowserIdentifier = target
        rules[index].isEnabled = draft.isEnabled
    }

    public mutating func removeRules(_ ids: Set<RoutingRule.ID>) {
        rules.removeAll { ids.contains($0.id) }
    }

    public mutating func setRuleEnabled(_ id: RoutingRule.ID, _ enabled: Bool) throws(RuleEditError) {
        guard let index = rules.firstIndex(where: { $0.id == id }) else { throw .ruleNotFound(id) }
        rules[index].isEnabled = enabled
    }

    public mutating func setFallbackBrowser(_ id: String, routerBundleIdentifier: String) throws(RuleEditError) {
        fallbackBrowserIdentifier = try Self.validatedTarget(id, routerBundleIdentifier: routerBundleIdentifier)
    }

    // MARK: - Domain rules

    /// The domain is stored trimmed, as entered; it is compared in its `DomainName` canonical form.
    @discardableResult
    public mutating func addDomainRule(
        _ draft: DomainRuleDraft, routerBundleIdentifier: String
    ) throws(RuleEditError) -> DomainRule.ID {
        let (domain, target) = try validated(draft, editing: nil, routerBundleIdentifier: routerBundleIdentifier)
        let rule = DomainRule(domain: domain, targetBrowserIdentifier: target, isEnabled: draft.isEnabled)
        domainRules.append(rule)
        return rule.id
    }

    /// Keeps the domain rule's id and position. The duplicate check ignores the rule being edited.
    public mutating func updateDomainRule(
        _ id: DomainRule.ID, with draft: DomainRuleDraft, routerBundleIdentifier: String
    ) throws(RuleEditError) {
        guard let index = domainRules.firstIndex(where: { $0.id == id }) else { throw .domainRuleNotFound(id) }
        let (domain, target) = try validated(draft, editing: id, routerBundleIdentifier: routerBundleIdentifier)
        domainRules[index].domain = domain
        domainRules[index].targetBrowserIdentifier = target
        domainRules[index].isEnabled = draft.isEnabled
    }

    public mutating func removeDomainRules(_ ids: Set<DomainRule.ID>) {
        domainRules.removeAll { ids.contains($0.id) }
    }

    public mutating func setDomainRuleEnabled(_ id: DomainRule.ID, _ enabled: Bool) throws(RuleEditError) {
        guard let index = domainRules.firstIndex(where: { $0.id == id }) else { throw .domainRuleNotFound(id) }
        domainRules[index].isEnabled = enabled
    }

    // MARK: - Validation

    private func validated(
        _ draft: RuleDraft, editing editedID: RoutingRule.ID?, routerBundleIdentifier: String
    ) throws(RuleEditError) -> (source: String, target: String) {
        let source = draft.sourceBundleIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !source.isEmpty else { throw .emptySource }
        guard Self.isValidBundleIdentifier(source) else { throw .invalidBundleIdentifier(source) }
        guard !Self.same(source, routerBundleIdentifier) else { throw .sourceIsRouter }

        let target = try Self.validatedTarget(draft.targetBrowserIdentifier, routerBundleIdentifier: routerBundleIdentifier)

        if let existing = rules.first(where: { $0.id != editedID && Self.same($0.sourceBundleIdentifier, source) }) {
            throw .duplicateSource(existing: existing.id)
        }
        return (source, target)
    }

    private func validated(
        _ draft: DomainRuleDraft, editing editedID: DomainRule.ID?, routerBundleIdentifier: String
    ) throws(RuleEditError) -> (domain: String, target: String) {
        let domain = draft.domain.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !domain.isEmpty else { throw .emptyDomain }
        guard let name = DomainName(domain) else { throw .invalidDomain(domain) }

        let target = try Self.validatedTarget(draft.targetBrowserIdentifier, routerBundleIdentifier: routerBundleIdentifier)

        if let existing = domainRules.first(where: { $0.id != editedID && DomainName($0.domain) == name }) {
            throw .duplicateDomain(existing: existing.id)
        }
        return (domain, target)
    }

    private static func validatedTarget(_ value: String, routerBundleIdentifier: String) throws(RuleEditError) -> String {
        let target = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty else { throw .emptyTarget }
        guard isValidBundleIdentifier(target) else { throw .invalidBundleIdentifier(target) }
        guard !same(target, routerBundleIdentifier) else { throw .targetIsRouter }
        return target
    }

    /// `[A-Za-z0-9.-]+` with at least one ".".
    static func isValidBundleIdentifier(_ value: String) -> Bool {
        value.contains(".") && value.unicodeScalars.allSatisfy { scalar in
            scalar.isASCII && (CharacterSet.alphanumerics.contains(scalar) || scalar == "." || scalar == "-")
        }
    }

    private static func same(_ lhs: String, _ rhs: String) -> Bool {
        lhs.caseInsensitiveCompare(rhs) == .orderedSame
    }
}
