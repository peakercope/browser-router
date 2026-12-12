import Foundation

/// What the Add/Edit Rule sheet produces for `routingRules`. `nil` means Any app or Any website.
public struct RoutingRuleDraft: Equatable, Sendable {
    public var sourceBundleIdentifier: String?
    public var domain: String?
    public var targetBrowserIdentifier: String
    public var isEnabled: Bool = true

    public init(
        sourceBundleIdentifier: String?, domain: String?, targetBrowserIdentifier: String, isEnabled: Bool = true
    ) {
        self.sourceBundleIdentifier = sourceBundleIdentifier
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
    /// Routing to or from Browser Router itself would loop.
    case targetIsRouter, sourceIsRouter
    case ruleNotFound(Rule.ID)
    case emptyDomain
    /// Not a valid domain name (`DomainName`), with the trimmed text.
    case invalidDomain(String)
    /// Its message is the Add/Edit sheet's text for a second rule for any app with the same site.
    case duplicateDomain(existing: Rule.ID)
    /// A rule for Any app and Any website.
    case noCondition
    /// The UI refuses a second rule with the same app (or Any) and the same canonical site (or Any),
    /// enabled or not.
    case duplicateRule(existing: Rule.ID)
}

/// Editing operations used by Settings. Identifiers are trimmed and stored as entered, but
/// compared case-insensitively. Installation is not required.
extension AppConfiguration {
    public mutating func setFallbackBrowser(_ id: String, routerBundleIdentifier: String) throws(RuleEditError) {
        fallbackBrowserIdentifier = try Self.validatedTarget(id, routerBundleIdentifier: routerBundleIdentifier)
    }

    // MARK: - Routing rules

    /// Values are stored trimmed, as entered; a condition set to Any is stored as `nil`.
    @discardableResult
    public mutating func addRoutingRule(
        _ draft: RoutingRuleDraft, routerBundleIdentifier: String
    ) throws(RuleEditError) -> Rule.ID {
        let rule = try validated(draft, editing: nil, routerBundleIdentifier: routerBundleIdentifier)
        routingRules.append(rule)
        return rule.id
    }

    /// Keeps the rule's id and position; a condition can change to or from Any. The duplicate check
    /// ignores the rule being edited.
    public mutating func updateRoutingRule(
        _ id: Rule.ID, with draft: RoutingRuleDraft, routerBundleIdentifier: String
    ) throws(RuleEditError) {
        guard let index = routingRules.firstIndex(where: { $0.id == id }) else { throw .ruleNotFound(id) }
        var rule = try validated(draft, editing: id, routerBundleIdentifier: routerBundleIdentifier)
        rule.id = id
        routingRules[index] = rule
    }

    public mutating func removeRoutingRules(_ ids: Set<Rule.ID>) {
        routingRules.removeAll { ids.contains($0.id) }
    }

    public mutating func setRoutingRuleEnabled(_ id: Rule.ID, _ enabled: Bool) throws(RuleEditError) {
        guard let index = routingRules.firstIndex(where: { $0.id == id }) else { throw .ruleNotFound(id) }
        routingRules[index].isEnabled = enabled
    }

    // MARK: - Validation

    /// A new rule from `draft`, after these checks: at least one condition, then the app, the site,
    /// duplicates and the target, in that order. Duplicates depend only on the conditions, so the
    /// editor can offer the existing rule before a browser is chosen.
    private func validated(
        _ draft: RoutingRuleDraft, editing editedID: Rule.ID?, routerBundleIdentifier: String
    ) throws(RuleEditError) -> Rule {
        guard draft.sourceBundleIdentifier != nil || draft.domain != nil else { throw .noCondition }

        var source: String?
        if let value = draft.sourceBundleIdentifier {
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { throw .emptySource }
            guard Self.isValidBundleIdentifier(trimmed) else { throw .invalidBundleIdentifier(trimmed) }
            guard !Self.same(trimmed, routerBundleIdentifier) else { throw .sourceIsRouter }
            source = trimmed
        }

        var domain: String?
        var name: DomainName?
        if let value = draft.domain {
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { throw .emptyDomain }
            guard let parsed = DomainName(trimmed) else { throw .invalidDomain(trimmed) }
            domain = trimmed
            name = parsed
        }

        // An empty condition in the file isn't Any, so it never equals a condition set to Any.
        if let existing = routingRules.first(where: { rule in
            guard rule.id != editedID else { return false }
            let sameApp = switch (rule.sourceBundleIdentifier, source) {
            case (nil, nil): true
            case let (lhs?, rhs?): Self.same(lhs, rhs)
            default: false
            }
            let sameSite = name == nil ? rule.domain == nil : rule.domainName == name
            return sameApp && sameSite
        }) {
            throw .duplicateRule(existing: existing.id)
        }

        let target = try Self.validatedTarget(draft.targetBrowserIdentifier, routerBundleIdentifier: routerBundleIdentifier)
        return Rule(sourceBundleIdentifier: source, domain: domain, targetBrowserIdentifier: target, isEnabled: draft.isEnabled)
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
