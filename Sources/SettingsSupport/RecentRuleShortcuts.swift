import Foundation
import RouterCore

/// One item of a Recent entry's submenu: New/Edit Rule for the entry's app, one of its hosts, or both.
public struct RecentRuleShortcut: Identifiable, Hashable, Sendable {
    public enum Action: Hashable, Sendable {
        /// Add sheet prefilled with the app and Any website; no browser chosen.
        case newAppRule(sourceBundleIdentifier: String)
        case editAppRule(Rule.ID)
        /// Add sheet prefilled with Any app and the host exactly as shown; no browser chosen.
        case newDomainRule(domain: String)
        case editDomainRule(Rule.ID)
        /// Add sheet prefilled with the app and the host exactly as shown; no browser chosen.
        case newAppAndDomainRule(sourceBundleIdentifier: String, domain: String)
        case editAppAndDomainRule(Rule.ID)
    }

    public let title: String
    public let action: Action
    public var id: Action { action }
}

/// Turns a Recent entry into its shortcut items. Nothing here changes the configuration.
public enum RecentRuleShortcuts {
    /// The app item first, then for each host of a link event the site item and the app-and-site item.
    /// No app items for an unknown sender or Browser Router. Rejected input gets none; hosts no site
    /// rule could match (IP addresses, `?`) are skipped. Edit opens the first such rule in file order,
    /// enabled or not.
    public static func items(
        for event: RoutingEvent, configuration: AppConfiguration, routerBundleIdentifier: String
    ) -> [RecentRuleShortcut] {
        if case .rejected = event.outcome { return [] }
        let rules = configuration.routingRules
        var items: [RecentRuleShortcut] = []

        var app: (bundleIdentifier: String, name: String)?
        if let source = event.sourceBundleIdentifier, !source.isEmpty, !same(source, routerBundleIdentifier) {
            app = (source, event.sourceName ?? source)
        }
        func isRule(_ rule: Rule, forApp source: String) -> Bool {
            rule.sourceBundleIdentifier.map { same($0, source) } ?? false
        }

        if let app {
            if let rule = rules.first(where: { $0.domain == nil && isRule($0, forApp: app.bundleIdentifier) }) {
                items.append(RecentRuleShortcut(title: "Edit Rule for \(app.name)…", action: .editAppRule(rule.id)))
            } else {
                items.append(RecentRuleShortcut(
                    title: "New Rule for \(app.name)…", action: .newAppRule(sourceBundleIdentifier: app.bundleIdentifier)))
            }
        }

        guard event.inputKind == .link else { return items }
        var seen: Set<DomainName> = []
        for host in event.hosts {
            guard let name = DomainName(host), seen.insert(name).inserted else { continue }
            func isRuleForSite(_ rule: Rule) -> Bool { rule.domain.flatMap(DomainName.init) == name }

            if let rule = rules.first(where: { $0.sourceBundleIdentifier == nil && isRuleForSite($0) }), let domain = rule.domain {
                items.append(RecentRuleShortcut(title: "Edit Rule for \(domain)…", action: .editDomainRule(rule.id)))
            } else {
                items.append(RecentRuleShortcut(title: "New Rule for \(host)…", action: .newDomainRule(domain: host)))
            }

            guard let app else { continue }
            if let rule = rules.first(where: { isRule($0, forApp: app.bundleIdentifier) && isRuleForSite($0) }), let domain = rule.domain {
                items.append(RecentRuleShortcut(
                    title: "Edit Rule for \(app.name) and \(domain)…", action: .editAppAndDomainRule(rule.id)))
            } else {
                items.append(RecentRuleShortcut(
                    title: "New Rule for \(app.name) and \(host)…",
                    action: .newAppAndDomainRule(sourceBundleIdentifier: app.bundleIdentifier, domain: host)))
            }
        }
        return items
    }

    private static func same(_ lhs: String, _ rhs: String) -> Bool {
        lhs.caseInsensitiveCompare(rhs) == .orderedSame
    }
}
