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
    rules: [RoutingRule] = [], domainRules: [DomainRule] = [], fallback: String = safari,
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
        let rule = RoutingRule(sourceBundleIdentifier: slackID, targetBrowserIdentifier: edge)
        let decision = engine.decide(resolution: identified(slackID), urls: [link], configuration: config(rules: [rule]),
                                     availability: everything)
        #expect(decision.outcome == .open(browserIdentifier: edge))
        #expect(decision.reason == .ruleMatched(ruleID: rule.id))
        #expect(decision.source?.bundleIdentifier == slackID)
    }

    @Test func disabledRuleIsSkipped() {
        let rule = RoutingRule(sourceBundleIdentifier: slackID, targetBrowserIdentifier: edge, isEnabled: false)
        let decision = engine.decide(resolution: identified(slackID), urls: [link], configuration: config(rules: [rule]),
                                     availability: everything)
        #expect(decision.outcome == .open(browserIdentifier: safari))
        #expect(decision.reason == .noMatchingRule)
    }

    @Test func disabledRuleDoesNotShadowLaterEnabledRule() {
        let disabled = RoutingRule(sourceBundleIdentifier: slackID, targetBrowserIdentifier: chrome, isEnabled: false)
        let enabled = RoutingRule(sourceBundleIdentifier: slackID, targetBrowserIdentifier: edge)
        let decision = engine.decide(resolution: identified(slackID), urls: [link], configuration: config(rules: [disabled, enabled]),
                                     availability: everything)
        #expect(decision.outcome == .open(browserIdentifier: edge))
    }

    @Test func noRuleForSourceUsesFallback() {
        let rule = RoutingRule(sourceBundleIdentifier: slackID, targetBrowserIdentifier: edge)
        let decision = engine.decide(resolution: identified("com.example.Other"), urls: [link], configuration: config(rules: [rule]),
                                     availability: everything)
        #expect(decision.outcome == .open(browserIdentifier: safari))
        #expect(decision.reason == .noMatchingRule)
    }

    @Test func unknownSourceUsesFallbackEvenWithRules() {
        let rule = RoutingRule(sourceBundleIdentifier: slackID, targetBrowserIdentifier: edge)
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
        let rule = RoutingRule(sourceBundleIdentifier: slackID, targetBrowserIdentifier: edge)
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
        let rule = RoutingRule(sourceBundleIdentifier: slackID, targetBrowserIdentifier: edge)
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
        let rule = RoutingRule(sourceBundleIdentifier: slackID, targetBrowserIdentifier: edge)
        let decision = engine.decide(resolution: identified(slackID),
                                     urls: [link], configuration: config(rules: [rule], routingEnabled: false),
                                     availability: everything)
        #expect(decision.outcome == .open(browserIdentifier: safari))
        #expect(decision.reason == .routingDisabled)
    }

    @Test func ancestorMatchIsBlockedByDefault() {
        let rule = RoutingRule(sourceBundleIdentifier: codeID, targetBrowserIdentifier: edge)
        let decision = engine.decide(
            resolution: identified(codeID, method: .senderAncestorApplication, confidence: .medium),
            urls: [link], configuration: config(rules: [rule]), availability: everything)
        #expect(decision.outcome == .open(browserIdentifier: safari))
        #expect(decision.reason == .ancestorMatchingDisabled)
    }

    @Test func ancestorMatchIsAllowedWhenOptedIn() {
        let rule = RoutingRule(sourceBundleIdentifier: codeID, targetBrowserIdentifier: edge)
        let decision = engine.decide(
            resolution: identified(codeID, method: .senderAncestorApplication, confidence: .medium),
            urls: [link], configuration: config(rules: [rule], matchAncestors: true), availability: everything)
        #expect(decision.outcome == .open(browserIdentifier: edge))
        #expect(decision.reason == .ruleMatched(ruleID: rule.id))
    }

    @Test func lowConfidenceNeverMatchesARule() {
        let rule = RoutingRule(sourceBundleIdentifier: codeID, targetBrowserIdentifier: edge)
        let decision = engine.decide(
            resolution: identified(codeID, method: .senderAncestorApplication, confidence: .low),
            urls: [link], configuration: config(rules: [rule], matchAncestors: true), availability: everything)
        #expect(decision.outcome == .open(browserIdentifier: safari))
    }

    @Test func helperInsideBundleMatchesWithHighConfidence() {
        let rule = RoutingRule(sourceBundleIdentifier: slackID, targetBrowserIdentifier: edge)
        let decision = engine.decide(
            resolution: identified(slackID, method: .senderInsideApplicationBundle, confidence: .high),
            urls: [link], configuration: config(rules: [rule]), availability: everything)
        #expect(decision.outcome == .open(browserIdentifier: edge))
    }

    @Test func firstOfDuplicateRulesWins() {
        let first = RoutingRule(sourceBundleIdentifier: slackID, targetBrowserIdentifier: edge)
        let second = RoutingRule(sourceBundleIdentifier: slackID, targetBrowserIdentifier: chrome)
        let decision = engine.decide(resolution: identified(slackID), urls: [link], configuration: config(rules: [first, second]),
                                     availability: everything)
        #expect(decision.outcome == .open(browserIdentifier: edge))
        #expect(decision.reason == .ruleMatched(ruleID: first.id))
    }

    @Test func bundleIdentifierMatchIsCaseInsensitive() {
        let rule = RoutingRule(sourceBundleIdentifier: "COM.TinySpeck.SlackMacGap", targetBrowserIdentifier: edge)
        let decision = engine.decide(resolution: identified(slackID), urls: [link], configuration: config(rules: [rule]),
                                     availability: everything)
        #expect(decision.outcome == .open(browserIdentifier: edge))
    }

    @Test func targetEqualToRouterIsUnavailable() {
        let rule = RoutingRule(sourceBundleIdentifier: slackID, targetBrowserIdentifier: router)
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
    let meet = DomainRule(domain: "meet.google.com", targetBrowserIdentifier: chrome)
    let google = DomainRule(domain: "google.com", targetBrowserIdentifier: edge)
    let slack = RoutingRule(sourceBundleIdentifier: slackID, targetBrowserIdentifier: firefox)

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
        let disabledMeet = DomainRule(domain: "meet.google.com", targetBrowserIdentifier: chrome, isEnabled: false)
        let decision = decide(["https://meet.google.com"], config(rules: [slack], domainRules: [disabledMeet, google]))
        #expect(decision.outcome == .open(browserIdentifier: edge))
        #expect(decision.reason == .domainRuleMatched(ruleID: google.id))
    }

    @Test func mostSpecificWinsWhateverTheFileOrder() {
        let decision = decide(["https://meet.google.com"], config(domainRules: [google, meet]))
        #expect(decision.reason == .domainRuleMatched(ruleID: meet.id))
    }

    @Test func firstOfDuplicateDomainRulesWins() {
        let first = DomainRule(domain: "Meet.Google.com", targetBrowserIdentifier: chrome)
        let second = DomainRule(domain: "meet.google.com.", targetBrowserIdentifier: edge)
        let decision = decide(["https://meet.google.com"], config(domainRules: [first, second]))
        #expect(decision.outcome == .open(browserIdentifier: chrome))
        #expect(decision.reason == .domainRuleMatched(ruleID: first.id))
    }

    @Test func onlyTheHostIsCompared() {
        let decision = decide(["http://user:pw@meet.google.com:8443/google.com/path?host=docs.google.com#x"])
        #expect(decision.reason == .domainRuleMatched(ruleID: meet.id))
    }

    @Test func percentEncodedAndUnicodeHostsMatchAPunycodeRule() {
        let books = DomainRule(domain: "xn--bcher-kva.de", targetBrowserIdentifier: chrome)
        for link in ["https://B%C3%BCcher.DE/x", "https://bücher.de/x", "https://shop.xn--bcher-kva.de/"] {
            #expect(decide([link], config(domainRules: [books])).reason == .domainRuleMatched(ruleID: books.id))
        }
    }

    @Test func ruleWithAnInvalidDomainNeverMatches() {
        let wildcard = DomainRule(domain: "*.google.com", targetBrowserIdentifier: chrome)
        let decision = decide(["https://meet.google.com"], config(rules: [slack], domainRules: [wildcard]))
        #expect(decision.reason == .ruleMatched(ruleID: slack.id))
    }

    @Test func ipAddressHostsNeverMatch() {
        let local = DomainRule(domain: "localhost", targetBrowserIdentifier: chrome)
        let decision = decide(["https://127.0.0.1/", "https://[::1]/"], config(rules: [slack], domainRules: [local]))
        #expect(decision.reason == .ruleMatched(ruleID: slack.id))
    }

    @Test func singleLabelDomainRuleMatchesItsHost() {
        let local = DomainRule(domain: "localhost", targetBrowserIdentifier: chrome)
        let decision = decide(["http://localhost:3000/"], config(domainRules: [local]))
        #expect(decision.reason == .domainRuleMatched(ruleID: local.id))
    }

    @Test func domainRuleTargetingTheRouterIsUnavailable() {
        let loop = DomainRule(domain: "meet.google.com", targetBrowserIdentifier: router)
        let decision = decide(["https://meet.google.com"], config(rules: [slack], domainRules: [loop]))
        #expect(decision.outcome == .browserUnavailable(intended: router, alternative: safari))
        #expect(decision.reason == .domainRuleMatched(ruleID: loop.id))
    }

    // MARK: HTML files and empty input (R12)

    @Test(arguments: ["file:///Users/x/page.html", "file://localhost/Users/x/page.html"])
    func htmlFilesNeverMatchDomainRules(file: String) {
        let local = DomainRule(domain: "localhost", targetBrowserIdentifier: chrome)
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
