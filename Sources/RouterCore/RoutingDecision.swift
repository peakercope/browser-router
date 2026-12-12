import Foundation

/// Live view of which applications exist. Implemented over LaunchServices in BrowserSupport;
/// faked in tests. Checked at decision time so a stale browser list can't cause a wrong decision.
public protocol BrowserAvailability: Sendable {
    func isInstalled(bundleIdentifier: String) -> Bool
}

/// The engine's verdict for one incoming event. It never opens anything itself.
public struct RoutingDecision: Sendable, Hashable {
    public enum Reason: Sendable, Hashable {
        /// A rule without a site, for the identified source.
        case ruleMatched(ruleID: UUID)
        /// The same rule with a site and no app wins for every URL of the event, whatever the source.
        case domainRuleMatched(ruleID: UUID)
        /// The same rule with a site and an app wins for every URL of the event; the app is the identified source.
        case appAndDomainRuleMatched(ruleID: UUID)
        case routingDisabled
        case sourceUnknown(String)
        case sourceAmbiguous(String)
        /// Medium-confidence (parent-process) match and `matchAncestorApplications` is off.
        case ancestorMatchingDisabled
        /// The resolver reported low confidence; rules are never applied to it.
        case lowConfidence
        case noMatchingRule
    }

    public enum Outcome: Sendable, Hashable {
        case open(browserIdentifier: String)
        /// The chosen browser is missing (or is this app). The user must decide; never reroute silently.
        case browserUnavailable(intended: String, alternative: String?)
    }

    public let outcome: Outcome
    public let reason: Reason
    /// The identified source, if any (also set when routing is disabled, for diagnostics).
    public let source: SourceApplication?

    public init(outcome: Outcome, reason: Reason, source: SourceApplication?) {
        self.outcome = outcome
        self.reason = reason
        self.source = source
    }

    /// The browser the engine chose, whether or not it is available.
    public var intendedBrowserIdentifier: String {
        switch outcome {
        case let .open(id): id
        case let .browserUnavailable(intended, _): intended
        }
    }
}

extension RoutingDecision.Reason {
    /// Short, URL-free label for the menu and logs.
    public var summary: String {
        switch self {
        case .ruleMatched: "rule"
        case .domainRuleMatched: "domain rule"
        case .appAndDomainRuleMatched: "app and domain rule"
        case .routingDisabled: "routing disabled"
        case let .sourceUnknown(reason): "unknown source: \(reason)"
        case let .sourceAmbiguous(reason): "ambiguous source: \(reason)"
        case .ancestorMatchingDisabled: "parent-process match ignored"
        case .lowConfidence: "low-confidence match ignored"
        case .noMatchingRule: "no rule"
        }
    }
}
