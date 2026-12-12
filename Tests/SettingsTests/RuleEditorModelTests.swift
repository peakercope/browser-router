import BrowserSupport
import Foundation
import RouterCore
import Testing
@testable import SettingsSupport

private let installedApps = [
    app(slackID, "Slack", running: true),
    app("com.microsoft.VSCode", "Visual Studio Code"),
    app("ru.keepcoder.Telegram", "Telegram"),
]

@MainActor
private func makeEditor(
    _ mode: RuleEditorModel.Mode = .add,
    config: AppConfiguration = AppConfiguration(),
    catalog: FakeCatalog = .standard,
    apps: [InstalledApplication] = installedApps,
    prefilledSource: String = "",
    prefilledSite: String = ""
) async -> (RuleEditorModel, FakeEditor) {
    let editor = FakeEditor(config)
    let model = RuleEditorModel(
        mode: mode, editor: editor,
        registry: BrowserRegistry(catalog: catalog, ownBundleIdentifier: routerID),
        applications: ApplicationList(scanner: FakeScanner(apps: apps)),
        routerBundleIdentifier: routerID, prefilledSourceBundleIdentifier: prefilledSource, prefilledSite: prefilledSite)
    await model.loadApplications()
    return (model, editor)
}

@MainActor
@Suite("RuleEditorModel")
struct RuleEditorModelTests {
    // MARK: App list

    @Test func scanningStateAndResults() async {
        actor Gate {
            private var continuation: CheckedContinuation<Void, Never>?
            private var isOpen = false
            func wait() async {
                if isOpen { return }
                await withCheckedContinuation { continuation = $0 }
            }
            func open() {
                isOpen = true
                continuation?.resume()
                continuation = nil
            }
        }
        struct GatedScanner: ApplicationScanning {
            let gate: Gate
            func scan() async -> [InstalledApplication] {
                await gate.wait()
                return installedApps
            }
        }

        let gate = Gate()
        let model = RuleEditorModel(
            mode: .add, editor: FakeEditor(),
            registry: BrowserRegistry(catalog: FakeCatalog.standard, ownBundleIdentifier: routerID),
            applications: ApplicationList(scanner: GatedScanner(gate: gate)), routerBundleIdentifier: routerID)
        #expect(model.apps.isEmpty)
        #expect(model.isScanning == false)

        let loading = Task { await model.loadApplications() }
        for _ in 0..<100 where !model.isScanning { await Task.yield() }
        #expect(model.isScanning)
        await gate.open()
        await loading.value
        #expect(model.isScanning == false)
        #expect(model.apps.map(\.name) == ["Slack", "Telegram", "Visual Studio Code"])
    }

    @Test func applicationListIsCachedUntilRefresh() async {
        final class CountingScanner: ApplicationScanning, @unchecked Sendable {
            var calls = 0
            func scan() async -> [InstalledApplication] { calls += 1; return installedApps }
        }
        let scanner = CountingScanner()
        let list = ApplicationList(scanner: scanner)
        _ = await list.load()
        _ = await list.load()
        #expect(scanner.calls == 1)
        list.invalidate()
        _ = await list.load()
        #expect(scanner.calls == 2)
    }

    @Test func searchFiltersByNameAndBundleIDCaseInsensitively() async {
        let (model, _) = await makeEditor()
        model.searchText = "visual"
        #expect(model.filteredApps.map(\.name) == ["Visual Studio Code"])
        model.searchText = "KEEPCODER"
        #expect(model.filteredApps.map(\.name) == ["Telegram"])
        model.searchText = "  "
        #expect(model.filteredApps.count == 3)
    }

    // MARK: Choosing the source

    @Test func selectingFromListSetsSource() async {
        let (model, _) = await makeEditor()
        model.selectedSource = installedApps[0].id
        #expect(model.sourceBundleIdentifier == slackID)
        #expect(model.sourceDisplayName == "Slack")
    }

    @Test func manualBundleIDPath() async {
        let (model, editor) = await makeEditor()
        model.manualBundleID = " com.hnc.Discord "
        model.applyManualBundleID()
        model.target = edgeID

        #expect(model.sourceBundleIdentifier == "com.hnc.Discord")
        #expect(model.selectedSource == nil)
        #expect(model.sourceDisplayName == "com.hnc.Discord")
        #expect(model.canSave)
        #expect(model.save())
        #expect(editor.configuration.routingRules.map(\.sourceBundleIdentifier) == ["com.hnc.Discord"])
    }

    @Test func invalidManualBundleIDShowsMessage() async {
        let (model, _) = await makeEditor()
        model.manualBundleID = "discord"
        model.applyManualBundleID()
        model.target = edgeID
        #expect(model.validationMessage != nil)
        #expect(!model.canSave)
    }

    @Test func chooseApplicationPath() async {
        var catalog = FakeCatalog.standard
        catalog.install("com.example.portable", name: "Portable")
        let (model, _) = await makeEditor(catalog: catalog)

        model.chooseSource(applicationAt: URL(fileURLWithPath: "/Applications/Portable.app"))

        #expect(model.sourceBundleIdentifier == "com.example.portable")
        #expect(model.selectedSource == "com.example.portable")
        #expect(model.apps.contains { $0.bundleIdentifier == "com.example.portable" })
    }

    @Test func choosingAnAppWithoutBundleIDShowsMessage() async {
        var catalog = FakeCatalog.standard
        catalog.install(nil, name: "Odd")
        let (model, _) = await makeEditor(catalog: catalog)
        model.chooseSource(applicationAt: URL(fileURLWithPath: "/Applications/Odd.app"))
        #expect(model.sourceBundleIdentifier.isEmpty)
        #expect(model.validationMessage != nil)
    }

    @Test func chooseTargetWithOther() async {
        var catalog = FakeCatalog.standard
        catalog.install("org.mozilla.firefox", name: "Firefox")
        let (model, _) = await makeEditor(catalog: catalog)
        model.chooseTarget(applicationAt: URL(fileURLWithPath: "/Applications/Firefox.app"))
        #expect(model.target == "org.mozilla.firefox")
        #expect(model.targetOptions.last?.title == "Firefox")
    }

    // MARK: Validation and saving

    @Test func canSaveRequiresSourceAndTarget() async {
        let (model, _) = await makeEditor()
        #expect(!model.canSave)
        #expect(model.validationMessage == nil)  // nothing chosen yet: no nagging
        model.selectedSource = installedApps[0].id
        #expect(!model.canSave)
        model.target = edgeID
        #expect(model.canSave)
    }

    @Test func canSaveIsFalseWhenReadOnly() async {
        let (model, editor) = await makeEditor()
        model.selectedSource = installedApps[0].id
        model.target = edgeID
        editor.externalChange(editor.configuration, writable: false)
        #expect(!model.canSave)
        #expect(!model.save())
        #expect(editor.updateCount == 0)
    }

    /// The sheet stays on screen for a moment after Add while it closes: the rule it just saved is
    /// not shown as a duplicate of itself, and Add can't be pressed again.
    @Test func noDuplicateWarningAfterASuccessfulAdd() async {
        let (model, _) = await makeEditor(prefilledSource: slackID, prefilledSite: "github.com")
        model.target = edgeID
        #expect(model.save())
        #expect(model.validationMessage == nil)
        #expect(model.duplicateRuleID == nil)
        #expect(!model.canSave)
    }

    @Test func addSavesAndAppendsRule() async {
        let existing = Rule(sourceBundleIdentifier: "com.microsoft.VSCode", targetBrowserIdentifier: edgeID)
        let (model, editor) = await makeEditor(config: AppConfiguration(rules: [existing]))
        model.selectedSource = installedApps[0].id
        model.target = edgeID
        #expect(model.save())
        #expect(editor.configuration.routingRules.map(\.sourceBundleIdentifier) == ["com.microsoft.VSCode", slackID])
        #expect(editor.configuration.routingRules[1].isEnabled)
    }

    @Test func duplicateSourceShowsMessageAndOffersEditExisting() async {
        let existing = Rule(sourceBundleIdentifier: slackID, targetBrowserIdentifier: edgeID, isEnabled: false)
        let (model, editor) = await makeEditor(config: AppConfiguration(rules: [existing]))
        model.selectedSource = installedApps[0].id
        model.target = safariID

        #expect(model.validationMessage == "A rule for Slack already exists")
        #expect(model.duplicateRuleID == existing.id)
        #expect(!model.canSave)
        #expect(!model.save())
        #expect(editor.updateCount == 0)

        model.editExisting()
        #expect(model.mode == .edit(existing.id))
        #expect(model.target == edgeID)  // prefilled from the existing rule
        #expect(model.validationMessage == nil)
        #expect(model.canSave)
    }

    @Test func editModePrefillsAndUpdatesInPlace() async {
        let rule = Rule(sourceBundleIdentifier: slackID, targetBrowserIdentifier: edgeID, isEnabled: false)
        let other = Rule(sourceBundleIdentifier: "com.microsoft.VSCode", targetBrowserIdentifier: edgeID)
        let (model, editor) = await makeEditor(.edit(rule.id), config: AppConfiguration(rules: [rule, other]))

        #expect(model.sourceBundleIdentifier == slackID)
        #expect(model.selectedSource == installedApps[0].id)
        #expect(model.target == edgeID)
        #expect(model.canSave)

        model.target = safariID
        #expect(model.save())
        #expect(editor.configuration.routingRules.map(\.id) == [rule.id, other.id])
        #expect(editor.configuration.routingRules[0].targetBrowserIdentifier == safariID)
        #expect(editor.configuration.routingRules[0].isEnabled == false)  // enabled state preserved
    }

    @Test func saveFailureShowsMessageAndKeepsSheetOpen() async {
        let (model, editor) = await makeEditor()
        model.selectedSource = installedApps[0].id
        model.target = edgeID
        editor.storeError = .writeFailed("Disk full")
        #expect(!model.save())
        #expect(model.validationMessage == "Can't save: Disk full")
    }

    @Test func routerIsRejectedAsTarget() async {
        var catalog = FakeCatalog.standard
        catalog.install(routerID, name: "Browser Router")
        let (model, _) = await makeEditor(catalog: catalog)
        model.selectedSource = installedApps[0].id
        model.chooseTarget(applicationAt: URL(fileURLWithPath: "/Applications/Browser Router.app"))
        #expect(!model.canSave)
        #expect(model.validationMessage != nil)
    }

    @Test func titles() async {
        let rule = Rule(sourceBundleIdentifier: slackID, targetBrowserIdentifier: edgeID)
        let (add, _) = await makeEditor()
        let (edit, _) = await makeEditor(.edit(rule.id), config: AppConfiguration(rules: [rule]))
        #expect(add.title == "Add Rule")
        #expect(add.saveButtonTitle == "Add")
        #expect(edit.title == "Edit Rule")
        #expect(edit.saveButtonTitle == "Save")
    }
}

private let github = "github.com"
private let domainHint =
    "Enter a domain like example.com. Subdomains are included, so leave out *., https://, the path and the port."

/// From (Any app or an app) and Links to (Any website or a site).
@MainActor
@Suite("RuleEditorModel — app and site")
struct RuleEditorModelAppAndSiteTests {
    @Test func aNewSheetHasNoAppChosenAndLinksToAnyWebsite() async {
        let (model, _) = await makeEditor()
        #expect(!model.isAnyApp)
        #expect(model.sourceBundleIdentifier.isEmpty)
        #expect(model.isAnyWebsite)
        #expect(model.site.isEmpty)
        #expect(!model.canSave)
        #expect(model.validationMessage == nil)
    }

    @Test func anyAppAndAnyWebsiteAsksForAnAppOrASite() async {
        let (model, editor) = await makeEditor()
        model.target = edgeID
        model.isAnyApp = true
        #expect(model.validationMessage == "Choose an app or enter a site")
        #expect(!model.canSave)
        #expect(!model.save())
        #expect(editor.updateCount == 0)
    }

    @Test func choosingAnAppLeavesAnyApp() async {
        var catalog = FakeCatalog.standard
        catalog.install("com.example.portable", name: "Portable")
        let (model, _) = await makeEditor(catalog: catalog)
        model.isAnyApp = true
        #expect(model.selectedSource == nil)
        model.selectedSource = installedApps[0].id
        #expect(!model.isAnyApp)
        #expect(model.selectedSource == installedApps[0].id)

        model.isAnyApp = true
        model.manualBundleID = "com.hnc.Discord"
        model.applyManualBundleID()
        #expect(!model.isAnyApp)

        model.isAnyApp = true
        model.chooseSource(applicationAt: URL(fileURLWithPath: "/Applications/Portable.app"))
        #expect(!model.isAnyApp)
        #expect(model.sourceBundleIdentifier == "com.example.portable")
    }

    @Test func addsARuleForASiteFromAnyApp() async {
        let (model, editor) = await makeEditor()
        model.isAnyApp = true
        model.isAnyWebsite = false
        model.site = " GitHub.com "
        model.target = edgeID
        #expect(model.validationMessage == nil)
        #expect(model.canSave)
        #expect(model.save())
        let saved = editor.configuration.routingRules.last
        #expect(saved?.sourceBundleIdentifier == nil)
        #expect(saved?.domain == "GitHub.com")  // trimmed, otherwise as entered
        #expect(saved?.targetBrowserIdentifier == edgeID)
    }

    @Test func addsARuleForAnAppAndASite() async {
        let siteRule = Rule(domain: github, targetBrowserIdentifier: safariID)
        let (model, editor) = await makeEditor(config: AppConfiguration(routingRules: [siteRule]))
        model.selectedSource = installedApps[0].id
        model.isAnyWebsite = false
        model.site = github
        model.target = edgeID
        #expect(model.validationMessage == nil)
        #expect(model.save())
        let rules = editor.configuration.routingRules
        #expect(rules.count == 2)
        #expect(rules[1].sourceBundleIdentifier == slackID)
        #expect(rules[1].domain == github)
        #expect(rules[1].targetBrowserIdentifier == edgeID)
    }

    @Test func anEmptySiteBlocksAddWithoutAMessage() async {
        let (model, _) = await makeEditor()
        model.selectedSource = installedApps[0].id
        model.target = edgeID
        model.isAnyWebsite = false
        #expect(model.validationMessage == nil)
        #expect(!model.canSave)
    }

    @Test(arguments: ["https://github.com/x", "*.github.com", "github.com:443", "not a site"])
    func anInvalidSiteShowsTheDomainHint(site: String) async {
        let (model, _) = await makeEditor()
        model.selectedSource = installedApps[0].id
        model.target = edgeID
        model.isAnyWebsite = false
        model.site = site
        #expect(model.validationMessage == domainHint)
        #expect(!model.canSave)
    }

    @Test func appAndTargetErrorsKeepTodaysTexts() async {
        var catalog = FakeCatalog.standard
        catalog.install(routerID, name: "Browser Router")
        let (model, _) = await makeEditor(catalog: catalog)
        model.isAnyWebsite = false
        model.site = github
        model.target = edgeID
        model.manualBundleID = "discord"
        model.applyManualBundleID()
        #expect(model.validationMessage == "“discord” isn't a valid bundle identifier")
        model.manualBundleID = routerID
        model.applyManualBundleID()
        #expect(model.validationMessage == "Browser Router can't be a rule's source application")
        model.isAnyApp = true
        model.chooseTarget(applicationAt: URL(fileURLWithPath: "/Applications/Browser Router.app"))
        #expect(model.validationMessage == "Browser Router can't open links itself; choose another browser")
        #expect(!model.canSave)
    }

    @Test func aDuplicateSiteRuleOffersEditExisting() async {
        let existing = Rule(domain: "GitHub.com.", targetBrowserIdentifier: safariID, isEnabled: false)
        let (model, editor) = await makeEditor(config: AppConfiguration(routingRules: [existing]))
        model.isAnyApp = true
        model.isAnyWebsite = false
        model.site = github
        model.target = edgeID
        #expect(model.validationMessage == "A rule for this domain already exists")
        #expect(model.duplicateRuleID == existing.id)
        #expect(!model.canSave)
        #expect(!model.save())
        #expect(editor.updateCount == 0)

        model.editExisting()
        #expect(model.mode == .edit(existing.id))
        #expect(model.isAnyApp)
        #expect(!model.isAnyWebsite)
        #expect(model.site == "GitHub.com.")
        #expect(model.target == safariID)
        #expect(model.validationMessage == nil)
        #expect(model.canSave)
    }

    @Test func aDuplicateAppAndSiteRuleOffersEditExisting() async {
        let siteRule = Rule(domain: github, targetBrowserIdentifier: safariID)
        let existing = Rule(sourceBundleIdentifier: slackID.uppercased(), domain: github, targetBrowserIdentifier: safariID)
        let (model, _) = await makeEditor(config: AppConfiguration(routingRules: [siteRule, existing]))
        model.selectedSource = installedApps[0].id
        model.isAnyWebsite = false
        model.site = github
        model.target = edgeID
        #expect(model.validationMessage == "A rule for this app and site already exists")
        #expect(model.duplicateRuleID == existing.id)
        #expect(!model.canSave)
    }

    @Test func aDuplicateIsOfferedBeforeABrowserIsChosen() async {
        let existing = Rule(sourceBundleIdentifier: slackID, domain: github, targetBrowserIdentifier: safariID)
        let (model, _) = await makeEditor(config: AppConfiguration(routingRules: [existing]))
        model.selectedSource = installedApps[0].id
        model.isAnyWebsite = false
        model.site = github
        #expect(model.target.isEmpty)
        #expect(model.validationMessage == "A rule for this app and site already exists")
        #expect(model.duplicateRuleID == existing.id)
        #expect(!model.canSave)
    }

    @Test func aPrefilledAppLinksToAnyWebsite() async {
        let (model, _) = await makeEditor(prefilledSource: slackID)
        #expect(!model.isAnyApp)
        #expect(model.sourceBundleIdentifier == slackID)
        #expect(model.isAnyWebsite)
    }

    @Test func aPrefilledSiteIsForAnyApp() async {
        let (model, _) = await makeEditor(prefilledSite: github)
        #expect(model.isAnyApp)
        #expect(!model.isAnyWebsite)
        #expect(model.site == github)
        model.target = edgeID
        #expect(model.canSave)
    }

    @Test func aPrefilledAppAndSite() async {
        let (model, _) = await makeEditor(prefilledSource: slackID, prefilledSite: github)
        #expect(!model.isAnyApp)
        #expect(model.sourceBundleIdentifier == slackID)
        #expect(!model.isAnyWebsite)
        #expect(model.site == github)
    }

    @Test func editingCanChangeAConditionToOrFromAny() async {
        let siteRule = Rule(domain: github, targetBrowserIdentifier: edgeID)
        let appRule = Rule(sourceBundleIdentifier: slackID, targetBrowserIdentifier: safariID, isEnabled: false)
        let rules = [siteRule, appRule]

        // A site rule gets an app.
        let (first, firstEditor) = await makeEditor(.edit(siteRule.id), config: AppConfiguration(routingRules: rules))
        #expect(first.isAnyApp)
        #expect(first.site == github)
        first.selectedSource = installedApps[0].id
        #expect(first.save())
        #expect(firstEditor.configuration.routingRules.map(\.id) == [siteRule.id, appRule.id])
        #expect(firstEditor.configuration.routingRules[0].sourceBundleIdentifier == slackID)
        #expect(firstEditor.configuration.routingRules[0].domain == github)

        // An app rule becomes a rule for a site from any app; its position and enabled state stay.
        let (second, secondEditor) = await makeEditor(.edit(appRule.id), config: AppConfiguration(routingRules: rules))
        #expect(!second.isAnyApp)
        #expect(second.isAnyWebsite)
        second.isAnyApp = true
        second.isAnyWebsite = false
        second.site = "example.com"
        #expect(second.save())
        let changed = secondEditor.configuration.routingRules[1]
        #expect(changed.id == appRule.id)
        #expect(changed.sourceBundleIdentifier == nil)
        #expect(changed.domain == "example.com")
        #expect(changed.isEnabled == false)

        // A rule for an app and a site drops its site.
        let both = Rule(sourceBundleIdentifier: slackID, domain: github, targetBrowserIdentifier: edgeID)
        let (third, thirdEditor) = await makeEditor(.edit(both.id), config: AppConfiguration(routingRules: [both]))
        third.isAnyWebsite = true
        #expect(third.save())
        #expect(thirdEditor.configuration.routingRules[0].sourceBundleIdentifier == slackID)
        #expect(thirdEditor.configuration.routingRules[0].domain == nil)
    }

    @Test func readOnlyRefusesChanges() async {
        let (model, editor) = await makeEditor()
        model.isAnyApp = true
        model.isAnyWebsite = false
        model.site = github
        model.target = edgeID
        #expect(model.canSave)
        editor.externalChange(editor.configuration, writable: false)
        #expect(!model.canSave)
        #expect(!model.save())
        #expect(model.validationMessage == "Can't save: the configuration file is read-only until it is fixed")
        #expect(editor.updateCount == 0)
    }
}
