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
    apps: [InstalledApplication] = installedApps
) async -> (RuleEditorModel, FakeEditor) {
    let editor = FakeEditor(config)
    let model = RuleEditorModel(
        mode: mode, editor: editor,
        registry: BrowserRegistry(catalog: catalog, ownBundleIdentifier: routerID),
        applications: ApplicationList(scanner: FakeScanner(apps: apps)),
        routerBundleIdentifier: routerID)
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
        #expect(editor.configuration.rules.map(\.sourceBundleIdentifier) == ["com.hnc.Discord"])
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

    @Test func addSavesAndAppendsRule() async {
        let existing = RoutingRule(sourceBundleIdentifier: "com.microsoft.VSCode", targetBrowserIdentifier: edgeID)
        let (model, editor) = await makeEditor(config: AppConfiguration(rules: [existing]))
        model.selectedSource = installedApps[0].id
        model.target = edgeID
        #expect(model.save())
        #expect(editor.configuration.rules.map(\.sourceBundleIdentifier) == ["com.microsoft.VSCode", slackID])
        #expect(editor.configuration.rules[1].isEnabled)
    }

    @Test func duplicateSourceShowsMessageAndOffersEditExisting() async {
        let existing = RoutingRule(sourceBundleIdentifier: slackID, targetBrowserIdentifier: edgeID, isEnabled: false)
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
        let rule = RoutingRule(sourceBundleIdentifier: slackID, targetBrowserIdentifier: edgeID, isEnabled: false)
        let other = RoutingRule(sourceBundleIdentifier: "com.microsoft.VSCode", targetBrowserIdentifier: edgeID)
        let (model, editor) = await makeEditor(.edit(rule.id), config: AppConfiguration(rules: [rule, other]))

        #expect(model.sourceBundleIdentifier == slackID)
        #expect(model.selectedSource == installedApps[0].id)
        #expect(model.target == edgeID)
        #expect(model.canSave)

        model.target = safariID
        #expect(model.save())
        #expect(editor.configuration.rules.map(\.id) == [rule.id, other.id])
        #expect(editor.configuration.rules[0].targetBrowserIdentifier == safariID)
        #expect(editor.configuration.rules[0].isEnabled == false)  // enabled state preserved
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
        let rule = RoutingRule(sourceBundleIdentifier: slackID, targetBrowserIdentifier: edgeID)
        let (add, _) = await makeEditor()
        let (edit, _) = await makeEditor(.edit(rule.id), config: AppConfiguration(rules: [rule]))
        #expect(add.title == "Add Rule")
        #expect(add.saveButtonTitle == "Add Rule")
        #expect(edit.title == "Edit Rule")
        #expect(edit.saveButtonTitle == "Save")
    }
}
