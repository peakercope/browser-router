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

private func app(_ id: String, name: String = "App") -> SourceApplication {
    SourceApplication(bundleIdentifier: id, name: name, bundlePath: "/Applications/\(name).app", matchedPID: 100)
}

private func identified(
    _ id: String, method: DetectionMethod = .senderIsApplication, confidence: DetectionConfidence = .high
) -> SourceResolution {
    .identified(app(id), method: method, confidence: confidence)
}

private func config(
    rules: [RoutingRule] = [], fallback: String = safari,
    routingEnabled: Bool = true, matchAncestors: Bool = false
) -> AppConfiguration {
    AppConfiguration(
        routingEnabled: routingEnabled, fallbackBrowserIdentifier: fallback,
        matchAncestorApplications: matchAncestors, rules: rules)
}

@Suite("RoutingEngine")
struct RoutingEngineTests {
    let engine = RoutingEngine(routerBundleIdentifier: router)
    let everything = FakeAvailability(installed: [safari, edge, chrome])

    @Test func matchingRuleOpensTargetBrowser() {
        let rule = RoutingRule(sourceBundleIdentifier: slackID, targetBrowserIdentifier: edge)
        let decision = engine.decide(resolution: identified(slackID), configuration: config(rules: [rule]),
                                     availability: everything)
        #expect(decision.outcome == .open(browserIdentifier: edge))
        #expect(decision.reason == .ruleMatched(ruleID: rule.id))
        #expect(decision.source?.bundleIdentifier == slackID)
    }

    @Test func disabledRuleIsSkipped() {
        let rule = RoutingRule(sourceBundleIdentifier: slackID, targetBrowserIdentifier: edge, isEnabled: false)
        let decision = engine.decide(resolution: identified(slackID), configuration: config(rules: [rule]),
                                     availability: everything)
        #expect(decision.outcome == .open(browserIdentifier: safari))
        #expect(decision.reason == .noMatchingRule)
    }

    @Test func disabledRuleDoesNotShadowLaterEnabledRule() {
        let disabled = RoutingRule(sourceBundleIdentifier: slackID, targetBrowserIdentifier: chrome, isEnabled: false)
        let enabled = RoutingRule(sourceBundleIdentifier: slackID, targetBrowserIdentifier: edge)
        let decision = engine.decide(resolution: identified(slackID), configuration: config(rules: [disabled, enabled]),
                                     availability: everything)
        #expect(decision.outcome == .open(browserIdentifier: edge))
    }

    @Test func noRuleForSourceUsesFallback() {
        let rule = RoutingRule(sourceBundleIdentifier: slackID, targetBrowserIdentifier: edge)
        let decision = engine.decide(resolution: identified("com.example.Other"), configuration: config(rules: [rule]),
                                     availability: everything)
        #expect(decision.outcome == .open(browserIdentifier: safari))
        #expect(decision.reason == .noMatchingRule)
    }

    @Test func unknownSourceUsesFallbackEvenWithRules() {
        let rule = RoutingRule(sourceBundleIdentifier: slackID, targetBrowserIdentifier: edge)
        let decision = engine.decide(resolution: .unknown(reason: "Sender exited"), configuration: config(rules: [rule]),
                                     availability: everything)
        #expect(decision.outcome == .open(browserIdentifier: safari))
        #expect(decision.reason == .sourceUnknown("Sender exited"))
        #expect(decision.source == nil)
    }

    @Test func ambiguousSourceUsesFallback() {
        let decision = engine.decide(resolution: .ambiguous(reason: "loop"), configuration: config(),
                                     availability: everything)
        #expect(decision.outcome == .open(browserIdentifier: safari))
        #expect(decision.reason == .sourceAmbiguous("loop"))
    }

    @Test func fallbackBrowserIsConfigurable() {
        let decision = engine.decide(resolution: .unknown(reason: "x"), configuration: config(fallback: chrome),
                                     availability: everything)
        #expect(decision.outcome == .open(browserIdentifier: chrome))
    }

    @Test func missingTargetBrowserOffersFallbackAsAlternative() {
        let rule = RoutingRule(sourceBundleIdentifier: slackID, targetBrowserIdentifier: edge)
        let decision = engine.decide(resolution: identified(slackID), configuration: config(rules: [rule], fallback: chrome),
                                     availability: FakeAvailability(installed: [safari, chrome]))
        #expect(decision.outcome == .browserUnavailable(intended: edge, alternative: chrome))
        #expect(decision.reason == .ruleMatched(ruleID: rule.id))
    }

    @Test func missingFallbackOffersSafariAsAlternative() {
        let decision = engine.decide(resolution: .unknown(reason: "x"), configuration: config(fallback: chrome),
                                     availability: FakeAvailability(installed: [safari]))
        #expect(decision.outcome == .browserUnavailable(intended: chrome, alternative: safari))
    }

    @Test func missingTargetAndFallbackOffersSafari() {
        let rule = RoutingRule(sourceBundleIdentifier: slackID, targetBrowserIdentifier: edge)
        let decision = engine.decide(resolution: identified(slackID), configuration: config(rules: [rule], fallback: chrome),
                                     availability: FakeAvailability(installed: [safari]))
        #expect(decision.outcome == .browserUnavailable(intended: edge, alternative: safari))
    }

    @Test func nothingInstalledHasNoAlternative() {
        let decision = engine.decide(resolution: .unknown(reason: "x"), configuration: config(),
                                     availability: FakeAvailability(installed: []))
        #expect(decision.outcome == .browserUnavailable(intended: safari, alternative: nil))
    }

    @Test func missingSafariFallbackWithNoOtherOptionHasNoAlternative() {
        // Intended == fallback == Safari: the alternative must differ from the intended browser.
        let decision = engine.decide(resolution: .unknown(reason: "x"), configuration: config(fallback: safari),
                                     availability: FakeAvailability(installed: [edge]))
        #expect(decision.outcome == .browserUnavailable(intended: safari, alternative: nil))
    }

    @Test func routingDisabledGloballyUsesFallback() {
        let rule = RoutingRule(sourceBundleIdentifier: slackID, targetBrowserIdentifier: edge)
        let decision = engine.decide(resolution: identified(slackID),
                                     configuration: config(rules: [rule], routingEnabled: false),
                                     availability: everything)
        #expect(decision.outcome == .open(browserIdentifier: safari))
        #expect(decision.reason == .routingDisabled)
    }

    @Test func ancestorMatchIsBlockedByDefault() {
        let rule = RoutingRule(sourceBundleIdentifier: codeID, targetBrowserIdentifier: edge)
        let decision = engine.decide(
            resolution: identified(codeID, method: .senderAncestorApplication, confidence: .medium),
            configuration: config(rules: [rule]), availability: everything)
        #expect(decision.outcome == .open(browserIdentifier: safari))
        #expect(decision.reason == .ancestorMatchingDisabled)
    }

    @Test func ancestorMatchIsAllowedWhenOptedIn() {
        let rule = RoutingRule(sourceBundleIdentifier: codeID, targetBrowserIdentifier: edge)
        let decision = engine.decide(
            resolution: identified(codeID, method: .senderAncestorApplication, confidence: .medium),
            configuration: config(rules: [rule], matchAncestors: true), availability: everything)
        #expect(decision.outcome == .open(browserIdentifier: edge))
        #expect(decision.reason == .ruleMatched(ruleID: rule.id))
    }

    @Test func lowConfidenceNeverMatchesARule() {
        let rule = RoutingRule(sourceBundleIdentifier: codeID, targetBrowserIdentifier: edge)
        let decision = engine.decide(
            resolution: identified(codeID, method: .senderAncestorApplication, confidence: .low),
            configuration: config(rules: [rule], matchAncestors: true), availability: everything)
        #expect(decision.outcome == .open(browserIdentifier: safari))
    }

    @Test func helperInsideBundleMatchesWithHighConfidence() {
        let rule = RoutingRule(sourceBundleIdentifier: slackID, targetBrowserIdentifier: edge)
        let decision = engine.decide(
            resolution: identified(slackID, method: .senderInsideApplicationBundle, confidence: .high),
            configuration: config(rules: [rule]), availability: everything)
        #expect(decision.outcome == .open(browserIdentifier: edge))
    }

    @Test func firstOfDuplicateRulesWins() {
        let first = RoutingRule(sourceBundleIdentifier: slackID, targetBrowserIdentifier: edge)
        let second = RoutingRule(sourceBundleIdentifier: slackID, targetBrowserIdentifier: chrome)
        let decision = engine.decide(resolution: identified(slackID), configuration: config(rules: [first, second]),
                                     availability: everything)
        #expect(decision.outcome == .open(browserIdentifier: edge))
        #expect(decision.reason == .ruleMatched(ruleID: first.id))
    }

    @Test func bundleIdentifierMatchIsCaseInsensitive() {
        let rule = RoutingRule(sourceBundleIdentifier: "COM.TinySpeck.SlackMacGap", targetBrowserIdentifier: edge)
        let decision = engine.decide(resolution: identified(slackID), configuration: config(rules: [rule]),
                                     availability: everything)
        #expect(decision.outcome == .open(browserIdentifier: edge))
    }

    @Test func targetEqualToRouterIsUnavailable() {
        let rule = RoutingRule(sourceBundleIdentifier: slackID, targetBrowserIdentifier: router)
        let decision = engine.decide(resolution: identified(slackID), configuration: config(rules: [rule]),
                                     availability: FakeAvailability(installed: [safari, router]))
        #expect(decision.outcome == .browserUnavailable(intended: router, alternative: safari))
    }

    @Test func routerIsNeverOfferedAsAlternative() {
        let decision = engine.decide(resolution: .unknown(reason: "x"), configuration: config(fallback: router),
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
