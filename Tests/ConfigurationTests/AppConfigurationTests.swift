import Foundation
import Testing
@testable import RouterCore

private func decode(_ json: String) throws -> AppConfiguration {
    try JSONDecoder().decode(AppConfiguration.self, from: Data(json.utf8))
}

@Suite("AppConfiguration — routingRules decoding")
struct RoutingRulesDecodingTests {
    @Test func decodesEveryRuleInFileOrder() throws {
        let config = try decode(#"""
        {"routingRules": [
          {"id": "8D3F4C1E-2B7A-4E7B-9C51-1F0A6B2E9D10", "sourceBundleIdentifier": "com.tinyspeck.slackmacgap",
           "domain": "github.com", "targetBrowserIdentifier": "com.google.Chrome", "isEnabled": false},
          {"id": "0B6F1D2A-6C3E-4A8B-9F70-2E5D8C1B4A93", "domain": "gist.github.com",
           "targetBrowserIdentifier": "com.brave.Browser"},
          {"id": "5E0C2A77-0B1D-4F6E-8A3B-7C9D2E4F6A81", "sourceBundleIdentifier": "com.tinyspeck.slackmacgap",
           "targetBrowserIdentifier": "org.mozilla.firefox"}
        ]}
        """#)
        #expect(config.routingRules == [
            Rule(id: UUID(uuidString: "8D3F4C1E-2B7A-4E7B-9C51-1F0A6B2E9D10")!,
                 sourceBundleIdentifier: "com.tinyspeck.slackmacgap", domain: "github.com",
                 targetBrowserIdentifier: "com.google.Chrome", isEnabled: false),
            Rule(id: UUID(uuidString: "0B6F1D2A-6C3E-4A8B-9F70-2E5D8C1B4A93")!,
                 domain: "gist.github.com", targetBrowserIdentifier: "com.brave.Browser"),
            Rule(id: UUID(uuidString: "5E0C2A77-0B1D-4F6E-8A3B-7C9D2E4F6A81")!,
                 sourceBundleIdentifier: "com.tinyspeck.slackmacgap", targetBrowserIdentifier: "org.mozilla.firefox"),
        ])
    }

    @Test func missingKeyMeansNoRules() throws {
        #expect(try decode(#"{"fallbackBrowserIdentifier": "x"}"#).routingRules.isEmpty)
        #expect(AppConfiguration.defaults.routingRules.isEmpty)
    }

    /// `rules` and `domainRules` are unknown keys in v2. The store keeps them in the file.
    @Test func oldListsAreNotRead() throws {
        let config = try decode(#"""
        {"rules": [{"sourceBundleIdentifier": "a", "targetBrowserIdentifier": "b"}],
         "domainRules": [{"domain": "a.com", "targetBrowserIdentifier": "b"}]}
        """#)
        #expect(config.routingRules.isEmpty)
    }

    @Test func wrongTypeIsAnError() {
        #expect(throws: DecodingError.self) { try decode(#"{"routingRules": "none"}"#) }
    }
}

@Suite("AppConfiguration — lenient decoding")
struct LenientDecodingTests {
    @Test func emptyObjectDecodesToDefaults() throws {
        #expect(try decode("{}") == .defaults)
    }

    @Test func missingRuleIDGetsAFreshUUID() throws {
        let config = try decode(#"{"routingRules": [{"sourceBundleIdentifier": "a", "targetBrowserIdentifier": "b"}, {"sourceBundleIdentifier": "c", "targetBrowserIdentifier": "d"}]}"#)
        #expect(config.routingRules.count == 2)
        #expect(config.routingRules[0].id != config.routingRules[1].id)
    }

    @Test func missingIsEnabledDefaultsToTrue() throws {
        let config = try decode(#"{"routingRules": [{"sourceBundleIdentifier": "a", "targetBrowserIdentifier": "b"}]}"#)
        #expect(config.routingRules[0].isEnabled)
    }

    @Test func missingSourceOrTargetDecodesAndIsReported() throws {
        let config = try decode(#"{"routingRules": [{"targetBrowserIdentifier": "b"}, {"sourceBundleIdentifier": "a"}]}"#)
        #expect(config.routingRules[0].sourceBundleIdentifier == nil)
        #expect(config.routingRules[1].targetBrowserIdentifier.isEmpty)
        let warnings = config.validationWarnings(routerBundleIdentifier: "com.peakercope.BrowserRouter")
        #expect(warnings.contains(.noCondition(ruleIndex: 0)))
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
            try decode(#"{"routingRules": [{"id": "not-a-uuid", "sourceBundleIdentifier": "a", "targetBrowserIdentifier": "b"}]}"#)
        }
    }
}

/// Warnings for `routingRules`, with rule positions in that list.
@Suite("AppConfiguration — validation warnings")
struct ValidationWarningTests {
    let router = "com.peakercope.BrowserRouter"
    let chrome = "com.google.Chrome"
    let slack = "com.tinyspeck.slackmacgap"

    func warnings(_ rules: [Rule]) -> [ConfigurationWarning] {
        AppConfiguration(routingRules: rules).validationWarnings(routerBundleIdentifier: router)
    }

    @Test func validRulesOfEveryKindHaveNoWarnings() {
        #expect(warnings([
            Rule(sourceBundleIdentifier: slack, domain: "github.com", targetBrowserIdentifier: chrome),
            Rule(domain: "github.com", targetBrowserIdentifier: chrome),
            Rule(domain: "gist.github.com", targetBrowserIdentifier: chrome),  // a site and its subdomain differ
            Rule(domain: "localhost", targetBrowserIdentifier: chrome),
            Rule(sourceBundleIdentifier: slack, targetBrowserIdentifier: chrome),
            Rule(sourceBundleIdentifier: "com.microsoft.VSCode", targetBrowserIdentifier: chrome),
            Rule(sourceBundleIdentifier: "com.example", targetBrowserIdentifier: chrome),
            Rule(domain: "com.example", targetBrowserIdentifier: chrome),  // the same text as an app and as a site
        ]).isEmpty)
    }

    @Test func aRuleWithNoAppAndNoSiteIsReported() {
        #expect(warnings([Rule(domain: "a.com", targetBrowserIdentifier: chrome), Rule(targetBrowserIdentifier: chrome)])
            == [.noCondition(ruleIndex: 1)])
    }

    /// A present but empty condition never matches and is reported.
    @Test func anEmptyAppOrSiteIsReported() {
        #expect(warnings([
            Rule(sourceBundleIdentifier: "", domain: "a.com", targetBrowserIdentifier: chrome),
            Rule(sourceBundleIdentifier: slack, domain: "  ", targetBrowserIdentifier: chrome),
        ]) == [.emptySource(ruleIndex: 0), .emptyDomain(ruleIndex: 1)])
    }

    @Test(arguments: ["*.google.com", "https://google.com", "google.com/path", "google.com:443", "127.0.0.1", "a..b"])
    func invalidSiteIsReported(domain: String) {
        #expect(warnings([Rule(domain: domain, targetBrowserIdentifier: chrome)]) == [.invalidDomain(ruleIndex: 0)])
    }

    @Test func invalidDisabledSiteIsStillReported() {
        #expect(warnings([Rule(domain: "*.google.com", targetBrowserIdentifier: chrome, isEnabled: false)])
            == [.invalidDomain(ruleIndex: 0)])
    }

    @Test func emptyTargetIsReported() {
        #expect(warnings([Rule(sourceBundleIdentifier: slack, targetBrowserIdentifier: "")]) == [.emptyTarget(ruleIndex: 0)])
    }

    @Test func targetingRouterIsReportedCaseInsensitively() {
        #expect(warnings([
            Rule(domain: "a.com", targetBrowserIdentifier: chrome),
            Rule(sourceBundleIdentifier: slack, domain: "a.com", targetBrowserIdentifier: router.uppercased()),
        ]) == [.ruleTargetsRouter(ruleIndex: 1)])
    }

    @Test func fallbackEqualToRouterIsReported() {
        let config = AppConfiguration(fallbackBrowserIdentifier: router)
        #expect(config.validationWarnings(routerBundleIdentifier: router) == [.fallbackIsRouter])
    }

    @Test func emptyFallbackIsReported() {
        let config = AppConfiguration(fallbackBrowserIdentifier: "")
        #expect(config.validationWarnings(routerBundleIdentifier: router) == [.emptyFallback])
    }

    // MARK: Duplicates

    /// Same app (case-insensitive) or both Any, and same canonical site or both Any; reported once,
    /// naming the first as entered.
    @Test func enabledDuplicatesAreReportedOnceNamingTheFirst() {
        #expect(warnings([
            Rule(sourceBundleIdentifier: slack, domain: "Bücher.de", targetBrowserIdentifier: chrome),
            Rule(domain: "bücher.de", targetBrowserIdentifier: chrome),
            Rule(sourceBundleIdentifier: slack.uppercased(), domain: "xn--bcher-kva.de.", targetBrowserIdentifier: "org.mozilla.firefox"),
            Rule(sourceBundleIdentifier: slack, domain: "BÜCHER.DE", targetBrowserIdentifier: "com.apple.Safari"),
        ]) == [.duplicateRules(sourceBundleIdentifier: slack, domain: "Bücher.de", ruleIndices: [0, 2, 3])])
    }

    @Test func eachKindOfDuplicateIsReportedInOrderOfItsFirstRule() {
        #expect(warnings([
            Rule(domain: "a.com", targetBrowserIdentifier: chrome),
            Rule(sourceBundleIdentifier: slack, targetBrowserIdentifier: chrome),
            Rule(sourceBundleIdentifier: slack, targetBrowserIdentifier: "com.apple.Safari"),
            Rule(domain: "A.com", targetBrowserIdentifier: "com.apple.Safari"),
        ]) == [
            .duplicateRules(sourceBundleIdentifier: nil, domain: "a.com", ruleIndices: [0, 3]),
            .duplicateRules(sourceBundleIdentifier: slack, domain: nil, ruleIndices: [1, 2]),
        ])
    }

    @Test func disabledDuplicateIsNotReported() {
        #expect(warnings([
            Rule(sourceBundleIdentifier: slack, targetBrowserIdentifier: chrome, isEnabled: false),
            Rule(sourceBundleIdentifier: slack, targetBrowserIdentifier: chrome),
        ]).isEmpty)
    }

    @Test func rulesThatCanNeverMatchAreNotDuplicates() {
        #expect(warnings([
            Rule(domain: "*.a.com", targetBrowserIdentifier: chrome),
            Rule(domain: "*.a.com", targetBrowserIdentifier: chrome),
            Rule(sourceBundleIdentifier: "", domain: "b.com", targetBrowserIdentifier: chrome),
            Rule(sourceBundleIdentifier: "", domain: "b.com", targetBrowserIdentifier: chrome),
            Rule(targetBrowserIdentifier: chrome),
            Rule(targetBrowserIdentifier: chrome),
        ]) == [
            .invalidDomain(ruleIndex: 0), .invalidDomain(ruleIndex: 1), .emptySource(ruleIndex: 2),
            .emptySource(ruleIndex: 3), .noCondition(ruleIndex: 4), .noCondition(ruleIndex: 5),
        ])
    }

    @Test func anAppAndAnyAppAreNotDuplicates() {
        #expect(warnings([
            Rule(domain: "a.com", targetBrowserIdentifier: chrome),
            Rule(sourceBundleIdentifier: slack, domain: "a.com", targetBrowserIdentifier: chrome),
            Rule(sourceBundleIdentifier: slack, targetBrowserIdentifier: chrome),
        ]).isEmpty)
    }

    // MARK: Lists this version doesn't use

    @Test func oldListsInTheFileAreReported() throws {
        let config = try decode(#"{"schemaVersion": 2, "domainRules": [], "rules": [{"sourceBundleIdentifier": "a.b"}], "routingRules": []}"#)
        #expect(config.validationWarnings(routerBundleIdentifier: router)
            == [.unusedRuleList(key: "rules"), .unusedRuleList(key: "domainRules")])
    }

    @Test func aFileWithoutOldListsHasNoSuchWarning() throws {
        #expect(try decode(#"{"routingRules": []}"#).validationWarnings(routerBundleIdentifier: router).isEmpty)
    }

    @Test func whatTheDecoderSawIsNeverEncoded() throws {
        let config = try decode(#"{"rules": [], "domainRules": []}"#)
        let data = try JSONEncoder().encode(config)
        let keys = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any]).keys
        #expect(Set(keys) == [
            "schemaVersion", "routingEnabled", "fallbackBrowserIdentifier", "matchAncestorApplications",
            "showNotificationsOnRoutingErrors", "routingRules",
        ])
    }

    // MARK: Positions and messages

    @Test func warningsNameTheirRulePositions() {
        #expect(ConfigurationWarning.emptySource(ruleIndex: 2).ruleIndices == [2])
        #expect(ConfigurationWarning.ruleTargetsRouter(ruleIndex: 0).ruleIndices == [0])
        #expect(ConfigurationWarning.duplicateRules(sourceBundleIdentifier: nil, domain: "a.com", ruleIndices: [1, 4])
            .ruleIndices == [1, 4])
        #expect(ConfigurationWarning.unusedRuleList(key: "rules").ruleIndices.isEmpty)
        #expect(ConfigurationWarning.emptyFallback.ruleIndices.isEmpty)
    }

    @Test func warningsHaveReadableMessages() {
        #expect(ConfigurationWarning.noCondition(ruleIndex: 0).message
            == "Rule 1 has no sourceBundleIdentifier and no domain and never matches")
        #expect(ConfigurationWarning.emptySource(ruleIndex: 1).message
            == "Rule 2 has an empty sourceBundleIdentifier and never matches")
        #expect(ConfigurationWarning.emptyDomain(ruleIndex: 1).message == "Rule 2 has an empty domain and never matches")
        #expect(ConfigurationWarning.invalidDomain(ruleIndex: 0).message == "Rule 1 has an invalid domain and never matches")
        #expect(ConfigurationWarning.emptyTarget(ruleIndex: 2).message == "Rule 3 has no targetBrowserIdentifier")
        #expect(ConfigurationWarning.ruleTargetsRouter(ruleIndex: 3).message
            == "Rule 4 targets Browser Router itself (would loop)")
        #expect(ConfigurationWarning.duplicateRules(sourceBundleIdentifier: "x.y", domain: nil, ruleIndices: [0, 1]).message
            == "Several enabled rules for x.y; the first one is used")
        #expect(ConfigurationWarning.duplicateRules(sourceBundleIdentifier: nil, domain: "a.com", ruleIndices: [0, 1]).message
            == "Several enabled rules for a.com; the first one is used")
        #expect(ConfigurationWarning.duplicateRules(sourceBundleIdentifier: "x.y", domain: "a.com", ruleIndices: [0, 1])
            .message == "Several enabled rules for x.y · a.com; the first one is used")
        #expect(ConfigurationWarning.unusedRuleList(key: "domainRules").message
            == "This configuration has a domainRules list that this version doesn't use. Its rules are ignored.")
        #expect(ConfigurationWarning.fallbackIsRouter.message.contains("loop"))
    }
}
