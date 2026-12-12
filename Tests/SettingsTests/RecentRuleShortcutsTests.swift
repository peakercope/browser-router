import Foundation
import RouterCore
import Testing
@testable import SettingsSupport

private func event(
    sourceName: String? = "Slack",
    source: String? = slackID,
    hosts: [String] = ["meet.google.com"],
    outcome: RoutingEvent.Outcome = .opened,
    inputKind: RoutingInputKind = .link
) -> RoutingEvent {
    RoutingEvent(
        date: Date(timeIntervalSince1970: 1_800_000_000), sourceName: sourceName, sourceBundleIdentifier: source,
        browserIdentifier: edgeID, browserName: "Microsoft Edge", reason: "rule", hosts: hosts, outcome: outcome,
        inputKind: inputKind, urlCount: hosts.count,
        detection: .init(senderPID: 4242, method: source == nil ? nil : .senderIsApplication,
                         confidence: source == nil ? nil : .high, resolutionSummary: source == nil ? "unknown: x" : "identified"),
        timings: .init(decision: .milliseconds(1), launchRequested: .milliseconds(2)))
}

private func shortcuts(_ event: RoutingEvent, _ config: AppConfiguration = AppConfiguration()) -> [RecentRuleShortcut] {
    RecentRuleShortcuts.items(for: event, configuration: config, routerBundleIdentifier: routerID)
}

@Suite("RecentRuleShortcuts")
struct RecentRuleShortcutsTests {
    // MARK: App item

    @Test func newRuleForTheAppAndForEachHostTheSiteAndTheAppAndSite() {
        let items = shortcuts(event(hosts: ["meet.google.com", "zoom.us"]))
        #expect(items.map(\.title) == [
            "New Rule for Slack…",
            "New Rule for meet.google.com…", "New Rule for Slack and meet.google.com…",
            "New Rule for zoom.us…", "New Rule for Slack and zoom.us…",
        ])
        #expect(items.map(\.action) == [
            .newAppRule(sourceBundleIdentifier: slackID),
            .newDomainRule(domain: "meet.google.com"),
            .newAppAndDomainRule(sourceBundleIdentifier: slackID, domain: "meet.google.com"),
            .newDomainRule(domain: "zoom.us"),
            .newAppAndDomainRule(sourceBundleIdentifier: slackID, domain: "zoom.us"),
        ])
    }

    @Test func existingAppRuleGivesEdit() {
        let rule = Rule(sourceBundleIdentifier: slackID.uppercased(), targetBrowserIdentifier: edgeID, isEnabled: false)
        let items = shortcuts(event(hosts: []), AppConfiguration(rules: [rule]))
        #expect(items.map(\.title) == ["Edit Rule for Slack…"])
        #expect(items.map(\.action) == [.editAppRule(rule.id)])
    }

    @Test func duplicateAppRulesEditTheFirstOne() {
        let first = Rule(sourceBundleIdentifier: slackID, targetBrowserIdentifier: edgeID)
        let second = Rule(sourceBundleIdentifier: slackID, targetBrowserIdentifier: safariID)
        let items = shortcuts(event(hosts: []), AppConfiguration(rules: [first, second]))
        #expect(items.map(\.action) == [.editAppRule(first.id)])
    }

    @Test func appWithoutNameUsesItsBundleID() {
        let items = shortcuts(event(sourceName: nil, hosts: []))
        #expect(items.map(\.title) == ["New Rule for \(slackID)…"])
    }

    @Test func neverForBrowserRouter() {
        let items = shortcuts(event(sourceName: "Browser Router", source: routerID.uppercased()))
        #expect(items.map(\.action) == [.newDomainRule(domain: "meet.google.com")])
    }

    @Test func unknownSenderGetsHostItemsOnly() {
        let items = shortcuts(event(sourceName: nil, source: nil, hosts: ["meet.google.com"]))
        #expect(items.map(\.action) == [.newDomainRule(domain: "meet.google.com")])
    }

    // MARK: Host items

    @Test func existingDomainRuleWithTheSameCanonicalDomainGivesEdit() {
        let rule = Rule(domain: "Meet.Google.com.", targetBrowserIdentifier: edgeID, isEnabled: false)
        let items = shortcuts(event(sourceName: nil, source: nil), AppConfiguration(domainRules: [rule]))
        #expect(items.map(\.title) == ["Edit Rule for Meet.Google.com.…"])
        #expect(items.map(\.action) == [.editDomainRule(rule.id)])
    }

    @Test func unicodeHostMatchesAPunycodeRule() {
        let rule = Rule(domain: "xn--bcher-kva.de", targetBrowserIdentifier: edgeID)
        let items = shortcuts(event(sourceName: nil, source: nil, hosts: ["bücher.de"]), AppConfiguration(domainRules: [rule]))
        #expect(items.map(\.action) == [.editDomainRule(rule.id)])
    }

    @Test func aMoreGeneralRuleStillGivesNew() {
        let general = Rule(domain: "google.com", targetBrowserIdentifier: edgeID)
        let items = shortcuts(event(sourceName: nil, source: nil), AppConfiguration(domainRules: [general]))
        #expect(items.map(\.title) == ["New Rule for meet.google.com…"])
        #expect(items.map(\.action) == [.newDomainRule(domain: "meet.google.com")])
    }

    @Test func hostIsPrefilledExactlyAsShown() {
        let items = shortcuts(event(sourceName: nil, source: nil, hosts: ["bücher.de"]))
        #expect(items.map(\.action) == [.newDomainRule(domain: "bücher.de")])
        #expect(items.map(\.title) == ["New Rule for bücher.de…"])
    }

    @Test func repeatedHostsGiveOneItem() {
        let items = shortcuts(event(sourceName: nil, source: nil, hosts: ["zoom.us", "zoom.us", "xn--bcher-kva.de", "bücher.de"]))
        #expect(items.map(\.action) == [.newDomainRule(domain: "zoom.us"), .newDomainRule(domain: "xn--bcher-kva.de")])
    }

    @Test func hostsThatCannotBeADomainRuleGetNoItem() {
        let items = shortcuts(event(sourceName: nil, source: nil, hosts: ["192.168.1.10", "?", "localhost"]))
        #expect(items.map(\.action) == [.newDomainRule(domain: "localhost")])
    }

    // MARK: No items

    @Test func rejectedInputGetsNoItems() {
        let rejected = event(sourceName: nil, source: nil, hosts: [], outcome: .rejected("unsupported scheme"))
        #expect(shortcuts(rejected).isEmpty)
        // Even if a rejected event ever carried a source or hosts.
        #expect(shortcuts(event(outcome: .rejected("unsupported scheme"))).isEmpty)
    }

    @Test func htmlFileFromAnUnknownSenderGetsNoItems() {
        let file = event(sourceName: nil, source: nil, hosts: ["local file (.html)"], inputKind: .htmlFile)
        #expect(shortcuts(file).isEmpty)
    }

    @Test func htmlFileFromAKnownSenderGetsTheAppItemOnly() {
        let file = event(hosts: ["local file (.html)"], inputKind: .htmlFile)
        #expect(shortcuts(file).map(\.action) == [.newAppRule(sourceBundleIdentifier: slackID)])
    }

    @Test(arguments: [
        RoutingEvent.Outcome.openedAlternative, .copied, .cancelled, .failed("Launch failed"),
    ])
    func otherOutcomesStillGetItems(_ outcome: RoutingEvent.Outcome) {
        #expect(shortcuts(event(outcome: outcome)).count == 3)
    }

    // MARK: Which rule gives Edit

    @Test func eachItemLooksOnlyAtRulesOfItsOwnKind() {
        let appAndSite = Rule(sourceBundleIdentifier: slackID, domain: "meet.google.com", targetBrowserIdentifier: edgeID)
        let items = shortcuts(event(), AppConfiguration(routingRules: [appAndSite]))
        #expect(items.map(\.action) == [
            .newAppRule(sourceBundleIdentifier: slackID),  // the rule has a site: not a rule for Slack alone
            .newDomainRule(domain: "meet.google.com"),  // the rule has an app: not a rule for any app
            .editAppAndDomainRule(appAndSite.id),
        ])

        let app = Rule(sourceBundleIdentifier: slackID, targetBrowserIdentifier: edgeID)
        let site = Rule(domain: "meet.google.com", targetBrowserIdentifier: edgeID)
        let others = shortcuts(event(), AppConfiguration(routingRules: [app, site]))
        #expect(others.map(\.action) == [
            .editAppRule(app.id),
            .editDomainRule(site.id),
            .newAppAndDomainRule(sourceBundleIdentifier: slackID, domain: "meet.google.com"),
        ])
    }

    @Test func existingAppAndSiteRuleWithTheSameAppAndCanonicalSiteGivesEdit() {
        let rule = Rule(sourceBundleIdentifier: slackID.uppercased(), domain: "Meet.Google.com.", targetBrowserIdentifier: edgeID,
                        isEnabled: false)
        let items = shortcuts(event(), AppConfiguration(routingRules: [rule]))
        #expect(items.last?.title == "Edit Rule for Slack and Meet.Google.com.…")
        #expect(items.last?.action == .editAppAndDomainRule(rule.id))
    }

    @Test func duplicateAppAndSiteRulesEditTheFirstOne() {
        let first = Rule(sourceBundleIdentifier: slackID, domain: "meet.google.com", targetBrowserIdentifier: edgeID,
                         isEnabled: false)
        let second = Rule(sourceBundleIdentifier: slackID, domain: "meet.google.com", targetBrowserIdentifier: safariID)
        let items = shortcuts(event(), AppConfiguration(routingRules: [first, second]))
        #expect(items.last?.action == .editAppAndDomainRule(first.id))
    }

    @Test func anAppAndSiteRuleForAnotherAppOrAMoreGeneralSiteStillGivesNew() {
        let otherApp = Rule(sourceBundleIdentifier: "com.microsoft.VSCode", domain: "meet.google.com", targetBrowserIdentifier: edgeID)
        let general = Rule(sourceBundleIdentifier: slackID, domain: "google.com", targetBrowserIdentifier: edgeID)
        let items = shortcuts(event(), AppConfiguration(routingRules: [otherApp, general]))
        #expect(items.last?.title == "New Rule for Slack and meet.google.com…")
        #expect(items.last?.action == .newAppAndDomainRule(sourceBundleIdentifier: slackID, domain: "meet.google.com"))
    }

    @Test func unicodeHostMatchesAPunycodeAppAndSiteRule() {
        let rule = Rule(sourceBundleIdentifier: slackID, domain: "xn--bcher-kva.de", targetBrowserIdentifier: edgeID)
        let items = shortcuts(event(hosts: ["bücher.de"]), AppConfiguration(routingRules: [rule]))
        #expect(items.last?.action == .editAppAndDomainRule(rule.id))
    }

    @Test func appAndHostArePrefilledExactlyAsShown() {
        let items = shortcuts(event(sourceName: nil, hosts: ["bücher.de"]))
        #expect(items.last?.title == "New Rule for \(slackID) and bücher.de…")
        #expect(items.last?.action == .newAppAndDomainRule(sourceBundleIdentifier: slackID, domain: "bücher.de"))
    }

    @Test func repeatedHostsGiveOnePairAndUnusableHostsNone() {
        let items = shortcuts(event(hosts: ["zoom.us", "ZOOM.us", "192.168.1.10", "?"]))
        #expect(items.map(\.action) == [
            .newAppRule(sourceBundleIdentifier: slackID),
            .newDomainRule(domain: "zoom.us"),
            .newAppAndDomainRule(sourceBundleIdentifier: slackID, domain: "zoom.us"),
        ])
    }

    @Test func noAppAndSiteItemsForAnUnknownSenderOrBrowserRouter() {
        let rules = AppConfiguration(routingRules: [
            Rule(sourceBundleIdentifier: routerID, domain: "meet.google.com", targetBrowserIdentifier: edgeID),
        ])
        #expect(shortcuts(event(sourceName: nil, source: nil), rules).map(\.action) == [.newDomainRule(domain: "meet.google.com")])
        #expect(shortcuts(event(sourceName: "Browser Router", source: routerID), rules).map(\.action) == [
            .newDomainRule(domain: "meet.google.com"),
        ])
    }
}
