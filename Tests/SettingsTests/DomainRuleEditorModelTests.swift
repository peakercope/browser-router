import BrowserSupport
import Foundation
import RouterCore
import Testing
@testable import SettingsSupport

private let invalidDomainHint =
    "Enter a domain like example.com. Subdomains are included, so leave out *., https://, the path and the port."

@MainActor
private func makeEditor(
    _ mode: DomainRuleEditorModel.Mode = .add,
    config: AppConfiguration = AppConfiguration(),
    catalog: FakeCatalog = .standard
) -> (DomainRuleEditorModel, FakeEditor) {
    let editor = FakeEditor(config)
    let model = DomainRuleEditorModel(
        mode: mode, editor: editor,
        registry: BrowserRegistry(catalog: catalog, ownBundleIdentifier: routerID),
        routerBundleIdentifier: routerID)
    return (model, editor)
}

@MainActor
@Suite("DomainRuleEditorModel")
struct DomainRuleEditorModelTests {
    private let meetRule = DomainRule(domain: "meet.google.com", targetBrowserIdentifier: edgeID)

    // MARK: Validation

    @Test func canSaveRequiresDomainAndTarget() {
        let (model, _) = makeEditor()
        #expect(!model.canSave)
        #expect(model.validationMessage == nil)  // nothing entered yet: no nagging
        model.domain = "meet.google.com"
        #expect(!model.canSave)
        #expect(model.validationMessage == nil)
        model.target = edgeID
        #expect(model.canSave)
        #expect(model.validationMessage == nil)
    }

    @Test func targetWithoutDomainIsNotAnError() {
        let (model, _) = makeEditor()
        model.target = edgeID
        model.domain = "   "
        #expect(!model.canSave)
        #expect(model.validationMessage == nil)
    }

    @Test(arguments: ["*.google.com", "https://meet.google.com", "meet.google.com/abc", "meet.google.com:443", "1.2.3.4"])
    func invalidDomainShowsTheHint(_ text: String) {
        let (model, _) = makeEditor()
        model.domain = text
        #expect(model.validationMessage == invalidDomainHint)
        model.target = edgeID
        #expect(model.validationMessage == invalidDomainHint)
        #expect(!model.canSave)
    }

    @Test func canSaveIsFalseWhenReadOnly() {
        let (model, editor) = makeEditor()
        model.domain = "meet.google.com"
        model.target = edgeID
        editor.externalChange(editor.configuration, writable: false)
        #expect(!model.canSave)
        #expect(!model.save())
        #expect(editor.updateCount == 0)
        #expect(model.validationMessage?.contains("read-only") == true)
    }

    @Test func routerIsRejectedAsTarget() {
        var catalog = FakeCatalog.standard
        catalog.install(routerID, name: "Browser Router")
        let (model, _) = makeEditor(catalog: catalog)
        model.domain = "meet.google.com"
        model.chooseTarget(applicationAt: URL(fileURLWithPath: "/Applications/Browser Router.app"))
        #expect(model.target == routerID)
        #expect(!model.canSave)
        #expect(model.validationMessage != nil)
    }

    // MARK: Target choices

    @Test func targetOptionsComeFromDiscoveredBrowsers() {
        let (model, _) = makeEditor()
        #expect(Set(model.targetOptions.map(\.bundleIdentifier)) == [safariID, edgeID])
    }

    @Test func chooseTargetWithOther() {
        var catalog = FakeCatalog.standard
        catalog.install("com.google.Chrome", name: "Google Chrome")
        let (model, _) = makeEditor(catalog: catalog)
        model.chooseTarget(applicationAt: URL(fileURLWithPath: "/Applications/Google Chrome.app"))
        #expect(model.target == "com.google.Chrome")
        #expect(model.targetOptions.last?.title == "Google Chrome")
    }

    @Test func choosingAnAppWithoutBundleIDShowsMessage() {
        var catalog = FakeCatalog.standard
        catalog.install(nil, name: "Odd")
        let (model, _) = makeEditor(catalog: catalog)
        model.chooseTarget(applicationAt: URL(fileURLWithPath: "/Applications/Odd.app"))
        #expect(model.target.isEmpty)
        #expect(model.validationMessage == "“Odd” has no bundle identifier")

        model.domain = "meet.google.com"  // the next change clears it
        #expect(model.validationMessage == nil)
    }

    // MARK: Saving

    @Test func addSavesTheTrimmedDomainAndAppendsAnEnabledRule() {
        let other = DomainRule(domain: "example.com", targetBrowserIdentifier: safariID)
        let (model, editor) = makeEditor(config: AppConfiguration(domainRules: [other]))
        model.domain = "  meet.google.com  "
        model.target = edgeID
        #expect(model.save())
        #expect(editor.configuration.domainRules.map(\.domain) == ["example.com", "meet.google.com"])
        #expect(editor.configuration.domainRules[1].targetBrowserIdentifier == edgeID)
        #expect(editor.configuration.domainRules[1].isEnabled)
        #expect(editor.configuration.rules.isEmpty)
    }

    @Test func invalidDomainIsNeverSaved() {
        let (model, editor) = makeEditor()
        model.domain = "*.google.com"
        model.target = edgeID
        #expect(!model.save())
        #expect(editor.updateCount == 0)
    }

    @Test func duplicateDomainShowsMessageAndOffersEditExisting() {
        let existing = DomainRule(domain: "meet.google.com", targetBrowserIdentifier: edgeID, isEnabled: false)
        let (model, editor) = makeEditor(config: AppConfiguration(domainRules: [existing]))
        model.domain = "MEET.Google.com."  // same canonical form
        model.target = safariID

        #expect(model.validationMessage == "A rule for this domain already exists")
        #expect(model.duplicateRuleID == existing.id)
        #expect(!model.canSave)
        #expect(!model.save())
        #expect(editor.updateCount == 0)

        model.editExisting()
        #expect(model.mode == .edit(existing.id))
        #expect(model.domain == "meet.google.com")  // prefilled from the existing rule
        #expect(model.target == edgeID)
        #expect(model.duplicateRuleID == nil)
        #expect(model.validationMessage == nil)
        #expect(model.canSave)
    }

    @Test func editModePrefillsAndUpdatesInPlace() {
        let rule = DomainRule(domain: "meet.google.com", targetBrowserIdentifier: edgeID, isEnabled: false)
        let other = DomainRule(domain: "example.com", targetBrowserIdentifier: edgeID)
        let (model, editor) = makeEditor(.edit(rule.id), config: AppConfiguration(domainRules: [rule, other]))

        #expect(model.domain == "meet.google.com")
        #expect(model.target == edgeID)
        #expect(model.canSave)  // its own domain is not a duplicate

        model.domain = "google.com"
        model.target = safariID
        #expect(model.save())
        #expect(editor.configuration.domainRules == [
            DomainRule(id: rule.id, domain: "google.com", targetBrowserIdentifier: safariID, isEnabled: false),
            other,
        ])  // id, position and enabled state kept
    }

    @Test func editingIntoAnotherRulesDomainIsADuplicate() {
        let rule = DomainRule(domain: "meet.google.com", targetBrowserIdentifier: edgeID)
        let other = DomainRule(domain: "example.com", targetBrowserIdentifier: edgeID)
        let (model, _) = makeEditor(.edit(rule.id), config: AppConfiguration(domainRules: [rule, other]))
        model.domain = "example.com"
        #expect(model.duplicateRuleID == other.id)
        #expect(!model.canSave)
    }

    @Test func ruleRemovedMeanwhileCannotBeSaved() {
        let rule = DomainRule(domain: "meet.google.com", targetBrowserIdentifier: edgeID)
        let (model, editor) = makeEditor(.edit(rule.id), config: AppConfiguration(domainRules: [rule]))
        editor.externalChange(AppConfiguration())  // removed by a hand edit
        #expect(!model.canSave)
        #expect(model.validationMessage == "That rule no longer exists; the configuration file was changed")
        #expect(!model.save())
    }

    @Test func saveFailureShowsMessageAndKeepsSheetOpen() {
        let (model, editor) = makeEditor()
        model.domain = "meet.google.com"
        model.target = edgeID
        editor.storeError = .writeFailed("Disk full")
        #expect(!model.save())
        #expect(model.validationMessage == "Can't save: Disk full")
    }

    @Test func appRulesAreUntouched() {
        let appRule = RoutingRule(sourceBundleIdentifier: slackID, targetBrowserIdentifier: edgeID)
        let (model, editor) = makeEditor(config: AppConfiguration(rules: [appRule]))
        model.domain = "meet.google.com"
        model.target = safariID
        #expect(model.save())
        #expect(editor.configuration.rules == [appRule])
    }

    @Test func titles() {
        let (add, _) = makeEditor()
        let (edit, _) = makeEditor(.edit(meetRule.id), config: AppConfiguration(domainRules: [meetRule]))
        #expect(add.title == "Add Domain Rule")
        #expect(add.saveButtonTitle == "Add")
        #expect(edit.title == "Edit Domain Rule")
        #expect(edit.saveButtonTitle == "Save")
    }
}
