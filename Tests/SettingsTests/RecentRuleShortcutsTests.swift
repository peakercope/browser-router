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

    @Test func newRuleForTheAppAndEachHost() {
        let items = shortcuts(event(hosts: ["meet.google.com", "zoom.us"]))
        #expect(items.map(\.title) == [
            "New Rule for Slack…", "New Rule for meet.google.com…", "New Rule for zoom.us…",
        ])
        #expect(items.map(\.action) == [
            .newAppRule(sourceBundleIdentifier: slackID),
            .newDomainRule(domain: "meet.google.com"),
            .newDomainRule(domain: "zoom.us"),
        ])
    }

    @Test func existingAppRuleGivesEdit() {
        let rule = RoutingRule(sourceBundleIdentifier: slackID.uppercased(), targetBrowserIdentifier: edgeID, isEnabled: false)
        let items = shortcuts(event(hosts: []), AppConfiguration(rules: [rule]))
        #expect(items.map(\.title) == ["Edit Rule for Slack…"])
        #expect(items.map(\.action) == [.editAppRule(rule.id)])
    }

    @Test func duplicateAppRulesEditTheFirstOne() {
        let first = RoutingRule(sourceBundleIdentifier: slackID, targetBrowserIdentifier: edgeID)
        let second = RoutingRule(sourceBundleIdentifier: slackID, targetBrowserIdentifier: safariID)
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
        let rule = DomainRule(domain: "Meet.Google.com.", targetBrowserIdentifier: edgeID, isEnabled: false)
        let items = shortcuts(event(sourceName: nil, source: nil), AppConfiguration(domainRules: [rule]))
        #expect(items.map(\.title) == ["Edit Rule for Meet.Google.com.…"])
        #expect(items.map(\.action) == [.editDomainRule(rule.id)])
    }

    @Test func unicodeHostMatchesAPunycodeRule() {
        let rule = DomainRule(domain: "xn--bcher-kva.de", targetBrowserIdentifier: edgeID)
        let items = shortcuts(event(sourceName: nil, source: nil, hosts: ["bücher.de"]), AppConfiguration(domainRules: [rule]))
        #expect(items.map(\.action) == [.editDomainRule(rule.id)])
    }

    @Test func aMoreGeneralRuleStillGivesNew() {
        let general = DomainRule(domain: "google.com", targetBrowserIdentifier: edgeID)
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
        #expect(shortcuts(event(outcome: outcome)).count == 2)
    }
}
