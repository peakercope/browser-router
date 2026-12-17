import Foundation
import Testing
@testable import RouterCore

private let slackID = "com.tinyspeck.slackmacgap"
private let mailID = "com.apple.mail"
private let safari = "com.apple.Safari"
private let names = [slackID: "Slack", mailID: "Mail"]

private func rule(app: String? = nil, site: String? = nil, enabled: Bool = true) -> Rule {
    Rule(sourceBundleIdentifier: app, domain: site, targetBrowserIdentifier: safari, isEnabled: enabled)
}

/// The rows in check order as "app · site", with app names from `names` and the site as entered.
private func rows(_ rules: [Rule]) -> [String] {
    RuleOrder.sorted(rules) { names[$0] }.map { rule in
        "\(rule.sourceBundleIdentifier.map { names[$0] ?? $0 } ?? "any app") · \(rule.domain ?? "any website")"
    }
}

@Suite("RuleOrder")
struct RuleOrderTests {
    @Test func familiesAreSortedAlphabeticallyWithLongerSitesFirst() {
        let rules = [
            rule(site: "zoom.us"), rule(site: "google.com"), rule(site: "meet.google.com"), rule(site: "Apple.com"),
            rule(site: "docs.google.com"), rule(site: "www.apple.com"), rule(site: "mail.yahoo.com"),
        ]
        #expect(rows(rules) == [
            "any app · www.apple.com", "any app · Apple.com",
            "any app · docs.google.com", "any app · meet.google.com", "any app · google.com",
            "any app · mail.yahoo.com",  // no yahoo.com rule: its own family
            "any app · zoom.us",
        ])
    }

    @Test func moreLabelsComeBeforeAlphabeticalOrderInAFamily() {
        let rules = [rule(site: "example.com"), rule(site: "a.example.com"), rule(site: "z.y.example.com")]
        #expect(rows(rules) == ["any app · z.y.example.com", "any app · a.example.com", "any app · example.com"])
    }

    @Test func aFamilyRootThatIsOnlyADisabledRuleStillGroupsItsFamily() {
        let children = [rule(site: "kayak.com"), rule(site: "meet.google.com"), rule(site: "zoom.us"),
                        rule(site: "docs.google.com")]
        #expect(rows(children + [rule(site: "google.com", enabled: false)]) == [
            "any app · docs.google.com", "any app · meet.google.com", "any app · google.com",
            "any app · kayak.com", "any app · zoom.us",
        ])
        // Without the root, each child is its own family.
        #expect(rows(children) == [
            "any app · docs.google.com", "any app · kayak.com", "any app · meet.google.com", "any app · zoom.us",
        ])
    }

    @Test func forTheSameSiteRulesWithAnAppComeFirstByAppName() {
        let rules = [rule(site: "github.com"), rule(app: slackID, site: "github.com"),
                     rule(app: mailID, site: "github.com"), rule(app: "com.zzz.tool", site: "github.com")]
        #expect(rows(rules) == [
            "com.zzz.tool · github.com",  // no name: its bundle ID
            "Mail · github.com", "Slack · github.com", "any app · github.com",
        ])
    }

    @Test func invalidSitesComeAfterValidSitesInFileOrder() {
        let rules = [rule(app: slackID), rule(site: "not a site"), rule(site: "github.com"), rule(site: ""),
                     rule(app: slackID, site: "a/b"), rule(app: mailID)]
        #expect(rows(rules) == [
            "any app · github.com",
            "any app · not a site", "any app · ", "Slack · a/b",
            "Mail · any website", "Slack · any website",
        ])
    }

    @Test func rulesWithoutASiteAreSortedByAppNameOrBundleID() {
        let rules = [rule(app: slackID), rule(app: "com.zzz.unknown"), rule(), rule(app: mailID),
                     rule(app: "com.aaa.noname")]
        #expect(rows(rules) == [
            "com.aaa.noname · any website", "com.zzz.unknown · any website",
            "Mail · any website", "Slack · any website",
            "any app · any website",  // no condition: last
        ])
    }

    @Test func rulesForTheSameAppAndSiteKeepTheirFileOrder() {
        let anyFirst = rule(site: "github.com")
        // Slack spelled in capitals first; the name closure only knows the usual spelling.
        let slackFirst = rule(app: slackID.uppercased(), site: "github.com")
        let anySecond = rule(site: "github.com")
        let mail = rule(app: mailID, site: "github.com")
        let slackSecond = rule(app: slackID, site: "github.com")
        let slackAppFirst = rule(app: slackID.uppercased())
        let slackAppSecond = rule(app: slackID)
        let rules = [anyFirst, slackFirst, anySecond, mail, slackSecond, slackAppFirst, slackAppSecond]
        // Both spellings are one app named Slack, so Mail comes first and the Slack rules stay together.
        #expect(RuleOrder.sorted(rules) { names[$0] }.map(\.id)
            == [mail, slackFirst, slackSecond, anyFirst, anySecond, slackAppFirst, slackAppSecond].map(\.id))
    }

    @Test func anEmptyListStaysEmpty() {
        #expect(RuleOrder.sorted([]) { names[$0] }.isEmpty)
    }

    // MARK: Row order is check order

    private static let links = ["https://github.com/x", "https://api.github.com/x", "https://gist.github.com/y",
                                "https://www.gist.github.com/z", "https://example.com/"]
    private static let senders: [SourceResolution] = [
        .identified(SourceApplication(bundleIdentifier: slackID, name: "Slack", bundlePath: "/Applications/Slack.app",
                                      matchedPID: 1), method: .senderIsApplication, confidence: .high),
        .identified(SourceApplication(bundleIdentifier: mailID, name: "Mail", bundlePath: "/System/Applications/Mail.app",
                                      matchedPID: 2), method: .senderIsApplication, confidence: .high),
        .identified(SourceApplication(bundleIdentifier: slackID, name: "Slack", bundlePath: "/Applications/Slack.app",
                                      matchedPID: 3), method: .senderAncestorApplication, confidence: .medium),
        .unknown(reason: "Sender exited"),
    ]

    /// Every order of `items`.
    private static func permutations<T>(_ items: [T]) -> [[T]] {
        guard let first = items.first else { return [[]] }
        return permutations(Array(items.dropFirst())).flatMap { rest in
            (0...rest.count).map { index in
                var order = rest
                order.insert(first, at: index)
                return order
            }
        }
    }

    /// Whether a row matches a link from a sender, as the engine applies a rule.
    private static func matches(_ rule: Rule, host: DomainName, eligibleSource: String?) -> Bool {
        guard rule.isEnabled, rule.sourceBundleIdentifier != nil || rule.domain != nil else { return false }
        if rule.sourceBundleIdentifier != nil {
            guard let eligibleSource, rule.matches(sourceBundleIdentifier: eligibleSource) else { return false }
        }
        if rule.domain != nil, rule.domainName?.covers(host) != true { return false }
        return true
    }

    /// For the example rules in every file order, each with every rule disabled in turn, and for every
    /// link and sender: the first matching row from the top is the rule the engine uses.
    @Test func theFirstMatchingRowIsTheEnginesChoice() {
        let engine = RoutingEngine(routerBundleIdentifier: "com.peakercope.BrowserRouter")
        let example = UnifiedRulesExample.rules
        let variants = [example] + example.indices.map { disabled in
            example.enumerated().map { index, rule in
                var copy = rule
                if index == disabled { copy.isEnabled = false }
                return copy
            }
        }
        var checked = 0
        for variant in variants {
            for rules in Self.permutations(variant) {
                let configuration = AppConfiguration(
                    routingEnabled: true, fallbackBrowserIdentifier: safari, matchAncestorApplications: false,
                    routingRules: rules)
                let order = RuleOrder.sorted(rules) { names[$0] }
                for link in Self.links {
                    let url = URL(string: link)!
                    let host = DomainName(url.host(percentEncoded: false)!)!
                    for sender in Self.senders {
                        let decision = engine.decide(
                            resolution: sender, urls: [url], configuration: configuration,
                            availability: FakeAvailability(installed: UnifiedRulesExample.installed))
                        let chosen: UUID? = switch decision.reason {
                        case let .ruleMatched(id), let .domainRuleMatched(id), let .appAndDomainRuleMatched(id): id
                        default: nil
                        }
                        let eligible = RoutingEngine.eligibleSource(of: sender, configuration: configuration)
                        let firstRow = order.first { Self.matches($0, host: host, eligibleSource: eligible) }
                        #expect(firstRow?.id == chosen, "\(link) from \(sender) with \(rows(rules))")
                        checked += 1
                    }
                }
            }
        }
        #expect(checked == 5 * 24 * Self.links.count * Self.senders.count)
    }
}
