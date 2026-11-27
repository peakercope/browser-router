import Foundation
import Testing
@testable import RouterCore

private let router = "com.peakercope.BrowserRouter"
private let slack = "com.tinyspeck.slackmacgap"
private let edge = "com.microsoft.edgemac"

@Suite("RuleEditing")
struct RuleEditingTests {
    // MARK: addRule

    @Test func addAppendsEnabledRuleAndReturnsItsID() throws {
        var config = AppConfiguration(rules: [RoutingRule(sourceBundleIdentifier: "a.b", targetBrowserIdentifier: edge)])
        let id = try config.addRule(RuleDraft(sourceBundleIdentifier: slack, targetBrowserIdentifier: edge),
                                    routerBundleIdentifier: router)

        #expect(config.rules.count == 2)
        #expect(config.rules[1].id == id)
        #expect(config.rules[1].sourceBundleIdentifier == slack)
        #expect(config.rules[1].targetBrowserIdentifier == edge)
        #expect(config.rules[1].isEnabled)
    }

    @Test func addTrimsIdentifiersButKeepsTheirCase() throws {
        var config = AppConfiguration()
        try config.addRule(RuleDraft(sourceBundleIdentifier: "  com.Example.App \n", targetBrowserIdentifier: " \(edge) "),
                           routerBundleIdentifier: router)
        #expect(config.rules[0].sourceBundleIdentifier == "com.Example.App")
        #expect(config.rules[0].targetBrowserIdentifier == edge)
    }

    @Test func addKeepsDraftEnabledState() throws {
        var config = AppConfiguration()
        try config.addRule(RuleDraft(sourceBundleIdentifier: slack, targetBrowserIdentifier: edge, isEnabled: false),
                           routerBundleIdentifier: router)
        #expect(config.rules[0].isEnabled == false)
    }

    @Test func emptySourceIsRejected() {
        var config = AppConfiguration()
        #expect(throws: RuleEditError.emptySource) {
            try config.addRule(RuleDraft(sourceBundleIdentifier: "   ", targetBrowserIdentifier: edge),
                               routerBundleIdentifier: router)
        }
        #expect(config.rules.isEmpty)
    }

    @Test func emptyTargetIsRejected() {
        var config = AppConfiguration()
        #expect(throws: RuleEditError.emptyTarget) {
            try config.addRule(RuleDraft(sourceBundleIdentifier: slack, targetBrowserIdentifier: ""),
                               routerBundleIdentifier: router)
        }
    }

    @Test(arguments: ["no-dot", "has space.app", "com.example/app", "com.ex@mple"])
    func invalidSourceBundleIdentifierIsRejected(_ value: String) {
        var config = AppConfiguration()
        #expect(throws: RuleEditError.invalidBundleIdentifier(value)) {
            try config.addRule(RuleDraft(sourceBundleIdentifier: value, targetBrowserIdentifier: edge),
                               routerBundleIdentifier: router)
        }
    }

    @Test func invalidTargetBundleIdentifierIsRejected() {
        var config = AppConfiguration()
        #expect(throws: RuleEditError.invalidBundleIdentifier("edge")) {
            try config.addRule(RuleDraft(sourceBundleIdentifier: slack, targetBrowserIdentifier: "edge"),
                               routerBundleIdentifier: router)
        }
    }

    @Test func validIdentifiersWithDigitsAndHyphensAreAccepted() throws {
        var config = AppConfiguration()
        try config.addRule(RuleDraft(sourceBundleIdentifier: "com.my-app2.X", targetBrowserIdentifier: edge),
                           routerBundleIdentifier: router)
        #expect(config.rules.count == 1)
    }

    @Test(arguments: [true, false])
    func duplicateSourceIsRejectedCaseInsensitivelyWhetherEnabledOrNot(_ existingEnabled: Bool) {
        let existing = RoutingRule(sourceBundleIdentifier: slack, targetBrowserIdentifier: edge, isEnabled: existingEnabled)
        var config = AppConfiguration(rules: [existing])
        #expect(throws: RuleEditError.duplicateSource(existing: existing.id)) {
            try config.addRule(RuleDraft(sourceBundleIdentifier: slack.uppercased(), targetBrowserIdentifier: edge),
                               routerBundleIdentifier: router)
        }
        #expect(config.rules.count == 1)
    }

    @Test func routerAsSourceIsRejected() {
        var config = AppConfiguration()
        #expect(throws: RuleEditError.sourceIsRouter) {
            try config.addRule(RuleDraft(sourceBundleIdentifier: router.uppercased(), targetBrowserIdentifier: edge),
                               routerBundleIdentifier: router)
        }
    }

    @Test func routerAsTargetIsRejected() {
        var config = AppConfiguration()
        #expect(throws: RuleEditError.targetIsRouter) {
            try config.addRule(RuleDraft(sourceBundleIdentifier: slack, targetBrowserIdentifier: router),
                               routerBundleIdentifier: router)
        }
    }

    // MARK: updateRule

    @Test func updateKeepsIDAndPosition() throws {
        let first = RoutingRule(sourceBundleIdentifier: "a.a", targetBrowserIdentifier: edge)
        let second = RoutingRule(sourceBundleIdentifier: "b.b", targetBrowserIdentifier: edge)
        var config = AppConfiguration(rules: [first, second])

        try config.updateRule(first.id, with: RuleDraft(sourceBundleIdentifier: "c.c", targetBrowserIdentifier: "com.apple.Safari",
                                                        isEnabled: false),
                              routerBundleIdentifier: router)

        #expect(config.rules.map(\.id) == [first.id, second.id])
        #expect(config.rules[0].sourceBundleIdentifier == "c.c")
        #expect(config.rules[0].targetBrowserIdentifier == "com.apple.Safari")
        #expect(config.rules[0].isEnabled == false)
    }

    @Test func updateMayChangeCaseOfItsOwnSource() throws {
        let rule = RoutingRule(sourceBundleIdentifier: "com.example.app", targetBrowserIdentifier: edge)
        var config = AppConfiguration(rules: [rule])
        try config.updateRule(rule.id, with: RuleDraft(sourceBundleIdentifier: "com.Example.App", targetBrowserIdentifier: edge),
                              routerBundleIdentifier: router)
        #expect(config.rules[0].sourceBundleIdentifier == "com.Example.App")
    }

    @Test func updateToAnotherRulesSourceIsRejected() {
        let a = RoutingRule(sourceBundleIdentifier: "a.a", targetBrowserIdentifier: edge)
        let b = RoutingRule(sourceBundleIdentifier: "b.b", targetBrowserIdentifier: edge)
        var config = AppConfiguration(rules: [a, b])
        #expect(throws: RuleEditError.duplicateSource(existing: a.id)) {
            try config.updateRule(b.id, with: RuleDraft(sourceBundleIdentifier: "A.A", targetBrowserIdentifier: edge),
                                  routerBundleIdentifier: router)
        }
    }

    @Test func updateUnknownRuleThrows() {
        var config = AppConfiguration()
        let missing = UUID()
        #expect(throws: RuleEditError.ruleNotFound(missing)) {
            try config.updateRule(missing, with: RuleDraft(sourceBundleIdentifier: slack, targetBrowserIdentifier: edge),
                                  routerBundleIdentifier: router)
        }
    }

    @Test func updateValidatesDraft() {
        let rule = RoutingRule(sourceBundleIdentifier: slack, targetBrowserIdentifier: edge)
        var config = AppConfiguration(rules: [rule])
        #expect(throws: RuleEditError.targetIsRouter) {
            try config.updateRule(rule.id, with: RuleDraft(sourceBundleIdentifier: slack, targetBrowserIdentifier: router),
                                  routerBundleIdentifier: router)
        }
        #expect(config.rules == [rule])
    }

    // MARK: removeRules / setRuleEnabled / setFallbackBrowser

    @Test func removeDeletesMultipleRulesAndKeepsOrderOfTheRest() {
        let rules = (0..<4).map { RoutingRule(sourceBundleIdentifier: "s.\($0)", targetBrowserIdentifier: edge) }
        var config = AppConfiguration(rules: rules)
        config.removeRules([rules[0].id, rules[2].id, UUID()])
        #expect(config.rules.map(\.id) == [rules[1].id, rules[3].id])
    }

    @Test func setEnabledTogglesOnlyThatRule() throws {
        let a = RoutingRule(sourceBundleIdentifier: "a.a", targetBrowserIdentifier: edge)
        let b = RoutingRule(sourceBundleIdentifier: "b.b", targetBrowserIdentifier: edge)
        var config = AppConfiguration(rules: [a, b])
        try config.setRuleEnabled(b.id, false)
        #expect(config.rules.map(\.isEnabled) == [true, false])
    }

    @Test func setEnabledOnUnknownRuleThrows() {
        var config = AppConfiguration()
        let missing = UUID()
        #expect(throws: RuleEditError.ruleNotFound(missing)) { try config.setRuleEnabled(missing, true) }
    }

    @Test func setFallbackTrimsAndStores() throws {
        var config = AppConfiguration()
        try config.setFallbackBrowser(" org.mozilla.firefox ", routerBundleIdentifier: router)
        #expect(config.fallbackBrowserIdentifier == "org.mozilla.firefox")
    }

    @Test func routerAsFallbackIsRejected() {
        var config = AppConfiguration()
        #expect(throws: RuleEditError.targetIsRouter) {
            try config.setFallbackBrowser(router, routerBundleIdentifier: router)
        }
        #expect(config.fallbackBrowserIdentifier == AppConfiguration.defaultFallbackBrowserIdentifier)
    }

    @Test func emptyOrInvalidFallbackIsRejected() {
        var config = AppConfiguration()
        #expect(throws: RuleEditError.emptyTarget) { try config.setFallbackBrowser(" ", routerBundleIdentifier: router) }
        #expect(throws: RuleEditError.invalidBundleIdentifier("safari")) {
            try config.setFallbackBrowser("safari", routerBundleIdentifier: router)
        }
    }
}
