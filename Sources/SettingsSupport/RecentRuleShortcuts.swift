import Foundation
import RouterCore

/// One item of a Recent entry's submenu: New/Edit Rule for the entry's app or one of its hosts.
public struct RecentRuleShortcut: Identifiable, Hashable, Sendable {
    public enum Action: Hashable, Sendable {
        /// Add sheet prefilled with the app; no browser chosen.
        case newAppRule(sourceBundleIdentifier: String)
        case editAppRule(RoutingRule.ID)
        /// Add Domain Rule sheet prefilled with the host exactly as shown; no browser chosen.
        case newDomainRule(domain: String)
        case editDomainRule(DomainRule.ID)
    }

    public let title: String
    public let action: Action
    public var id: Action { action }
}

/// Turns a Recent entry into its shortcut items. Nothing here changes the configuration.
public enum RecentRuleShortcuts {
    /// The app item first (never for Browser Router), then one item per host of a link event.
    /// Rejected input gets none; hosts no domain rule could match (IP addresses, `?`) are skipped.
    public static func items(
        for event: RoutingEvent, configuration: AppConfiguration, routerBundleIdentifier: String
    ) -> [RecentRuleShortcut] {
        if case .rejected = event.outcome { return [] }
        var items: [RecentRuleShortcut] = []

        if let source = event.sourceBundleIdentifier, !source.isEmpty, !same(source, routerBundleIdentifier) {
            let name = event.sourceName ?? source
            if let rule = configuration.rules.first(where: { same($0.sourceBundleIdentifier, source) }) {
                items.append(RecentRuleShortcut(title: "Edit Rule for \(name)…", action: .editAppRule(rule.id)))
            } else {
                items.append(RecentRuleShortcut(
                    title: "New Rule for \(name)…", action: .newAppRule(sourceBundleIdentifier: source)))
            }
        }

        guard event.inputKind == .link else { return items }
        var seen: Set<DomainName> = []
        for host in event.hosts {
            guard let name = DomainName(host), seen.insert(name).inserted else { continue }
            if let rule = configuration.domainRules.first(where: { DomainName($0.domain) == name }) {
                items.append(RecentRuleShortcut(title: "Edit Rule for \(rule.domain)…", action: .editDomainRule(rule.id)))
            } else {
                items.append(RecentRuleShortcut(title: "New Rule for \(host)…", action: .newDomainRule(domain: host)))
            }
        }
        return items
    }

    private static func same(_ lhs: String, _ rhs: String) -> Bool {
        lhs.caseInsensitiveCompare(rhs) == .orderedSame
    }
}
