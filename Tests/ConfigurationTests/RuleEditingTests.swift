import Foundation
import Testing
@testable import RouterCore

private let router = "com.peakercope.BrowserRouter"
private let slack = "com.tinyspeck.slackmacgap"
private let edge = "com.microsoft.edgemac"

@Suite("RuleEditing")
struct RuleEditingTests {
    // MARK: setFallbackBrowser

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

/// Editing `routingRules`: one rule with an app, a site or both.
@Suite("RuleEditing — routingRules")
struct RoutingRuleEditingTests {
    let chrome = "com.google.Chrome"

    let slackAndGitHub = Rule(sourceBundleIdentifier: slack, domain: "github.com", targetBrowserIdentifier: "com.google.Chrome")
    let gitHub = Rule(domain: "github.com", targetBrowserIdentifier: edge)
    let slackOnly = Rule(sourceBundleIdentifier: slack, targetBrowserIdentifier: "org.mozilla.firefox")
    let vscodeAndBuecher = Rule(
        sourceBundleIdentifier: "com.microsoft.VSCode", domain: "Bücher.de", targetBrowserIdentifier: edge, isEnabled: false)

    var config: AppConfiguration {
        AppConfiguration(routingRules: [slackAndGitHub, gitHub, slackOnly, vscodeAndBuecher])
    }

    func draft(_ app: String?, _ site: String?, _ target: String = "com.google.Chrome", enabled: Bool = true) -> RoutingRuleDraft {
        RoutingRuleDraft(sourceBundleIdentifier: app, domain: site, targetBrowserIdentifier: target, isEnabled: enabled)
    }

    // MARK: Add

    @Test func addAppendsTheRuleAndReturnsItsID() throws {
        var config = config
        let id = try config.addRoutingRule(draft(slack, "gist.github.com"), routerBundleIdentifier: router)

        #expect(Array(config.routingRules.dropLast()) == self.config.routingRules)
        #expect(config.routingRules.last == Rule(
            id: id, sourceBundleIdentifier: slack, domain: "gist.github.com", targetBrowserIdentifier: chrome))
    }

    @Test func anyIsStoredAsNoCondition() throws {
        var config = AppConfiguration()
        try config.addRoutingRule(draft(nil, "a.com"), routerBundleIdentifier: router)
        try config.addRoutingRule(draft(slack, nil), routerBundleIdentifier: router)

        #expect(config.routingRules.map(\.sourceBundleIdentifier) == [nil, slack])
        #expect(config.routingRules.map(\.domain) == ["a.com", nil])
    }

    /// A4: values are trimmed and stored as entered; comparisons use the canonical forms.
    @Test func addTrimsValuesButKeepsThemAsEntered() throws {
        var config = AppConfiguration()
        try config.addRoutingRule(draft("  com.Example.App \n", " Bücher.DE. ", " \(edge) "), routerBundleIdentifier: router)

        #expect(config.routingRules[0].sourceBundleIdentifier == "com.Example.App")
        #expect(config.routingRules[0].domain == "Bücher.DE.")
        #expect(config.routingRules[0].targetBrowserIdentifier == edge)
    }

    @Test func addKeepsTheDraftsEnabledState() throws {
        var config = AppConfiguration()
        try config.addRoutingRule(draft(slack, nil, enabled: false), routerBundleIdentifier: router)
        #expect(config.routingRules[0].isEnabled == false)
    }

    // MARK: Errors

    @Test(arguments: [
        (nil, nil, chromeID, RuleEditError.noCondition),
        ("  ", "a.com", chromeID, .emptySource),
        ("no-dot", nil, chromeID, .invalidBundleIdentifier("no-dot")),
        (" has space.app ", nil, chromeID, .invalidBundleIdentifier("has space.app")),
        ("COM.PEAKERCOPE.BROWSERROUTER", nil, chromeID, .sourceIsRouter),
        (slack, " \n", chromeID, .emptyDomain),
        (nil, " https://google.com ", chromeID, .invalidDomain("https://google.com")),
        (nil, "*.google.com", chromeID, .invalidDomain("*.google.com")),
        (nil, "127.0.0.1", chromeID, .invalidDomain("127.0.0.1")),
        (slack, "a.com", " ", .emptyTarget),
        (slack, "a.com", "edge", .invalidBundleIdentifier("edge")),
        (slack, "a.com", "com.peakercope.browserrouter", .targetIsRouter),
    ] as [(String?, String?, String, RuleEditError)])
    func invalidInputIsRejectedAndNothingChanges(app: String?, site: String?, target: String, error: RuleEditError) {
        var config = config
        #expect(throws: error) { try config.addRoutingRule(draft(app, site, target), routerBundleIdentifier: router) }
        #expect(config == self.config)
    }

    /// Same app (or both Any) and same canonical site (or both Any), enabled or not.
    @Test(arguments: [
        ("COM.TINYSPECK.SLACKMACGAP", "GitHub.com.", 0),
        (nil, " github.com", 1),
        ("com.tinyspeck.SlackMacGap", nil, 2),
        ("com.microsoft.vscode", "xn--bcher-kva.de", 3),  // a disabled rule counts
    ] as [(String?, String?, Int)])
    func aDuplicateNamesTheExistingRule(app: String?, site: String?, existingIndex: Int) {
        var config = config
        #expect(throws: RuleEditError.duplicateRule(existing: config.routingRules[existingIndex].id)) {
            try config.addRoutingRule(draft(app, site), routerBundleIdentifier: router)
        }
        #expect(config == self.config)
    }

    /// Duplicates are checked before the browser, so the sheet can offer Edit Existing before one is chosen.
    @Test(arguments: ["", " ", "edge", "com.peakercope.browserrouter"])
    func aDuplicateIsReportedBeforeTheBrowserIsChecked(target: String) {
        var config = config
        #expect(throws: RuleEditError.duplicateRule(existing: slackAndGitHub.id)) {
            try config.addRoutingRule(draft(slack, "github.com", target), routerBundleIdentifier: router)
        }
        #expect(config == self.config)
    }

    @Test(arguments: [
        (slack, "gist.github.com"),  // a subdomain is a different site
        ("com.apple.mail", "github.com"),
        (nil, "gist.github.com"),
        ("com.microsoft.VSCode", nil),
        (nil, "bücher.de"),
    ] as [(String?, String?)])
    func rulesThatDifferInAppOrSiteAreNotDuplicates(app: String?, site: String?) throws {
        var config = config
        try config.addRoutingRule(draft(app, site), routerBundleIdentifier: router)
        #expect(config.routingRules.count == 5)
    }

    /// An empty condition in the file isn't Any, so it never makes a duplicate of an Any condition.
    @Test func anEmptyConditionInTheFileIsNotAny() throws {
        var config = AppConfiguration(routingRules: [
            Rule(sourceBundleIdentifier: slack, domain: "", targetBrowserIdentifier: edge),
            Rule(sourceBundleIdentifier: "", domain: "a.com", targetBrowserIdentifier: edge),
        ])
        try config.addRoutingRule(draft(slack, nil), routerBundleIdentifier: router)
        try config.addRoutingRule(draft(nil, "a.com"), routerBundleIdentifier: router)
        #expect(config.routingRules.count == 4)
    }

    // MARK: Update

    @Test func updateKeepsIDAndPositionAndChangesOnlyThatRule() throws {
        var config = config
        try config.updateRoutingRule(
            gitHub.id, with: draft(nil, " gitlab.com ", " \(chrome) ", enabled: false), routerBundleIdentifier: router)

        var expected = self.config.routingRules
        expected[1] = Rule(id: gitHub.id, domain: "gitlab.com", targetBrowserIdentifier: chrome, isEnabled: false)
        #expect(config.routingRules == expected)
    }

    @Test func updateCanChangeAConditionToAndFromAny() throws {
        var config = config
        try config.updateRoutingRule(slackOnly.id, with: draft(nil, "example.com"), routerBundleIdentifier: router)
        #expect(config.routingRules[2].sourceBundleIdentifier == nil)
        #expect(config.routingRules[2].domain == "example.com")

        try config.updateRoutingRule(slackOnly.id, with: draft(slack, nil), routerBundleIdentifier: router)
        #expect(config.routingRules[2].sourceBundleIdentifier == slack)
        #expect(config.routingRules[2].domain == nil)
        #expect(config.routingRules[2].id == slackOnly.id)
    }

    @Test func theRuleBeingEditedIsNotItsOwnDuplicate() throws {
        var config = config
        try config.updateRoutingRule(
            slackAndGitHub.id, with: draft("COM.TINYSPECK.SLACKMACGAP", "GITHUB.COM", edge), routerBundleIdentifier: router)
        #expect(config.routingRules[0].targetBrowserIdentifier == edge)
        #expect(config.routingRules[0].domain == "GITHUB.COM")
    }

    @Test func updateToAnotherRulesConditionsIsADuplicate() {
        var config = config
        #expect(throws: RuleEditError.duplicateRule(existing: gitHub.id)) {
            try config.updateRoutingRule(slackAndGitHub.id, with: draft(nil, "github.com"), routerBundleIdentifier: router)
        }
        #expect(config == self.config)
    }

    @Test func updateValidatesTheDraft() {
        var config = config
        #expect(throws: RuleEditError.noCondition) {
            try config.updateRoutingRule(gitHub.id, with: draft(nil, nil), routerBundleIdentifier: router)
        }
        #expect(config == self.config)
    }

    @Test func updateOfAMissingRuleThrows() {
        var config = config
        let missing = UUID()
        #expect(throws: RuleEditError.ruleNotFound(missing)) {
            try config.updateRoutingRule(missing, with: draft(slack, "a.com"), routerBundleIdentifier: router)
        }
    }

    // MARK: Remove and enable

    @Test func removeDeletesTheGivenRulesAndKeepsTheOrderOfTheRest() {
        var config = config
        config.removeRoutingRules([slackAndGitHub.id, slackOnly.id, UUID()])
        #expect(config.routingRules == [gitHub, vscodeAndBuecher])
    }

    @Test func setEnabledChangesOnlyThatRule() throws {
        var config = config
        try config.setRoutingRuleEnabled(vscodeAndBuecher.id, true)
        try config.setRoutingRuleEnabled(gitHub.id, false)

        #expect(config.routingRules.map(\.isEnabled) == [true, false, true, true])
        #expect(config.routingRules.map(\.id) == self.config.routingRules.map(\.id))
    }

    @Test func setEnabledOnAMissingRuleThrows() {
        var config = config
        let missing = UUID()
        #expect(throws: RuleEditError.ruleNotFound(missing)) { try config.setRoutingRuleEnabled(missing, true) }
    }
}

private let chromeID = "com.google.Chrome"
