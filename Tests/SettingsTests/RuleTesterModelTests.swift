import BrowserSupport
import Combine
import Foundation
import RouterCore
import Testing
@testable import SettingsSupport

private let chromeID = "com.google.Chrome"
private let testerApps = [
    app(slackID, "Slack", running: true),
    app("com.microsoft.VSCode", "Visual Studio Code"),
]

@MainActor
private func makeTester(
    _ config: AppConfiguration = AppConfiguration(),
    catalog: FakeCatalog = .standard
) async -> (RuleTesterModel, FakeEditor) {
    let editor = FakeEditor(config)
    let model = RuleTesterModel(
        editor: editor,
        registry: BrowserRegistry(catalog: catalog, ownBundleIdentifier: routerID),
        applications: ApplicationList(scanner: FakeScanner(apps: testerApps)),
        engine: RoutingEngine(routerBundleIdentifier: routerID))
    await model.loadApplications()
    return (model, editor)
}

private var chromeInstalled: FakeCatalog {
    var catalog = FakeCatalog.standard
    catalog.install(chromeID, name: "Google Chrome", browser: true)
    return catalog
}

@MainActor
@Suite("RuleTesterModel")
struct RuleTesterModelTests {
    private let slackToEdge = Rule(sourceBundleIdentifier: slackID, targetBrowserIdentifier: edgeID)
    private let meetToChrome = Rule(domain: "meet.google.com", targetBrowserIdentifier: chromeID)

    // MARK: Inputs

    @Test func startsWithUnknownSenderNoURLAndNoResult() async {
        let (model, _) = await makeTester()
        #expect(model.selectedApplication == nil)
        #expect(model.urlText.isEmpty)
        #expect(model.result == nil)
        #expect(model.apps.map(\.name) == ["Slack", "Visual Studio Code"])
    }

    @Test func whitespaceOnlyURLGivesNoResult() async {
        let (model, _) = await makeTester()
        model.urlText = "   "
        #expect(model.result == nil)
    }

    // MARK: R30 cases

    @Test func domainRule() async {
        let (model, _) = await makeTester(AppConfiguration(domainRules: [meetToChrome]), catalog: chromeInstalled)
        model.urlText = "https://meet.google.com/abc-defg-hij"
        #expect(model.result == .decided(browser: "Google Chrome", reason: "Rule for meet.google.com", note: nil))
    }

    @Test func aSiteOverridesTheChosenAppsRule() async {
        let config = AppConfiguration(rules: [slackToEdge], domainRules: [meetToChrome])
        let (model, _) = await makeTester(config, catalog: chromeInstalled)
        model.selectedApplication = slackID.lowercased()
        model.urlText = "https://meet.google.com/abc"
        #expect(model.result == .decided(
            browser: "Google Chrome", reason: "Rule for meet.google.com",
            note: "The rule for Slack was not used because a more specific rule matched"))
    }

    @Test func disabledAppRuleGivesNoNote() async {
        let disabled = Rule(sourceBundleIdentifier: slackID, targetBrowserIdentifier: edgeID, isEnabled: false)
        let (model, _) = await makeTester(
            AppConfiguration(rules: [disabled], domainRules: [meetToChrome]), catalog: chromeInstalled)
        model.selectedApplication = slackID.lowercased()
        model.urlText = "https://meet.google.com/abc"
        #expect(model.result == .decided(browser: "Google Chrome", reason: "Rule for meet.google.com", note: nil))
    }

    @Test func appRule() async {
        let (model, _) = await makeTester(AppConfiguration(rules: [slackToEdge], domainRules: [meetToChrome]))
        model.selectedApplication = slackID.lowercased()
        model.urlText = "https://example.com/page?token=secret#frag"
        #expect(model.result == .decided(browser: "Microsoft Edge", reason: "Rule for Slack", note: nil))
    }

    @Test func appAndSiteRule() async {
        let rule = Rule(sourceBundleIdentifier: slackID, domain: "github.com", targetBrowserIdentifier: chromeID)
        let (model, _) = await makeTester(AppConfiguration(routingRules: [rule]), catalog: chromeInstalled)
        model.selectedApplication = slackID.lowercased()
        model.urlText = "https://gist.github.com/abc"
        #expect(model.result == .decided(browser: "Google Chrome", reason: "Rule for Slack and github.com", note: nil))
    }

    @Test func appAndSiteOverrideASite() async {
        let config = AppConfiguration(routingRules: [
            Rule(domain: "github.com", targetBrowserIdentifier: edgeID),
            Rule(sourceBundleIdentifier: slackID, domain: "GitHub.com", targetBrowserIdentifier: chromeID),
        ])
        let (model, _) = await makeTester(config, catalog: chromeInstalled)
        model.selectedApplication = slackID.lowercased()
        model.urlText = "https://github.com/x"
        #expect(model.result == .decided(
            browser: "Google Chrome", reason: "Rule for Slack and GitHub.com",
            note: "The rule for github.com was not used because a more specific rule matched"))
    }

    @Test func aLongerSiteOverridesAppAndSite() async {
        let config = AppConfiguration(routingRules: [
            Rule(sourceBundleIdentifier: slackID, domain: "github.com", targetBrowserIdentifier: chromeID),
            Rule(domain: "gist.github.com", targetBrowserIdentifier: edgeID),
        ])
        let (model, _) = await makeTester(config, catalog: chromeInstalled)
        model.selectedApplication = slackID.lowercased()
        model.urlText = "https://gist.github.com/abc"
        #expect(model.result == .decided(
            browser: "Microsoft Edge", reason: "Rule for gist.github.com",
            note: "The rule for Slack and github.com was not used because a more specific rule matched"))
    }

    @Test func aLongerSiteOverridesASiteForAnUnknownSender() async {
        let config = AppConfiguration(routingRules: [
            Rule(domain: "github.com", targetBrowserIdentifier: edgeID),
            Rule(domain: "gist.github.com", targetBrowserIdentifier: chromeID),
        ])
        let (model, _) = await makeTester(config, catalog: chromeInstalled)
        model.urlText = "https://gist.github.com/abc"
        #expect(model.result == .decided(
            browser: "Google Chrome", reason: "Rule for gist.github.com",
            note: "The rule for github.com was not used because a more specific rule matched"))
    }

    /// The note names the rule the engine picks without the winner: the next one in check order only.
    @Test func theNoteNamesTheNextRuleOnly() async {
        let config = AppConfiguration(routingRules: [
            Rule(sourceBundleIdentifier: slackID, targetBrowserIdentifier: edgeID),
            Rule(domain: "github.com", targetBrowserIdentifier: safariID),
            Rule(sourceBundleIdentifier: slackID, domain: "github.com", targetBrowserIdentifier: chromeID),
        ])
        let (model, _) = await makeTester(config, catalog: chromeInstalled)
        model.selectedApplication = slackID.lowercased()
        model.urlText = "https://github.com"
        if case let .decided(_, _, note) = model.result {
            #expect(note == "The rule for github.com was not used because a more specific rule matched")
        } else {
            Issue.record("expected a decision")
        }
    }

    /// Duplicates of the winning rule are not less specific, so they never appear in the note.
    @Test func duplicatesOfTheWinningRuleGiveNoNote() async {
        let apps = AppConfiguration(routingRules: [
            Rule(sourceBundleIdentifier: slackID, targetBrowserIdentifier: edgeID), Rule(sourceBundleIdentifier: slackID.uppercased(), targetBrowserIdentifier: safariID),
        ])
        let (appModel, _) = await makeTester(apps)
        appModel.selectedApplication = slackID.lowercased()
        appModel.urlText = "https://example.com"
        #expect(appModel.result == .decided(browser: "Microsoft Edge", reason: "Rule for Slack", note: nil))

        let sites = AppConfiguration(routingRules: [
            Rule(domain: "github.com", targetBrowserIdentifier: edgeID),
            Rule(domain: "GitHub.com.", targetBrowserIdentifier: safariID),
        ])
        let (siteModel, _) = await makeTester(sites)
        siteModel.urlText = "https://github.com"
        #expect(siteModel.result == .decided(browser: "Microsoft Edge", reason: "Rule for github.com", note: nil))
    }

    @Test func noRuleForTheApp() async {
        let (model, _) = await makeTester(AppConfiguration(rules: [slackToEdge]))
        model.selectedApplication = "com.microsoft.vscode"
        model.urlText = "https://example.com"
        #expect(model.result == .decided(
            browser: "Safari", reason: "No rule for Visual Studio Code: fallback browser", note: nil))
    }

    @Test func unknownSender() async {
        let (model, _) = await makeTester(AppConfiguration(rules: [slackToEdge]))
        model.urlText = "https://example.com"
        #expect(model.result == .decided(browser: "Safari", reason: "Unknown sender: fallback browser", note: nil))
    }

    @Test func routingOff() async {
        let config = AppConfiguration(routingEnabled: false, rules: [slackToEdge], domainRules: [meetToChrome])
        let (model, _) = await makeTester(config, catalog: chromeInstalled)
        model.selectedApplication = slackID.lowercased()
        model.urlText = "https://meet.google.com/abc"
        #expect(model.result == .decided(browser: "Safari", reason: "Routing is off: fallback browser", note: nil))
    }

    @Test func browserNotInstalledNamesTheAlternative() async {
        let (model, _) = await makeTester(AppConfiguration(domainRules: [meetToChrome]))  // Chrome missing
        model.urlText = "https://meet.google.com/abc"
        #expect(model.result == .decided(
            browser: "\(chromeID) is not installed. You would be asked whether to open the link in Safari.",
            reason: "Rule for meet.google.com", note: nil))
    }

    @Test func browserNotInstalledWithoutAnAlternative() async {
        var catalog = FakeCatalog()
        catalog.install(slackID, name: "Slack")
        let (model, _) = await makeTester(AppConfiguration(rules: [slackToEdge]), catalog: catalog)  // no browsers
        model.selectedApplication = slackID.lowercased()
        model.urlText = "https://example.com"
        #expect(model.result == .decided(
            browser: "\(edgeID) is not installed. You would be asked what to do; no other browser is available.",
            reason: "Rule for Slack", note: nil))
    }

    @Test(arguments: [
        ("ftp://example.com/file", "Unsupported scheme: ftp"),
        ("mailto:someone@example.com", "Unsupported scheme: mailto"),
        ("https://", "URL has no host"),
        ("not a url", "Unparseable URL"),
    ])
    func invalidURLShowsTheValidationMessage(_ text: String, _ message: String) async {
        let (model, _) = await makeTester()
        model.urlText = text
        #expect(model.result == .invalidURL(message: message))
    }

    @Test func surroundingWhitespaceIsIgnored() async {
        let (model, _) = await makeTester(AppConfiguration(domainRules: [meetToChrome]), catalog: chromeInstalled)
        model.urlText = "  https://meet.google.com/abc\n"
        #expect(model.result == .decided(browser: "Google Chrome", reason: "Rule for meet.google.com", note: nil))
    }

    // MARK: Live configuration

    @Test func resultFollowsTheSavedConfiguration() async {
        let (model, editor) = await makeTester(catalog: chromeInstalled)
        model.urlText = "https://meet.google.com/abc"
        #expect(model.result == .decided(browser: "Safari", reason: "Unknown sender: fallback browser", note: nil))

        var changed = false
        let subscription = model.objectWillChange.sink { changed = true }
        editor.externalChange(AppConfiguration(domainRules: [meetToChrome]))
        #expect(changed)
        #expect(model.result == .decided(browser: "Google Chrome", reason: "Rule for meet.google.com", note: nil))
        subscription.cancel()
    }

    @Test func testingNeverChangesTheConfiguration() async {
        let (model, editor) = await makeTester(AppConfiguration(rules: [slackToEdge]))
        model.selectedApplication = slackID.lowercased()
        model.urlText = "https://example.com"
        _ = model.result
        #expect(editor.updateCount == 0)
    }

    // MARK: Privacy

    @Test func dismissClearsTheURL() async {
        let (model, _) = await makeTester()
        model.urlText = "https://example.com/private?token=secret"
        model.dismiss()
        #expect(model.urlText.isEmpty)
        #expect(model.result == nil)
    }
}
