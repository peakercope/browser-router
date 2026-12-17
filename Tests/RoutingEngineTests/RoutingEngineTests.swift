import Foundation
import Testing
@testable import RouterCore

/// Fake LaunchServices view: a fixed set of installed bundle IDs.
struct FakeAvailability: BrowserAvailability {
    var installed: Set<String>
    func isInstalled(bundleIdentifier: String) -> Bool { installed.contains(bundleIdentifier) }
}

private let router = "com.peakercope.BrowserRouter"
private let safari = "com.apple.Safari"
private let edge = "com.microsoft.edgemac"
private let chrome = "com.google.Chrome"
private let slackID = "com.tinyspeck.slackmacgap"
private let codeID = "com.microsoft.VSCode"
private let firefox = "org.mozilla.firefox"
/// An ordinary link that no domain rule in these tests matches.
private let link = url("https://example.org/page")

private func url(_ string: String) -> URL {
    URL(string: string)!
}

private func app(_ id: String, name: String = "App") -> SourceApplication {
    SourceApplication(bundleIdentifier: id, name: name, bundlePath: "/Applications/\(name).app", matchedPID: 100)
}

private func identified(
    _ id: String, method: DetectionMethod = .senderIsApplication, confidence: DetectionConfidence = .high
) -> SourceResolution {
    .identified(app(id), method: method, confidence: confidence)
}

private func config(
    rules: [Rule] = [], domainRules: [Rule] = [], fallback: String = safari,
    routingEnabled: Bool = true, matchAncestors: Bool = false
) -> AppConfiguration {
    AppConfiguration(
        routingEnabled: routingEnabled, fallbackBrowserIdentifier: fallback,
        matchAncestorApplications: matchAncestors, rules: rules, domainRules: domainRules)
}

@Suite("RoutingEngine")
struct RoutingEngineTests {
    let engine = RoutingEngine(routerBundleIdentifier: router)
    let everything = FakeAvailability(installed: [safari, edge, chrome])

    @Test func matchingRuleOpensTargetBrowser() {
        let rule = Rule(sourceBundleIdentifier: slackID, targetBrowserIdentifier: edge)
        let decision = engine.decide(resolution: identified(slackID), urls: [link], configuration: config(rules: [rule]),
                                     availability: everything)
        #expect(decision.outcome == .open(browserIdentifier: edge))
        #expect(decision.reason == .ruleMatched(ruleID: rule.id))
        #expect(decision.source?.bundleIdentifier == slackID)
    }

    @Test func disabledRuleIsSkipped() {
        let rule = Rule(sourceBundleIdentifier: slackID, targetBrowserIdentifier: edge, isEnabled: false)
        let decision = engine.decide(resolution: identified(slackID), urls: [link], configuration: config(rules: [rule]),
                                     availability: everything)
        #expect(decision.outcome == .open(browserIdentifier: safari))
        #expect(decision.reason == .noMatchingRule)
    }

    @Test func disabledRuleDoesNotShadowLaterEnabledRule() {
        let disabled = Rule(sourceBundleIdentifier: slackID, targetBrowserIdentifier: chrome, isEnabled: false)
        let enabled = Rule(sourceBundleIdentifier: slackID, targetBrowserIdentifier: edge)
        let decision = engine.decide(resolution: identified(slackID), urls: [link], configuration: config(rules: [disabled, enabled]),
                                     availability: everything)
        #expect(decision.outcome == .open(browserIdentifier: edge))
    }

    @Test func noRuleForSourceUsesFallback() {
        let rule = Rule(sourceBundleIdentifier: slackID, targetBrowserIdentifier: edge)
        let decision = engine.decide(resolution: identified("com.example.Other"), urls: [link], configuration: config(rules: [rule]),
                                     availability: everything)
        #expect(decision.outcome == .open(browserIdentifier: safari))
        #expect(decision.reason == .noMatchingRule)
    }

    @Test func unknownSourceUsesFallbackEvenWithRules() {
        let rule = Rule(sourceBundleIdentifier: slackID, targetBrowserIdentifier: edge)
        let decision = engine.decide(resolution: .unknown(reason: "Sender exited"), urls: [link], configuration: config(rules: [rule]),
                                     availability: everything)
        #expect(decision.outcome == .open(browserIdentifier: safari))
        #expect(decision.reason == .sourceUnknown("Sender exited"))
        #expect(decision.source == nil)
    }

    @Test func ambiguousSourceUsesFallback() {
        let decision = engine.decide(resolution: .ambiguous(reason: "loop"), urls: [link], configuration: config(),
                                     availability: everything)
        #expect(decision.outcome == .open(browserIdentifier: safari))
        #expect(decision.reason == .sourceAmbiguous("loop"))
    }

    @Test func fallbackBrowserIsConfigurable() {
        let decision = engine.decide(resolution: .unknown(reason: "x"), urls: [link], configuration: config(fallback: chrome),
                                     availability: everything)
        #expect(decision.outcome == .open(browserIdentifier: chrome))
    }

    @Test func missingTargetBrowserOffersFallbackAsAlternative() {
        let rule = Rule(sourceBundleIdentifier: slackID, targetBrowserIdentifier: edge)
        let decision = engine.decide(resolution: identified(slackID), urls: [link], configuration: config(rules: [rule], fallback: chrome),
                                     availability: FakeAvailability(installed: [safari, chrome]))
        #expect(decision.outcome == .browserUnavailable(intended: edge, alternative: chrome))
        #expect(decision.reason == .ruleMatched(ruleID: rule.id))
    }

    @Test func missingFallbackOffersSafariAsAlternative() {
        let decision = engine.decide(resolution: .unknown(reason: "x"), urls: [link], configuration: config(fallback: chrome),
                                     availability: FakeAvailability(installed: [safari]))
        #expect(decision.outcome == .browserUnavailable(intended: chrome, alternative: safari))
    }

    @Test func missingTargetAndFallbackOffersSafari() {
        let rule = Rule(sourceBundleIdentifier: slackID, targetBrowserIdentifier: edge)
        let decision = engine.decide(resolution: identified(slackID), urls: [link], configuration: config(rules: [rule], fallback: chrome),
                                     availability: FakeAvailability(installed: [safari]))
        #expect(decision.outcome == .browserUnavailable(intended: edge, alternative: safari))
    }

    @Test func nothingInstalledHasNoAlternative() {
        let decision = engine.decide(resolution: .unknown(reason: "x"), urls: [link], configuration: config(),
                                     availability: FakeAvailability(installed: []))
        #expect(decision.outcome == .browserUnavailable(intended: safari, alternative: nil))
    }

    @Test func missingSafariFallbackWithNoOtherOptionHasNoAlternative() {
        // Intended == fallback == Safari: the alternative must differ from the intended browser.
        let decision = engine.decide(resolution: .unknown(reason: "x"), urls: [link], configuration: config(fallback: safari),
                                     availability: FakeAvailability(installed: [edge]))
        #expect(decision.outcome == .browserUnavailable(intended: safari, alternative: nil))
    }

    @Test func routingDisabledGloballyUsesFallback() {
        let rule = Rule(sourceBundleIdentifier: slackID, targetBrowserIdentifier: edge)
        let decision = engine.decide(resolution: identified(slackID),
                                     urls: [link], configuration: config(rules: [rule], routingEnabled: false),
                                     availability: everything)
        #expect(decision.outcome == .open(browserIdentifier: safari))
        #expect(decision.reason == .routingDisabled)
    }

    @Test func ancestorMatchIsBlockedByDefault() {
        let rule = Rule(sourceBundleIdentifier: codeID, targetBrowserIdentifier: edge)
        let decision = engine.decide(
            resolution: identified(codeID, method: .senderAncestorApplication, confidence: .medium),
            urls: [link], configuration: config(rules: [rule]), availability: everything)
        #expect(decision.outcome == .open(browserIdentifier: safari))
        #expect(decision.reason == .ancestorMatchingDisabled)
    }

    @Test func ancestorMatchIsAllowedWhenOptedIn() {
        let rule = Rule(sourceBundleIdentifier: codeID, targetBrowserIdentifier: edge)
        let decision = engine.decide(
            resolution: identified(codeID, method: .senderAncestorApplication, confidence: .medium),
            urls: [link], configuration: config(rules: [rule], matchAncestors: true), availability: everything)
        #expect(decision.outcome == .open(browserIdentifier: edge))
        #expect(decision.reason == .ruleMatched(ruleID: rule.id))
    }

    @Test func lowConfidenceNeverMatchesARule() {
        let rule = Rule(sourceBundleIdentifier: codeID, targetBrowserIdentifier: edge)
        let decision = engine.decide(
            resolution: identified(codeID, method: .senderAncestorApplication, confidence: .low),
            urls: [link], configuration: config(rules: [rule], matchAncestors: true), availability: everything)
        #expect(decision.outcome == .open(browserIdentifier: safari))
    }

    @Test func helperInsideBundleMatchesWithHighConfidence() {
        let rule = Rule(sourceBundleIdentifier: slackID, targetBrowserIdentifier: edge)
        let decision = engine.decide(
            resolution: identified(slackID, method: .senderInsideApplicationBundle, confidence: .high),
            urls: [link], configuration: config(rules: [rule]), availability: everything)
        #expect(decision.outcome == .open(browserIdentifier: edge))
    }

    @Test func firstOfDuplicateRulesWins() {
        let first = Rule(sourceBundleIdentifier: slackID, targetBrowserIdentifier: edge)
        let second = Rule(sourceBundleIdentifier: slackID, targetBrowserIdentifier: chrome)
        let decision = engine.decide(resolution: identified(slackID), urls: [link], configuration: config(rules: [first, second]),
                                     availability: everything)
        #expect(decision.outcome == .open(browserIdentifier: edge))
        #expect(decision.reason == .ruleMatched(ruleID: first.id))
    }

    @Test func bundleIdentifierMatchIsCaseInsensitive() {
        let rule = Rule(sourceBundleIdentifier: "COM.TinySpeck.SlackMacGap", targetBrowserIdentifier: edge)
        let decision = engine.decide(resolution: identified(slackID), urls: [link], configuration: config(rules: [rule]),
                                     availability: everything)
        #expect(decision.outcome == .open(browserIdentifier: edge))
    }

    @Test func targetEqualToRouterIsUnavailable() {
        let rule = Rule(sourceBundleIdentifier: slackID, targetBrowserIdentifier: router)
        let decision = engine.decide(resolution: identified(slackID), urls: [link], configuration: config(rules: [rule]),
                                     availability: FakeAvailability(installed: [safari, router]))
        #expect(decision.outcome == .browserUnavailable(intended: router, alternative: safari))
    }

    @Test func routerIsNeverOfferedAsAlternative() {
        let decision = engine.decide(resolution: .unknown(reason: "x"), urls: [link], configuration: config(fallback: router),
                                     availability: FakeAvailability(installed: [router]))
        #expect(decision.outcome == .browserUnavailable(intended: router, alternative: nil))
    }

    @Test func alternativeAfterLaunchFailurePrefersFallback() {
        let alternative = engine.alternative(to: edge, configuration: config(fallback: chrome), availability: everything)
        #expect(alternative == chrome)
    }

    @Test func alternativeAfterFallbackLaunchFailureIsSafari() {
        let alternative = engine.alternative(to: chrome, configuration: config(fallback: chrome), availability: everything)
        #expect(alternative == safari)
    }
}

/// Domain rules (R8–R12, D4). The fixture is the spec's example: domain rules
/// `meet.google.com → Chrome` and `google.com → Edge`, app rule Slack → Firefox, fallback Safari.
@Suite("RoutingEngine — domain rules")
struct RoutingEngineDomainRuleTests {
    let engine = RoutingEngine(routerBundleIdentifier: router)
    let everything = FakeAvailability(installed: [safari, edge, chrome, firefox])
    let meet = Rule(domain: "meet.google.com", targetBrowserIdentifier: chrome)
    let google = Rule(domain: "google.com", targetBrowserIdentifier: edge)
    let slack = Rule(sourceBundleIdentifier: slackID, targetBrowserIdentifier: firefox)

    var example: AppConfiguration { config(rules: [slack], domainRules: [meet, google]) }

    func decide(
        _ links: [String], from resolution: SourceResolution = identified(slackID),
        _ configuration: AppConfiguration? = nil, availability: FakeAvailability? = nil
    ) -> RoutingDecision {
        engine.decide(resolution: resolution, urls: links.map(url), configuration: configuration ?? example,
                      availability: availability ?? everything)
    }

    // MARK: The spec's example table (§5.2)

    @Test func mostSpecificDomainRuleWins() {
        let decision = decide(["https://meet.google.com/abc"])
        #expect(decision.outcome == .open(browserIdentifier: chrome))
        #expect(decision.reason == .domainRuleMatched(ruleID: meet.id))
        #expect(decision.source?.bundleIdentifier == slackID)
    }

    @Test func parentDomainRuleCoversOtherSubdomains() {
        let decision = decide(["https://docs.google.com/x"])
        #expect(decision.outcome == .open(browserIdentifier: edge))
        #expect(decision.reason == .domainRuleMatched(ruleID: google.id))
    }

    @Test func noDomainMatchUsesTheAppRule() {
        let decision = decide(["https://example.com"])
        #expect(decision.outcome == .open(browserIdentifier: firefox))
        #expect(decision.reason == .ruleMatched(ruleID: slack.id))
    }

    @Test func domainRulesMatchOnLabelBoundariesOnly() {
        let decision = decide(["https://notgoogle.com"])
        #expect(decision.outcome == .open(browserIdentifier: firefox))
        #expect(decision.reason == .ruleMatched(ruleID: slack.id))
    }

    @Test func domainRuleAppliesToAnUnknownSource() {
        let decision = decide(["https://meet.google.com"], from: .unknown(reason: "Sender exited"))
        #expect(decision.outcome == .open(browserIdentifier: chrome))
        #expect(decision.reason == .domainRuleMatched(ruleID: meet.id))
        #expect(decision.source == nil)
    }

    @Test func unknownSourceWithoutDomainMatchUsesTheFallback() {
        let decision = decide(["https://example.com"], from: .unknown(reason: "Sender exited"))
        #expect(decision.outcome == .open(browserIdentifier: safari))
        #expect(decision.reason == .sourceUnknown("Sender exited"))
    }

    @Test func mixedEventUsesTheAppRuleForEveryURL() {
        let decision = decide(["https://meet.google.com", "https://example.com"])
        #expect(decision.outcome == .open(browserIdentifier: firefox))
        #expect(decision.reason == .ruleMatched(ruleID: slack.id))
    }

    @Test func eventWithTwoDifferentDomainRulesUsesTheAppRule() {
        let decision = decide(["https://meet.google.com", "https://docs.google.com"])
        #expect(decision.outcome == .open(browserIdentifier: firefox))
        #expect(decision.reason == .ruleMatched(ruleID: slack.id))
    }

    @Test func routingDisabledIgnoresDomainRules() {
        let off = config(rules: [slack], domainRules: [meet, google], routingEnabled: false)
        let decision = decide(["https://meet.google.com"], off)
        #expect(decision.outcome == .open(browserIdentifier: safari))
        #expect(decision.reason == .routingDisabled)
    }

    @Test func unavailableDomainRuleBrowserPromptsWithoutFallingThroughToTheAppRule() {
        let decision = decide(["https://meet.google.com"], availability: FakeAvailability(installed: [safari, edge, firefox]))
        #expect(decision.outcome == .browserUnavailable(intended: chrome, alternative: safari))
        #expect(decision.reason == .domainRuleMatched(ruleID: meet.id))
    }

    // MARK: Whatever the source resolution (R9)

    @Test(arguments: [
        SourceResolution.unknown(reason: "Sender exited"),
        .ambiguous(reason: "Two candidates"),
        .identified(app(codeID), method: .senderAncestorApplication, confidence: .low),
        .identified(app(codeID), method: .senderAncestorApplication, confidence: .medium),
        .identified(app(codeID), method: .senderIsApplication, confidence: .high),
        .identified(app(slackID), method: .senderIsApplication, confidence: .high),
    ])
    func domainRuleAppliesWhateverTheSourceResolution(resolution: SourceResolution) {
        let decision = decide(["https://meet.google.com/x"], from: resolution)
        #expect(decision.outcome == .open(browserIdentifier: chrome))
        #expect(decision.reason == .domainRuleMatched(ruleID: meet.id))
        #expect(decision.source == resolution.application)
    }

    // MARK: Matching details (R4–R7)

    @Test func everyURLWithTheSameWinningRuleUsesIt() {
        let decision = decide(["https://meet.google.com/a", "http://MEET.google.com/b"])
        #expect(decision.reason == .domainRuleMatched(ruleID: meet.id))
    }

    @Test func disabledDomainRuleNeverMatchesAndDoesNotHideALessSpecificOne() {
        let disabledMeet = Rule(domain: "meet.google.com", targetBrowserIdentifier: chrome, isEnabled: false)
        let decision = decide(["https://meet.google.com"], config(rules: [slack], domainRules: [disabledMeet, google]))
        #expect(decision.outcome == .open(browserIdentifier: edge))
        #expect(decision.reason == .domainRuleMatched(ruleID: google.id))
    }

    @Test func mostSpecificWinsWhateverTheFileOrder() {
        let decision = decide(["https://meet.google.com"], config(domainRules: [google, meet]))
        #expect(decision.reason == .domainRuleMatched(ruleID: meet.id))
    }

    @Test func firstOfDuplicateDomainRulesWins() {
        let first = Rule(domain: "Meet.Google.com", targetBrowserIdentifier: chrome)
        let second = Rule(domain: "meet.google.com.", targetBrowserIdentifier: edge)
        let decision = decide(["https://meet.google.com"], config(domainRules: [first, second]))
        #expect(decision.outcome == .open(browserIdentifier: chrome))
        #expect(decision.reason == .domainRuleMatched(ruleID: first.id))
    }

    @Test func onlyTheHostIsCompared() {
        let decision = decide(["http://user:pw@meet.google.com:8443/google.com/path?host=docs.google.com#x"])
        #expect(decision.reason == .domainRuleMatched(ruleID: meet.id))
    }

    @Test func percentEncodedAndUnicodeHostsMatchAPunycodeRule() {
        let books = Rule(domain: "xn--bcher-kva.de", targetBrowserIdentifier: chrome)
        for link in ["https://B%C3%BCcher.DE/x", "https://bücher.de/x", "https://shop.xn--bcher-kva.de/"] {
            #expect(decide([link], config(domainRules: [books])).reason == .domainRuleMatched(ruleID: books.id))
        }
    }

    @Test func ruleWithAnInvalidDomainNeverMatches() {
        let wildcard = Rule(domain: "*.google.com", targetBrowserIdentifier: chrome)
        let decision = decide(["https://meet.google.com"], config(rules: [slack], domainRules: [wildcard]))
        #expect(decision.reason == .ruleMatched(ruleID: slack.id))
    }

    @Test func ipAddressHostsNeverMatch() {
        let local = Rule(domain: "localhost", targetBrowserIdentifier: chrome)
        let decision = decide(["https://127.0.0.1/", "https://[::1]/"], config(rules: [slack], domainRules: [local]))
        #expect(decision.reason == .ruleMatched(ruleID: slack.id))
    }

    @Test func singleLabelDomainRuleMatchesItsHost() {
        let local = Rule(domain: "localhost", targetBrowserIdentifier: chrome)
        let decision = decide(["http://localhost:3000/"], config(domainRules: [local]))
        #expect(decision.reason == .domainRuleMatched(ruleID: local.id))
    }

    @Test func domainRuleTargetingTheRouterIsUnavailable() {
        let loop = Rule(domain: "meet.google.com", targetBrowserIdentifier: router)
        let decision = decide(["https://meet.google.com"], config(rules: [slack], domainRules: [loop]))
        #expect(decision.outcome == .browserUnavailable(intended: router, alternative: safari))
        #expect(decision.reason == .domainRuleMatched(ruleID: loop.id))
    }

    // MARK: HTML files and empty input (R12)

    @Test(arguments: ["file:///Users/x/page.html", "file://localhost/Users/x/page.html"])
    func htmlFilesNeverMatchDomainRules(file: String) {
        let local = Rule(domain: "localhost", targetBrowserIdentifier: chrome)
        let decision = decide([file], config(rules: [slack], domainRules: [local]))
        #expect(decision.outcome == .open(browserIdentifier: firefox))
        #expect(decision.reason == .ruleMatched(ruleID: slack.id))
    }

    @Test func noURLsMeansNoDomainStep() {
        let decision = decide([])
        #expect(decision.reason == .ruleMatched(ruleID: slack.id))
    }

    // MARK: Summaries (A9)

    @Test func reasonSummariesKeepRuleAndAddDomainRule() {
        #expect(RoutingDecision.Reason.domainRuleMatched(ruleID: meet.id).summary == "domain rule")
        #expect(RoutingDecision.Reason.ruleMatched(ruleID: slack.id).summary == "rule")
    }
}

// MARK: - One list of rules

private let brave = "com.brave.Browser"
private let mailID = "com.apple.mail"

/// An example set of rules of every kind, with fixed identities for parameterized tests.
enum UnifiedRulesExample {
    static let slackAndGitHub = Rule(sourceBundleIdentifier: slackID, domain: "github.com", targetBrowserIdentifier: chrome)
    static let gist = Rule(domain: "gist.github.com", targetBrowserIdentifier: brave)
    static let gitHub = Rule(domain: "github.com", targetBrowserIdentifier: edge)
    static let slack = Rule(sourceBundleIdentifier: slackID, targetBrowserIdentifier: firefox)
    static let rules = [slackAndGitHub, gist, gitHub, slack]
    static let installed: Set<String> = [safari, edge, chrome, firefox, brave]
}

/// One row of the example table: links, sender, where they open and why.
struct UnifiedRulesExampleRow: Sendable, CustomTestStringConvertible {
    let name: String
    let links: [String]
    let resolution: SourceResolution
    var routingEnabled = true
    var installed = UnifiedRulesExample.installed
    let outcome: RoutingDecision.Outcome
    let reason: RoutingDecision.Reason
    var testDescription: String { name }
}

@Suite("RoutingEngine — one list of rules")
struct RoutingEngineUnifiedRuleTests {
    let engine = RoutingEngine(routerBundleIdentifier: router)

    func decide(
        _ links: [String], from resolution: SourceResolution = identified(slackID), rules: [Rule] = UnifiedRulesExample.rules,
        matchAncestors: Bool = false, routingEnabled: Bool = true, installed: Set<String> = UnifiedRulesExample.installed
    ) -> RoutingDecision {
        let configuration = AppConfiguration(
            routingEnabled: routingEnabled, fallbackBrowserIdentifier: safari, matchAncestorApplications: matchAncestors,
            routingRules: rules)
        return engine.decide(resolution: resolution, urls: links.map(url), configuration: configuration,
                             availability: FakeAvailability(installed: installed))
    }

    // MARK: The example table

    static let table: [UnifiedRulesExampleRow] = [
        UnifiedRulesExampleRow(name: "github.com from Slack", links: ["https://github.com/x"], resolution: identified(slackID),
                   outcome: .open(browserIdentifier: chrome), reason: .appAndDomainRuleMatched(ruleID: UnifiedRulesExample.slackAndGitHub.id)),
        UnifiedRulesExampleRow(name: "a subdomain from Slack", links: ["https://api.github.com/x"], resolution: identified(slackID),
                   outcome: .open(browserIdentifier: chrome), reason: .appAndDomainRuleMatched(ruleID: UnifiedRulesExample.slackAndGitHub.id)),
        UnifiedRulesExampleRow(name: "github.com from Mail", links: ["https://github.com/x"], resolution: identified(mailID),
                   outcome: .open(browserIdentifier: edge), reason: .domainRuleMatched(ruleID: UnifiedRulesExample.gitHub.id)),
        UnifiedRulesExampleRow(name: "a longer site wins over the app", links: ["https://gist.github.com/y"], resolution: identified(slackID),
                   outcome: .open(browserIdentifier: brave), reason: .domainRuleMatched(ruleID: UnifiedRulesExample.gist.id)),
        UnifiedRulesExampleRow(name: "another site from Slack", links: ["https://example.com"], resolution: identified(slackID),
                   outcome: .open(browserIdentifier: firefox), reason: .ruleMatched(ruleID: UnifiedRulesExample.slack.id)),
        UnifiedRulesExampleRow(name: "github.com from an unknown sender", links: ["https://github.com/x"],
                   resolution: .unknown(reason: "Sender exited"),
                   outcome: .open(browserIdentifier: edge), reason: .domainRuleMatched(ruleID: UnifiedRulesExample.gitHub.id)),
        UnifiedRulesExampleRow(name: "github.com from Slack via a parent process, option off", links: ["https://github.com/x"],
                   resolution: identified(slackID, method: .senderAncestorApplication, confidence: .medium),
                   outcome: .open(browserIdentifier: edge), reason: .domainRuleMatched(ruleID: UnifiedRulesExample.gitHub.id)),
        UnifiedRulesExampleRow(name: "another site from an unknown sender", links: ["https://example.com"],
                   resolution: .unknown(reason: "Sender exited"),
                   outcome: .open(browserIdentifier: safari), reason: .sourceUnknown("Sender exited")),
        UnifiedRulesExampleRow(name: "github.com and another site in one event", links: ["https://github.com", "https://example.com"],
                   resolution: identified(slackID),
                   outcome: .open(browserIdentifier: firefox), reason: .ruleMatched(ruleID: UnifiedRulesExample.slack.id)),
        UnifiedRulesExampleRow(name: "two sites with different winners in one event",
                   links: ["https://github.com", "https://gist.github.com"], resolution: identified(slackID),
                   outcome: .open(browserIdentifier: firefox), reason: .ruleMatched(ruleID: UnifiedRulesExample.slack.id)),
        UnifiedRulesExampleRow(name: "a local HTML file from Slack", links: ["file:///Users/x/page.html"], resolution: identified(slackID),
                   outcome: .open(browserIdentifier: firefox), reason: .ruleMatched(ruleID: UnifiedRulesExample.slack.id)),
        UnifiedRulesExampleRow(name: "github.com from Slack, Chrome not installed", links: ["https://github.com/x"],
                   resolution: identified(slackID), installed: [safari, edge, firefox, brave],
                   outcome: .browserUnavailable(intended: chrome, alternative: safari),
                   reason: .appAndDomainRuleMatched(ruleID: UnifiedRulesExample.slackAndGitHub.id)),
        UnifiedRulesExampleRow(name: "anything with routing off", links: ["https://github.com/x"], resolution: identified(slackID),
                   routingEnabled: false, outcome: .open(browserIdentifier: safari), reason: .routingDisabled),
    ]

    @Test(arguments: table)
    func exampleTable(row: UnifiedRulesExampleRow) {
        let decision = decide(row.links, from: row.resolution, routingEnabled: row.routingEnabled, installed: row.installed)
        #expect(decision.outcome == row.outcome)
        #expect(decision.reason == row.reason)
        #expect(decision.source == row.resolution.application)
    }

    // MARK: Precedence

    @Test func aLongerSiteBeatsAnAppAndASiteWhateverTheFileOrder() {
        let decision = decide(["https://gist.github.com/y"], rules: [UnifiedRulesExample.gist, UnifiedRulesExample.slackAndGitHub].reversed())
        #expect(decision.reason == .domainRuleMatched(ruleID: UnifiedRulesExample.gist.id))
    }

    @Test func forTheSameSiteAnAppBeatsAnyAppWhateverTheFileOrder() {
        let decision = decide(["https://github.com/x"], rules: [UnifiedRulesExample.gitHub, UnifiedRulesExample.slackAndGitHub])
        #expect(decision.reason == .appAndDomainRuleMatched(ruleID: UnifiedRulesExample.slackAndGitHub.id))
    }

    @Test func anAppAndASiteBeatsTheAppAlone() {
        let decision = decide(["https://github.com/x"], rules: [UnifiedRulesExample.slack, UnifiedRulesExample.slackAndGitHub])
        #expect(decision.outcome == .open(browserIdentifier: chrome))
        #expect(decision.reason == .appAndDomainRuleMatched(ruleID: UnifiedRulesExample.slackAndGitHub.id))
    }

    @Test func theSameSiteWrittenDifferentlyIsTheSameSite() {
        let shouting = Rule(sourceBundleIdentifier: slackID.uppercased(), domain: "GitHub.com.", targetBrowserIdentifier: brave)
        let decision = decide(["https://github.com/x"], rules: [UnifiedRulesExample.gitHub, shouting])
        #expect(decision.reason == .appAndDomainRuleMatched(ruleID: shouting.id))
    }

    @Test func theFirstOfDuplicatesWinsAndADisabledOneIsSkipped() {
        let first = Rule(sourceBundleIdentifier: slackID, domain: "github.com", targetBrowserIdentifier: edge)
        let second = Rule(sourceBundleIdentifier: slackID, domain: "github.com", targetBrowserIdentifier: brave)
        #expect(decide(["https://github.com"], rules: [first, second]).reason == .appAndDomainRuleMatched(ruleID: first.id))

        var disabled = first
        disabled.isEnabled = false
        #expect(decide(["https://github.com"], rules: [disabled, second]).reason == .appAndDomainRuleMatched(ruleID: second.id))
    }

    @Test func anAppAndASiteForAnotherAppIsSkipped() {
        let mailAndGitHub = Rule(sourceBundleIdentifier: mailID, domain: "github.com", targetBrowserIdentifier: brave)
        let decision = decide(["https://github.com/x"], rules: [mailAndGitHub, UnifiedRulesExample.slack])
        #expect(decision.reason == .ruleMatched(ruleID: UnifiedRulesExample.slack.id))
    }

    @Test func rulesThatCanNeverMatchAreSkipped() {
        let decision = decide(["https://github.com/x"], rules: [
            Rule(sourceBundleIdentifier: slackID, domain: "*.github.com", targetBrowserIdentifier: brave),
            Rule(sourceBundleIdentifier: slackID, domain: "", targetBrowserIdentifier: brave),
            Rule(sourceBundleIdentifier: "", domain: "github.com", targetBrowserIdentifier: brave),
            Rule(targetBrowserIdentifier: brave),
            UnifiedRulesExample.slack,
        ])
        #expect(decision.reason == .ruleMatched(ruleID: UnifiedRulesExample.slack.id))
    }

    // MARK: Which senders a rule that names an app applies to

    @Test(arguments: [
        SourceResolution.unknown(reason: "Sender exited"),
        .ambiguous(reason: "Two candidates"),
        identified(slackID, method: .senderAncestorApplication, confidence: .low),
        identified(slackID, method: .senderAncestorApplication, confidence: .medium),
    ])
    func anAppAndASiteNeedsAnEligibleSenderOtherwiseTheSiteRuleApplies(resolution: SourceResolution) {
        let decision = decide(["https://github.com/x"], from: resolution)
        #expect(decision.outcome == .open(browserIdentifier: edge))
        #expect(decision.reason == .domainRuleMatched(ruleID: UnifiedRulesExample.gitHub.id))
    }

    @Test(arguments: [
        identified(slackID),
        identified(slackID, method: .senderInsideApplicationBundle, confidence: .high),
    ])
    func anAppAndASiteAppliesToAHighConfidenceSender(resolution: SourceResolution) {
        #expect(decide(["https://github.com/x"], from: resolution).reason
            == .appAndDomainRuleMatched(ruleID: UnifiedRulesExample.slackAndGitHub.id))
    }

    @Test func aParentProcessMatchIsEligibleWhenTheOptionIsOn() {
        let resolution = identified(slackID, method: .senderAncestorApplication, confidence: .medium)
        #expect(decide(["https://github.com/x"], from: resolution, matchAncestors: true).reason
            == .appAndDomainRuleMatched(ruleID: UnifiedRulesExample.slackAndGitHub.id))
    }

    @Test(arguments: [
        (SourceResolution.unknown(reason: "Sender exited"), RoutingDecision.Reason.sourceUnknown("Sender exited")),
        (.ambiguous(reason: "Two candidates"), .sourceAmbiguous("Two candidates")),
        (identified(slackID, method: .senderAncestorApplication, confidence: .low), .lowConfidence),
        (identified(slackID, method: .senderAncestorApplication, confidence: .medium), .ancestorMatchingDisabled),
    ])
    func withoutARuleForAnyAppAnIneligibleSenderGetsTheFallbackWithTodaysReason(
        resolution: SourceResolution, reason: RoutingDecision.Reason
    ) {
        let decision = decide(["https://github.com/x"], from: resolution, rules: [UnifiedRulesExample.slackAndGitHub, UnifiedRulesExample.slack])
        #expect(decision.outcome == .open(browserIdentifier: safari))
        #expect(decision.reason == reason)
    }

    // MARK: Several URLs in one event

    @Test func everyURLWithTheSameAppAndSiteWinnerUsesIt() {
        let decision = decide(["https://github.com/a", "https://api.github.com/b"])
        #expect(decision.reason == .appAndDomainRuleMatched(ruleID: UnifiedRulesExample.slackAndGitHub.id))
    }

    @Test func anAppAndASiteWinnerForOneURLAndASiteWinnerForAnotherUseTheAppRule() {
        let decision = decide(["https://github.com/a", "https://gist.github.com/b"])
        #expect(decision.reason == .ruleMatched(ruleID: UnifiedRulesExample.slack.id))
    }

    // MARK: Summary

    @Test func appAndDomainRuleHasItsOwnSummary() {
        #expect(RoutingDecision.Reason.appAndDomainRuleMatched(ruleID: UnifiedRulesExample.slack.id).summary == "app and domain rule")
    }
}
