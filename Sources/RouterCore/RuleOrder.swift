import Foundation

/// The order in which rules are shown, in the Rules table and the menu: their check order.
///
/// 1. Rules with a valid site, grouped by family: the shortest rule site that covers the rule's
///    site, among all rules (disabled ones included). Families are sorted alphabetically.
/// 2. Inside a family: more labels first, then alphabetically; for the same site, rules with an app
///    (by app name) before rules for any app; duplicates in file order.
/// 3. Rules with an invalid site, in file order.
/// 4. Rules without a site, by app name; a rule with neither an app nor a site last.
///
/// Rules that can match the same link are in one family with the more specific one first, so the
/// first enabled row from the top that matches a link is the rule the engine uses (unless the URLs
/// of one event have different winners). App names only order rules that can never compete.
public enum RuleOrder {
    /// `rules` in check order. `appName` returns the name of the app with a bundle ID, or `nil`, in
    /// which case the bundle ID is used. Rules for the same app (bundle IDs compared ignoring case)
    /// keep their file order.
    public static func sorted(_ rules: [Rule], appName: (String) -> String?) -> [Rule] {
        let sites = rules.map(\.domainName)
        let allSites = sites.compactMap { $0 }

        // One name per app, so rules for the same app stay together: the first name `appName` gives
        // for any spelling of its bundle ID, otherwise its first spelling in the file.
        var names: [String: String] = [:]
        let ids = rules.compactMap(\.sourceBundleIdentifier)
        for id in ids where names[id.lowercased()] == nil { names[id.lowercased()] = appName(id) }
        for id in ids where names[id.lowercased()] == nil { names[id.lowercased()] = id }

        let keys = rules.indices.map { index -> Key in
            let rule = rules[index]
            let place: Key.Place
            if let site = sites[index] {
                let family = allSites.filter { $0.covers(site) }.min { labelCount($0) < labelCount($1) } ?? site
                place = .site(family: family.canonical, labels: labelCount(site), site: site.canonical)
            } else if rule.domain != nil {
                place = .invalidSite
            } else {
                place = .noSite
            }
            let app = rule.sourceBundleIdentifier.map { id in
                (id: id.lowercased(), name: names[id.lowercased()] ?? id)
            }
            return Key(place: place, app: app, index: index)
        }
        return keys.sorted(by: precedes).map { rules[$0.index] }
    }

    private struct Key {
        enum Place {
            case site(family: String, labels: Int, site: String)
            case invalidSite
            case noSite

            var rank: Int {
                switch self {
                case .site: 0
                case .invalidSite: 1
                case .noSite: 2
                }
            }
        }

        let place: Place
        /// The lowercased bundle ID and the app's name; `nil` for any app.
        let app: (id: String, name: String)?
        /// The position in the file.
        let index: Int
    }

    private static func precedes(_ lhs: Key, _ rhs: Key) -> Bool {
        switch (lhs.place, rhs.place) {
        case let (.site(lhsFamily, lhsLabels, lhsSite), .site(rhsFamily, rhsLabels, rhsSite)):
            if lhsFamily != rhsFamily { return lhsFamily < rhsFamily }
            if lhsLabels != rhsLabels { return lhsLabels > rhsLabels }
            if lhsSite != rhsSite { return lhsSite < rhsSite }
            return appPrecedes(lhs, rhs)
        case (.invalidSite, .invalidSite):
            return lhs.index < rhs.index
        case (.noSite, .noSite):
            return appPrecedes(lhs, rhs)
        default:
            return lhs.place.rank < rhs.place.rank
        }
    }

    /// Rules with an app before rules for any app; apps by name, then bundle ID; then file order.
    private static func appPrecedes(_ lhs: Key, _ rhs: Key) -> Bool {
        switch (lhs.app, rhs.app) {
        case let (lhsApp?, rhsApp?) where lhsApp.id != rhsApp.id:
            switch lhsApp.name.localizedStandardCompare(rhsApp.name) {
            case .orderedAscending: return true
            case .orderedDescending: return false
            case .orderedSame: return lhsApp.id < rhsApp.id
            }
        case (_?, nil):
            return true
        case (nil, _?):
            return false
        default:
            return lhs.index < rhs.index
        }
    }

    private static func labelCount(_ name: DomainName) -> Int {
        name.canonical.split(separator: ".").count
    }
}
