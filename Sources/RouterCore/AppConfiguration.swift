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
    /// Every rule, in file order. The app never reorders it: new rules are appended.
    /// Optional in the file; a missing key means none.
    public var routingRules: [Rule]
    /// The top-level `rules` and `domainRules` keys the decoder found, which this version doesn't read
    /// (the store keeps them in the file). Only for the warning; never encoded.
    public private(set) var unusedRuleListKeys: [String] = []

    public init(
        schemaVersion: Int = AppConfiguration.currentSchemaVersion,
        routingEnabled: Bool = true,
        fallbackBrowserIdentifier: String = AppConfiguration.defaultFallbackBrowserIdentifier,
        matchAncestorApplications: Bool = false,
        showNotificationsOnRoutingErrors: Bool = true,
        routingRules: [Rule] = []
    ) {
        self.schemaVersion = schemaVersion
        self.routingEnabled = routingEnabled
        self.fallbackBrowserIdentifier = fallbackBrowserIdentifier
        self.matchAncestorApplications = matchAncestorApplications
        self.showNotificationsOnRoutingErrors = showNotificationsOnRoutingErrors
        self.routingRules = routingRules
    }

    /// First-run defaults: no rules, fallback Safari, routing enabled.
    public static let defaults = AppConfiguration()

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, routingEnabled, fallbackBrowserIdentifier, matchAncestorApplications
        case showNotificationsOnRoutingErrors, routingRules
    }

    /// The lists of earlier formats; only their presence is read.
    private enum UnusedRuleListKeys: String, CodingKey, CaseIterable {
        case rules, domainRules
    }

    /// Lenient: every missing key takes its default; unknown keys are ignored, and the presence of
    /// `rules` and `domainRules` is recorded in `unusedRuleListKeys`. Wrong value types are still
    /// errors, so the store treats such a file as malformed and never overwrites it.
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
        routingRules = try container.decodeIfPresent([Rule].self, forKey: .routingRules) ?? defaults.routingRules
        let unusedLists = try decoder.container(keyedBy: UnusedRuleListKeys.self)
        unusedRuleListKeys = UnusedRuleListKeys.allCases.filter { unusedLists.contains($0) }.map(\.stringValue)
    }

    /// Non-fatal problems shown in the menu and on the rules' rows, with rule positions in
    /// `routingRules`. Routing still works: a rule with an empty or invalid condition, or with none,
    /// never matches; the engine treats a target equal to the router as unavailable and uses the
    /// first of duplicate rules.
    public func validationWarnings(routerBundleIdentifier: String) -> [ConfigurationWarning] {
        func isRouter(_ id: String) -> Bool { id.caseInsensitiveCompare(routerBundleIdentifier) == .orderedSame }

        var warnings: [ConfigurationWarning] = []
        if fallbackBrowserIdentifier.isEmpty {
            warnings.append(.emptyFallback)
        } else if isRouter(fallbackBrowserIdentifier) {
            warnings.append(.fallbackIsRouter)
        }
        warnings += unusedRuleListKeys.map { .unusedRuleList(key: $0) }

        /// Enabled rules that can match, grouped by app (lowercased, or Any) and canonical site (or Any).
        struct Conditions: Hashable { let source: String?; let site: DomainName? }
        var groups: [Conditions: [Int]] = [:]

        for (index, rule) in routingRules.enumerated() {
            var canMatch = true
            if rule.sourceBundleIdentifier == nil, rule.domain == nil {
                warnings.append(.noCondition(ruleIndex: index))
                canMatch = false
            }
            if rule.sourceBundleIdentifier?.isEmpty == true {
                warnings.append(.emptySource(ruleIndex: index))
                canMatch = false
            }
            if let domain = rule.domain {
                if domain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    warnings.append(.emptyDomain(ruleIndex: index))
                    canMatch = false
                } else if rule.domainName == nil {
                    warnings.append(.invalidDomain(ruleIndex: index))
                    canMatch = false
                }
            }
            if rule.targetBrowserIdentifier.isEmpty { warnings.append(.emptyTarget(ruleIndex: index)) }
            if isRouter(rule.targetBrowserIdentifier) { warnings.append(.ruleTargetsRouter(ruleIndex: index)) }

            guard rule.isEnabled, canMatch else { continue }
            groups[Conditions(source: rule.sourceBundleIdentifier?.lowercased(), site: rule.domainName), default: []]
                .append(index)
        }

        let duplicates = groups.values.filter { $0.count > 1 }.sorted { $0[0] < $1[0] }
        warnings += duplicates.map { indices in
            let first = routingRules[indices[0]]
            return .duplicateRules(
                sourceBundleIdentifier: first.sourceBundleIdentifier, domain: first.domain, ruleIndices: indices)
        }
        return warnings
    }
}

/// A non-fatal configuration problem. Rule positions are in `routingRules`.
public enum ConfigurationWarning: Hashable, Sendable {
    case fallbackIsRouter
    case emptyFallback
    /// A rule for Any app and Any website.
    case noCondition(ruleIndex: Int)
    /// A present but empty `sourceBundleIdentifier` (a missing one means Any app).
    case emptySource(ruleIndex: Int)
    /// A present but empty `domain` (a missing one means Any website).
    case emptyDomain(ruleIndex: Int)
    case invalidDomain(ruleIndex: Int)
    case emptyTarget(ruleIndex: Int)
    case ruleTargetsRouter(ruleIndex: Int)
    /// Several enabled rules with the same app (or Any) and canonical site (or Any), in file order;
    /// names the first's conditions as entered.
    case duplicateRules(sourceBundleIdentifier: String?, domain: String?, ruleIndices: [Int])
    /// A top-level `rules` or `domainRules` list, which this version doesn't read.
    case unusedRuleList(key: String)

    /// The positions in `routingRules` of the rules this warning is about.
    public var ruleIndices: [Int] {
        switch self {
        case let .noCondition(index), let .emptySource(index), let .emptyDomain(index), let .invalidDomain(index),
             let .emptyTarget(index), let .ruleTargetsRouter(index):
            [index]
        case let .duplicateRules(_, _, indices): indices
        case .fallbackIsRouter, .emptyFallback, .unusedRuleList: []
        }
    }

    public var message: String {
        switch self {
        case .fallbackIsRouter:
            "Fallback browser is Browser Router itself (would loop)"
        case .emptyFallback:
            "No fallback browser configured"
        case let .noCondition(index):
            "Rule \(index + 1) has no sourceBundleIdentifier and no domain and never matches"
        case let .emptySource(index):
            "Rule \(index + 1) has an empty sourceBundleIdentifier and never matches"
        case let .emptyDomain(index):
            "Rule \(index + 1) has an empty domain and never matches"
        case let .invalidDomain(index):
            "Rule \(index + 1) has an invalid domain and never matches"
        case let .emptyTarget(index):
            "Rule \(index + 1) has no targetBrowserIdentifier"
        case let .ruleTargetsRouter(index):
            "Rule \(index + 1) targets Browser Router itself (would loop)"
        case let .duplicateRules(source, domain, _):
            "Several enabled rules for \([source, domain].compactMap { $0 }.joined(separator: " · ")); the first one is used"
        case let .unusedRuleList(key):
            "This configuration has a \(key) list that this version doesn't use. Its rules are ignored."
        }
    }
}
