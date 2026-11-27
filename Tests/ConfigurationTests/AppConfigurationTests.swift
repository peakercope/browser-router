import Foundation
import Testing
@testable import RouterCore

private func decode(_ json: String) throws -> AppConfiguration {
    try JSONDecoder().decode(AppConfiguration.self, from: Data(json.utf8))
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
