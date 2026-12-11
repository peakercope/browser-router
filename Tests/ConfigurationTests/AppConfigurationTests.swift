import Foundation
import Testing
@testable import RouterCore

private func decode(_ json: String) throws -> AppConfiguration {
    try JSONDecoder().decode(AppConfiguration.self, from: Data(json.utf8))
}

@Suite("DomainRule — lenient decoding")
struct DomainRuleDecodingTests {
    @Test func decodesEveryField() throws {
        let config = try decode(#"""
        {"domainRules": [{"id": "8D3F4C1E-2B7A-4E7B-9C51-1F0A6B2E9D10", "domain": "meet.google.com",
                          "targetBrowserIdentifier": "com.google.Chrome", "isEnabled": false}]}
        """#)
        #expect(config.domainRules == [DomainRule(
            id: UUID(uuidString: "8D3F4C1E-2B7A-4E7B-9C51-1F0A6B2E9D10")!, domain: "meet.google.com",
            targetBrowserIdentifier: "com.google.Chrome", isEnabled: false)])
    }

    @Test func missingKeyMeansNoDomainRules() throws {
        #expect(try decode(#"{"rules": []}"#).domainRules.isEmpty)
        #expect(AppConfiguration.defaults.domainRules.isEmpty)
    }

    @Test func missingIDGetsAFreshUUID() throws {
        let config = try decode(#"{"domainRules": [{"domain": "a.com", "targetBrowserIdentifier": "b"}, {"domain": "c.com", "targetBrowserIdentifier": "d"}]}"#)
        #expect(config.domainRules.count == 2)
        #expect(config.domainRules[0].id != config.domainRules[1].id)
    }

    @Test func missingIsEnabledDefaultsToTrue() throws {
        let config = try decode(#"{"domainRules": [{"domain": "a.com", "targetBrowserIdentifier": "b"}]}"#)
        #expect(config.domainRules[0].isEnabled)
    }

    @Test func missingDomainOrTargetDecodesAsEmpty() throws {
        let config = try decode(#"{"domainRules": [{"targetBrowserIdentifier": "b"}, {"domain": "a.com"}]}"#)
        #expect(config.domainRules[0].domain.isEmpty)
        #expect(config.domainRules[0].targetBrowserIdentifier == "b")
        #expect(config.domainRules[1].domain == "a.com")
        #expect(config.domainRules[1].targetBrowserIdentifier.isEmpty)
    }

    @Test func domainIsKeptAsEntered() throws {
        let config = try decode(#"{"domainRules": [{"domain": "Bücher.DE.", "targetBrowserIdentifier": "b"}]}"#)
        #expect(config.domainRules[0].domain == "Bücher.DE.")
    }

    @Test func wrongTypeIsAnError() {
        #expect(throws: DecodingError.self) { try decode(#"{"domainRules": "none"}"#) }
    }
}

@Suite("AppConfiguration — lenient decoding")
struct LenientDecodingTests {
    @Test func emptyObjectDecodesToDefaults() throws {
        #expect(try decode("{}") == .defaults)
    }

    @Test func missingRuleIDGetsAFreshUUID() throws {
        let config = try decode(#"{"rules": [{"sourceBundleIdentifier": "a", "targetBrowserIdentifier": "b"}, {"sourceBundleIdentifier": "c", "targetBrowserIdentifier": "d"}]}"#)
        #expect(config.rules.count == 2)
        #expect(config.rules[0].id != config.rules[1].id)
    }

    @Test func missingIsEnabledDefaultsToTrue() throws {
        let config = try decode(#"{"rules": [{"sourceBundleIdentifier": "a", "targetBrowserIdentifier": "b"}]}"#)
        #expect(config.rules[0].isEnabled)
    }

    @Test func missingSourceOrTargetDecodesAsEmptyAndIsReported() throws {
        let config = try decode(#"{"rules": [{"targetBrowserIdentifier": "b"}, {"sourceBundleIdentifier": "a"}]}"#)
        #expect(config.rules[0].sourceBundleIdentifier.isEmpty)
        #expect(config.rules[1].targetBrowserIdentifier.isEmpty)
        let warnings = config.validationWarnings(routerBundleIdentifier: "com.peakercope.BrowserRouter")
        #expect(warnings.contains(.emptySource(ruleIndex: 0)))
        #expect(warnings.contains(.emptyTarget(ruleIndex: 1)))
    }

    @Test func missingTopLevelKeysTakeDefaults() throws {
        let config = try decode(#"{"schemaVersion": 1, "rules": []}"#)
        #expect(config.routingEnabled)
        #expect(config.fallbackBrowserIdentifier == "com.apple.Safari")
        #expect(!config.matchAncestorApplications)
        #expect(config.showNotificationsOnRoutingErrors)  // A missing key means on
    }

    @Test func notificationSettingDefaultsToOn() {
        #expect(AppConfiguration.defaults.showNotificationsOnRoutingErrors)
        #expect(AppConfiguration().showNotificationsOnRoutingErrors)
    }

    @Test func notificationSettingFalseDecodes() throws {
        let config = try decode(#"{"showNotificationsOnRoutingErrors": false}"#)
        #expect(!config.showNotificationsOnRoutingErrors)
    }

    @Test func notificationSettingOfWrongTypeIsAnError() {
        #expect(throws: DecodingError.self) { try decode(#"{"showNotificationsOnRoutingErrors": "no"}"#) }
    }

    @Test func unknownKeysAreIgnored() throws {
        let config = try decode(#"{"somethingElse": 42, "fallbackBrowserIdentifier": "x"}"#)
        #expect(config.fallbackBrowserIdentifier == "x")
    }

    @Test func invalidRuleIDIsAnError() {
        #expect(throws: DecodingError.self) {
            try decode(#"{"rules": [{"id": "not-a-uuid", "sourceBundleIdentifier": "a", "targetBrowserIdentifier": "b"}]}"#)
        }
    }
}

@Suite("AppConfiguration — validation warnings")
struct ValidationWarningTests {
    let router = "com.peakercope.BrowserRouter"

    @Test func validConfigurationHasNoWarnings() {
        let config = AppConfiguration(rules: [
            RoutingRule(sourceBundleIdentifier: "com.tinyspeck.slackmacgap", targetBrowserIdentifier: "com.microsoft.edgemac"),
            RoutingRule(sourceBundleIdentifier: "com.microsoft.VSCode", targetBrowserIdentifier: "com.microsoft.edgemac"),
        ])
        #expect(config.validationWarnings(routerBundleIdentifier: router).isEmpty)
    }

    @Test func duplicateEnabledRulesAreReportedCaseInsensitively() {
        let config = AppConfiguration(rules: [
            RoutingRule(sourceBundleIdentifier: "com.tinyspeck.slackmacgap", targetBrowserIdentifier: "a"),
            RoutingRule(sourceBundleIdentifier: "COM.TINYSPECK.SLACKMACGAP", targetBrowserIdentifier: "b"),
        ])
        #expect(config.validationWarnings(routerBundleIdentifier: router)
            == [.duplicateRules(sourceBundleIdentifier: "com.tinyspeck.slackmacgap")])
    }

    @Test func disabledDuplicateIsNotReported() {
        let config = AppConfiguration(rules: [
            RoutingRule(sourceBundleIdentifier: "s", targetBrowserIdentifier: "a"),
            RoutingRule(sourceBundleIdentifier: "s", targetBrowserIdentifier: "b", isEnabled: false),
        ])
        #expect(config.validationWarnings(routerBundleIdentifier: router).isEmpty)
    }

    @Test func ruleTargetingRouterIsReported() {
        let config = AppConfiguration(rules: [RoutingRule(sourceBundleIdentifier: "s", targetBrowserIdentifier: router)])
        #expect(config.validationWarnings(routerBundleIdentifier: router) == [.ruleTargetsRouter(sourceBundleIdentifier: "s")])
    }

    @Test func fallbackEqualToRouterIsReported() {
        let config = AppConfiguration(fallbackBrowserIdentifier: router)
        #expect(config.validationWarnings(routerBundleIdentifier: router) == [.fallbackIsRouter])
    }

    @Test func emptyFallbackIsReported() {
        let config = AppConfiguration(fallbackBrowserIdentifier: "")
        #expect(config.validationWarnings(routerBundleIdentifier: router) == [.emptyFallback])
    }

    @Test func warningsHaveReadableMessages() {
        #expect(ConfigurationWarning.duplicateRules(sourceBundleIdentifier: "x").message.contains("x"))
        #expect(ConfigurationWarning.fallbackIsRouter.message.contains("loop"))
    }
}

@Suite("AppConfiguration — domain rule warnings")
struct DomainRuleWarningTests {
    let router = "com.peakercope.BrowserRouter"
    let chrome = "com.google.Chrome"

    @Test func validDomainRulesHaveNoWarnings() {
        let config = AppConfiguration(domainRules: [
            DomainRule(domain: "meet.google.com", targetBrowserIdentifier: chrome),
            DomainRule(domain: "google.com", targetBrowserIdentifier: chrome),
            DomainRule(domain: "localhost", targetBrowserIdentifier: chrome),
        ])
        #expect(config.validationWarnings(routerBundleIdentifier: router).isEmpty)
    }

    @Test func emptyDomainIsReported() {
        let config = AppConfiguration(domainRules: [
            DomainRule(domain: "a.com", targetBrowserIdentifier: chrome),
            DomainRule(domain: "  ", targetBrowserIdentifier: chrome),
        ])
        #expect(config.validationWarnings(routerBundleIdentifier: router) == [.emptyDomain(domainRuleIndex: 1)])
    }

    @Test(arguments: ["*.google.com", "https://google.com", "google.com/path", "google.com:443", "127.0.0.1", "a..b"])
    func invalidDomainIsReported(domain: String) {
        let config = AppConfiguration(domainRules: [DomainRule(domain: domain, targetBrowserIdentifier: chrome)])
        #expect(config.validationWarnings(routerBundleIdentifier: router) == [.invalidDomain(domainRuleIndex: 0)])
    }

    @Test func invalidDisabledDomainIsStillReported() {
        let config = AppConfiguration(domainRules: [
            DomainRule(domain: "*.google.com", targetBrowserIdentifier: chrome, isEnabled: false),
        ])
        #expect(config.validationWarnings(routerBundleIdentifier: router) == [.invalidDomain(domainRuleIndex: 0)])
    }

    @Test func emptyTargetIsReported() {
        let config = AppConfiguration(domainRules: [DomainRule(domain: "a.com", targetBrowserIdentifier: "")])
        #expect(config.validationWarnings(routerBundleIdentifier: router) == [.emptyDomainRuleTarget(domainRuleIndex: 0)])
    }

    @Test func targetingRouterIsReportedCaseInsensitively() {
        let config = AppConfiguration(domainRules: [
            DomainRule(domain: "a.com", targetBrowserIdentifier: router.uppercased()),
        ])
        #expect(config.validationWarnings(routerBundleIdentifier: router) == [.domainRuleTargetsRouter(domain: "a.com")])
    }

    @Test func duplicateEnabledDomainRulesAreReportedByCanonicalFormNamingTheFirst() {
        let config = AppConfiguration(domainRules: [
            DomainRule(domain: "Bücher.de", targetBrowserIdentifier: chrome),
            DomainRule(domain: "xn--bcher-kva.de.", targetBrowserIdentifier: "org.mozilla.firefox"),
            DomainRule(domain: "BÜCHER.DE", targetBrowserIdentifier: "com.apple.Safari"),
        ])
        #expect(config.validationWarnings(routerBundleIdentifier: router) == [.duplicateDomainRules(domain: "Bücher.de")])
    }

    @Test func disabledDuplicateIsNotReported() {
        let config = AppConfiguration(domainRules: [
            DomainRule(domain: "a.com", targetBrowserIdentifier: chrome, isEnabled: false),
            DomainRule(domain: "A.com", targetBrowserIdentifier: chrome),
        ])
        #expect(config.validationWarnings(routerBundleIdentifier: router).isEmpty)
    }

    @Test func aParentAndASubdomainAreNotDuplicates() {
        let config = AppConfiguration(domainRules: [
            DomainRule(domain: "google.com", targetBrowserIdentifier: chrome),
            DomainRule(domain: "meet.google.com", targetBrowserIdentifier: chrome),
        ])
        #expect(config.validationWarnings(routerBundleIdentifier: router).isEmpty)
    }

    @Test func anAppRuleAndADomainRuleWithTheSameTextAreNotDuplicates() {
        let config = AppConfiguration(
            rules: [RoutingRule(sourceBundleIdentifier: "com.example", targetBrowserIdentifier: chrome)],
            domainRules: [DomainRule(domain: "com.example", targetBrowserIdentifier: chrome)])
        #expect(config.validationWarnings(routerBundleIdentifier: router).isEmpty)
    }

    @Test func domainRuleWarningsHaveReadableMessages() {
        #expect(ConfigurationWarning.emptyDomain(domainRuleIndex: 1).message == "Domain rule 2 has no domain")
        #expect(ConfigurationWarning.invalidDomain(domainRuleIndex: 0).message
            == "Domain rule 1 has an invalid domain and never matches")
        #expect(ConfigurationWarning.emptyDomainRuleTarget(domainRuleIndex: 2).message
            == "Domain rule 3 has no targetBrowserIdentifier")
        #expect(ConfigurationWarning.domainRuleTargetsRouter(domain: "a.com").message
            == "Domain rule for a.com targets Browser Router itself (would loop)")
        #expect(ConfigurationWarning.duplicateDomainRules(domain: "a.com").message
            == "Several enabled domain rules for a.com; the first one is used")
    }
}
