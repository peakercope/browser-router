import Foundation

/// Configuration schema v2 (1.1.0). Persisted as `config.json` by `ConfigurationStore`.
public struct AppConfiguration: Codable, Hashable, Sendable {
    public static let currentSchemaVersion = 2
    public static let defaultFallbackBrowserIdentifier = "com.apple.Safari"

    public var schemaVersion: Int
    /// When false, every link goes to the fallback browser.
    public var routingEnabled: Bool
    public var fallbackBrowserIdentifier: String
    /// Opt-in for medium-confidence (parent-process) matches. Off by default.
    public var matchAncestorApplications: Bool
    /// Routing failures become actionable notifications when allowed.
    /// Optional in the file; a missing key means on.
    public var showNotificationsOnRoutingErrors: Bool
    public var rules: [RoutingRule]
    /// Checked before `rules`, for links from any app. Optional in the file; a missing key means none.
    public var domainRules: [DomainRule]

    public init(
        schemaVersion: Int = AppConfiguration.currentSchemaVersion,
        routingEnabled: Bool = true,
        fallbackBrowserIdentifier: String = AppConfiguration.defaultFallbackBrowserIdentifier,
        matchAncestorApplications: Bool = false,
        showNotificationsOnRoutingErrors: Bool = true,
        rules: [RoutingRule] = [],
        domainRules: [DomainRule] = []
    ) {
        self.schemaVersion = schemaVersion
        self.routingEnabled = routingEnabled
        self.fallbackBrowserIdentifier = fallbackBrowserIdentifier
        self.matchAncestorApplications = matchAncestorApplications
        self.showNotificationsOnRoutingErrors = showNotificationsOnRoutingErrors
        self.rules = rules
        self.domainRules = domainRules
    }

    /// First-run defaults: no rules, fallback Safari, routing enabled.
    public static let defaults = AppConfiguration()

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, routingEnabled, fallbackBrowserIdentifier, matchAncestorApplications
        case showNotificationsOnRoutingErrors, rules, domainRules
    }

    /// Lenient: every missing key takes its default; unknown keys are ignored. Wrong value
    /// types are still errors, so the store treats such a file as malformed and never overwrites it.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = AppConfiguration.defaults
        schemaVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? defaults.schemaVersion
        routingEnabled = try container.decodeIfPresent(Bool.self, forKey: .routingEnabled) ?? defaults.routingEnabled
        fallbackBrowserIdentifier = try container.decodeIfPresent(String.self, forKey: .fallbackBrowserIdentifier)
            ?? defaults.fallbackBrowserIdentifier
        matchAncestorApplications = try container.decodeIfPresent(Bool.self, forKey: .matchAncestorApplications)
            ?? defaults.matchAncestorApplications
        showNotificationsOnRoutingErrors = try container.decodeIfPresent(
            Bool.self, forKey: .showNotificationsOnRoutingErrors) ?? defaults.showNotificationsOnRoutingErrors
        rules = try container.decodeIfPresent([RoutingRule].self, forKey: .rules) ?? defaults.rules
        domainRules = try container.decodeIfPresent([DomainRule].self, forKey: .domainRules) ?? defaults.domainRules
    }

    /// Non-fatal problems shown in the menu. Routing still works; the engine already treats
    /// a target equal to the router as unavailable and uses the first of duplicate rules.
    public func validationWarnings(routerBundleIdentifier: String) -> [ConfigurationWarning] {
        func isRouter(_ id: String) -> Bool { id.caseInsensitiveCompare(routerBundleIdentifier) == .orderedSame }

        var warnings: [ConfigurationWarning] = []
        if fallbackBrowserIdentifier.isEmpty {
            warnings.append(.emptyFallback)
        } else if isRouter(fallbackBrowserIdentifier) {
            warnings.append(.fallbackIsRouter)
        }

        var seenSources: Set<String> = []
        var reportedDuplicates: Set<String> = []
        for (index, rule) in rules.enumerated() {
            if rule.sourceBundleIdentifier.isEmpty { warnings.append(.emptySource(ruleIndex: index)) }
            if rule.targetBrowserIdentifier.isEmpty { warnings.append(.emptyTarget(ruleIndex: index)) }
            if isRouter(rule.targetBrowserIdentifier) {
                warnings.append(.ruleTargetsRouter(sourceBundleIdentifier: rule.sourceBundleIdentifier))
            }
            guard rule.isEnabled, !rule.sourceBundleIdentifier.isEmpty else { continue }
            let key = rule.sourceBundleIdentifier.lowercased()
            if !seenSources.insert(key).inserted, reportedDuplicates.insert(key).inserted {
                warnings.append(.duplicateRules(sourceBundleIdentifier: rules.first {
                    $0.isEnabled && $0.sourceBundleIdentifier.lowercased() == key
                }?.sourceBundleIdentifier ?? rule.sourceBundleIdentifier))
            }
        }

        var seenDomains: Set<DomainName> = []
        var reportedDuplicateDomains: Set<DomainName> = []
        for (index, rule) in domainRules.enumerated() {
            let name = DomainName(rule.domain)
            if rule.domain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                warnings.append(.emptyDomain(domainRuleIndex: index))
            } else if name == nil {
                warnings.append(.invalidDomain(domainRuleIndex: index))
            }
            if rule.targetBrowserIdentifier.isEmpty { warnings.append(.emptyDomainRuleTarget(domainRuleIndex: index)) }
            if isRouter(rule.targetBrowserIdentifier) { warnings.append(.domainRuleTargetsRouter(domain: rule.domain)) }
            guard rule.isEnabled, let name else { continue }
            if !seenDomains.insert(name).inserted, reportedDuplicateDomains.insert(name).inserted {
                warnings.append(.duplicateDomainRules(domain: domainRules.first {
                    $0.isEnabled && DomainName($0.domain) == name
                }?.domain ?? rule.domain))
            }
        }
        return warnings
    }
}

/// A non-fatal configuration problem.
public enum ConfigurationWarning: Hashable, Sendable {
    case duplicateRules(sourceBundleIdentifier: String)
    case ruleTargetsRouter(sourceBundleIdentifier: String)
    case emptySource(ruleIndex: Int)
    case emptyTarget(ruleIndex: Int)
    case fallbackIsRouter
    case emptyFallback
    /// Domain rules. An empty or invalid domain never matches; the file stays valid.
    case emptyDomain(domainRuleIndex: Int)
    case invalidDomain(domainRuleIndex: Int)
    case emptyDomainRuleTarget(domainRuleIndex: Int)
    case domainRuleTargetsRouter(domain: String)
    /// Several enabled domain rules with the same canonical domain; names the first as entered.
    case duplicateDomainRules(domain: String)

    public var message: String {
        switch self {
        case let .duplicateRules(source):
            "Several enabled rules for \(source); the first one is used"
        case let .ruleTargetsRouter(source):
            "Rule for \(source) targets Browser Router itself (would loop)"
        case let .emptySource(index):
            "Rule \(index + 1) has no sourceBundleIdentifier"
        case let .emptyTarget(index):
            "Rule \(index + 1) has no targetBrowserIdentifier"
        case .fallbackIsRouter:
            "Fallback browser is Browser Router itself (would loop)"
        case .emptyFallback:
            "No fallback browser configured"
        case let .emptyDomain(index):
            "Domain rule \(index + 1) has no domain"
        case let .invalidDomain(index):
            "Domain rule \(index + 1) has an invalid domain and never matches"
        case let .emptyDomainRuleTarget(index):
            "Domain rule \(index + 1) has no targetBrowserIdentifier"
        case let .domainRuleTargetsRouter(domain):
            "Domain rule for \(domain) targets Browser Router itself (would loop)"
        case let .duplicateDomainRules(domain):
            "Several enabled domain rules for \(domain); the first one is used"
        }
    }
}
