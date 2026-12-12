import BrowserSupport
import Foundation
import RouterCore
import Testing
@testable import SettingsSupport

@MainActor
private func makeModel(
    _ config: AppConfiguration = AppConfiguration(),
    catalog: FakeCatalog = .standard,
    loginItem: FakeLoginItem = FakeLoginItem(),
    defaultBrowser: FakeDefaultBrowser = FakeDefaultBrowser(),
    notifications: FakeNotificationPermission = FakeNotificationPermission()
) -> (SettingsModel, FakeEditor) {
    let editor = FakeEditor(config)
    let model = SettingsModel(
        editor: editor, defaultBrowser: defaultBrowser, loginItem: loginItem, notifications: notifications,
        registry: BrowserRegistry(catalog: catalog, ownBundleIdentifier: routerID),
        applications: ApplicationList(scanner: FakeScanner(apps: [])),
        routerBundleIdentifier: routerID)
    return (model, editor)
}

@MainActor
@Suite("SettingsModel")
struct SettingsModelTests {
    private let slackRule = Rule(sourceBundleIdentifier: slackID, targetBrowserIdentifier: edgeID)

    // MARK: Rows

    @Test func rowsReflectConfiguration() {
        let missing = Rule(sourceBundleIdentifier: "com.hnc.Discord", targetBrowserIdentifier: "com.example.gone",
                                  isEnabled: false)
        let (model, _) = makeModel(AppConfiguration(rules: [slackRule, missing]))

        #expect(model.rows.map(\.id) == [missing.id, slackRule.id])  // by app name: com.hnc.Discord, then Slack
        #expect(model.rows[1].sourceName == "Slack")
        #expect(model.rows[1].sourceBundleIdentifier == slackID)
        #expect(model.rows[1].targetBundleIdentifier == edgeID)
        #expect(model.rows[1].isEnabled)
        #expect(model.rows[1].isSourceInstalled && model.rows[1].isTargetInstalled)
        #expect(model.rows[1].warning == nil)
        #expect(model.rows[1].sourceApplicationURL?.path == "/Applications/Slack.app")
        #expect(model.rows[1].site == nil)  // Any website

        #expect(model.rows[0].sourceName == "com.hnc.Discord")  // not installed: shown by ID
        #expect(!model.rows[0].isSourceInstalled)
        #expect(!model.rows[0].isTargetInstalled)
        #expect(model.rows[0].warning?.contains("not installed") == true)
        #expect(model.rows[0].targetOptions.last?.title == "⚠ com.example.gone (not installed)")
    }

    @Test func rowWarningIncludesDuplicateFromHandEditedFile() {
        let duplicate = Rule(sourceBundleIdentifier: slackID.uppercased(), targetBrowserIdentifier: safariID)
        let (model, _) = makeModel(AppConfiguration(rules: [slackRule, duplicate]))
        #expect(model.rows.allSatisfy { $0.warning?.contains("Several enabled rules") == true })
    }

    @Test func targetOptionsComeFromDiscoveredBrowsers() {
        let (model, _) = makeModel(AppConfiguration(rules: [slackRule]))
        #expect(Set(model.rows[0].targetOptions.map(\.bundleIdentifier)) == [safariID, edgeID])
        #expect(Set(model.fallbackOptions.map(\.bundleIdentifier)) == [safariID, edgeID])
        #expect(model.fallbackName == "Safari")
    }

    @Test func externalConfigurationChangeRepublishesRows() {
        let (model, editor) = makeModel()
        #expect(model.rows.isEmpty)
        editor.externalChange(AppConfiguration(routingEnabled: false, rules: [slackRule]))
        #expect(model.rows.map(\.id) == [slackRule.id])
        #expect(model.configuration.routingEnabled == false)
    }

    // MARK: Intents

    @Test func setRoutingEnabledUpdatesConfiguration() {
        let (model, editor) = makeModel()
        model.setRoutingEnabled(false)
        #expect(editor.configuration.routingEnabled == false)
        #expect(model.configuration.routingEnabled == false)
    }

    @Test func setFallbackUpdatesConfiguration() {
        let (model, editor) = makeModel()
        model.setFallback(edgeID)
        #expect(editor.configuration.fallbackBrowserIdentifier == edgeID)
        #expect(model.fallbackName == "Microsoft Edge")
    }

    @Test func setMatchAncestorsUpdatesConfiguration() {
        let (model, editor) = makeModel()
        model.setMatchAncestors(true)
        #expect(editor.configuration.matchAncestorApplications)
    }

    @Test func setRuleEnabledUpdatesThatRule() {
        let (model, editor) = makeModel(AppConfiguration(rules: [slackRule]))
        model.setRuleEnabled(slackRule.id, false)
        #expect(editor.configuration.routingRules[0].isEnabled == false)
        #expect(model.rows[0].isEnabled == false)
    }

    @Test func setRuleTargetKeepsSourceAndEnabledState() {
        let disabled = Rule(sourceBundleIdentifier: slackID, targetBrowserIdentifier: edgeID, isEnabled: false)
        let (model, editor) = makeModel(AppConfiguration(rules: [disabled]))
        model.setRuleTarget(disabled.id, safariID)
        #expect(editor.configuration.routingRules == [
            Rule(id: disabled.id, sourceBundleIdentifier: slackID, targetBrowserIdentifier: safariID, isEnabled: false),
        ])
    }

    @Test func setRuleTargetFromChosenApplication() {
        var catalog = FakeCatalog.standard
        catalog.install("org.mozilla.firefox", name: "Firefox")
        let (model, editor) = makeModel(AppConfiguration(rules: [slackRule]), catalog: catalog)
        model.setRuleTarget(slackRule.id, applicationAt: URL(fileURLWithPath: "/Applications/Firefox.app"))
        #expect(editor.configuration.routingRules[0].targetBrowserIdentifier == "org.mozilla.firefox")
    }

    @Test func choosingTheRouterAsTargetIsRefused() {
        var catalog = FakeCatalog.standard
        catalog.install(routerID, name: "Browser Router")
        let (model, editor) = makeModel(catalog: catalog)
        model.setFallback(applicationAt: URL(fileURLWithPath: "/Applications/Browser Router.app"))
        #expect(editor.configuration.fallbackBrowserIdentifier == safariID)
        #expect(model.lastError != nil)
    }

    @Test func choosingAnAppWithoutBundleIdentifierIsReported() {
        var catalog = FakeCatalog.standard
        catalog.install(nil, name: "Odd")
        let (model, editor) = makeModel(catalog: catalog)
        model.setFallback(applicationAt: URL(fileURLWithPath: "/Applications/Odd.app"))
        #expect(editor.updateCount == 0)
        #expect(model.lastError != nil)
    }

    @Test func deleteRulesRemovesThemAndClearsSelection() {
        let other = Rule(sourceBundleIdentifier: "com.microsoft.VSCode", targetBrowserIdentifier: edgeID)
        let (model, editor) = makeModel(AppConfiguration(rules: [slackRule, other]))
        model.selectedRuleIDs = [slackRule.id]
        model.deleteRules([slackRule.id])
        #expect(editor.configuration.routingRules.map(\.id) == [other.id])
        #expect(model.selectedRuleIDs.isEmpty)
    }

    // MARK: Errors and read-only

    @Test func lastErrorIsSetOnFailureAndClearedOnNextSuccess() {
        let (model, editor) = makeModel()
        editor.storeError = .writeFailed("Disk full")
        model.setRoutingEnabled(false)
        #expect(model.lastError == "Can't save: Disk full")

        editor.storeError = nil
        model.setRoutingEnabled(false)
        #expect(model.lastError == nil)
    }

    @Test func ruleErrorIsReported() {
        let (model, _) = makeModel()
        model.setRuleEnabled(UUID(), true)  // rule removed by a hand edit meanwhile
        #expect(model.lastError != nil)
    }

    @Test func readOnlyDisablesEditingShowsBannerAndIntentsAreNoOps() {
        let (model, editor) = makeModel(AppConfiguration(rules: [slackRule]))
        editor.externalChange(editor.configuration, writable: false, message: "Configuration file is invalid: line 4")

        #expect(model.isEditable == false)
        #expect(model.banner == "Configuration file is invalid: line 4")

        model.setRoutingEnabled(false)
        model.setFallback(edgeID)
        model.setMatchAncestors(true)
        model.setRuleEnabled(slackRule.id, false)
        model.setRuleTarget(slackRule.id, safariID)
        model.deleteRules([slackRule.id])
        #expect(editor.updateCount == 0)
        #expect(model.lastError?.contains("read-only") == true)

        editor.externalChange(editor.configuration, writable: true, message: nil)
        #expect(model.isEditable)
        #expect(model.banner == nil)
    }

    @Test func noBannerForWritableStoreEvenWithMessage() {
        let (model, editor) = makeModel()
        editor.externalChange(editor.configuration, writable: true, message: "Configuration upgraded from v0")
        #expect(model.banner == nil)
    }

    // MARK: Launch at Login

    @Test(arguments: [
        (LoginItemStatus.enabled, true, true, false),
        (LoginItemStatus.disabled, false, true, false),
        (LoginItemStatus.requiresApproval, true, true, true),
        (LoginItemStatus.unavailable("Install with scripts/install.sh to enable"), false, false, true),
    ])
    func loginItemStatusMapping(status: LoginItemStatus, isOn: Bool, canChange: Bool, hasNote: Bool) {
        let loginItem = FakeLoginItem()
        loginItem.current = status
        let (model, _) = makeModel(loginItem: loginItem)
        model.refreshOnAppear()

        #expect(model.loginItem == status)
        #expect(model.isLaunchAtLoginOn == isOn)
        #expect(model.canChangeLaunchAtLogin == canChange)
        #expect((model.loginItemNote != nil) == hasNote)
    }

    @Test func setLaunchAtLoginRegisters() {
        let loginItem = FakeLoginItem()
        let (model, _) = makeModel(loginItem: loginItem)
        model.setLaunchAtLogin(true)
        #expect(loginItem.setCalls == [true])
        #expect(model.loginItem == .enabled)
        #expect(model.loginItemError == nil)
    }

    @Test func failedSetLaunchAtLoginSnapsBackAndShowsError() {
        let loginItem = FakeLoginItem()
        loginItem.failNextSet = true
        let (model, _) = makeModel(loginItem: loginItem)
        model.setLaunchAtLogin(true)
        #expect(model.loginItem == .disabled)
        #expect(model.isLaunchAtLoginOn == false)
        #expect(model.loginItemError == "Operation not permitted")
    }

    @Test func unavailableLoginItemIsNeverRegistered() {
        let loginItem = FakeLoginItem()
        loginItem.current = .unavailable("Install with scripts/install.sh to enable")
        let (model, _) = makeModel(loginItem: loginItem)
        model.refreshOnAppear()
        model.setLaunchAtLogin(true)
        #expect(loginItem.setCalls.isEmpty)
    }

    @Test func openLoginItemsSettings() {
        let loginItem = FakeLoginItem()
        let (model, _) = makeModel(loginItem: loginItem)
        model.openLoginItemsSettings()
        #expect(loginItem.openedSettings == 1)
    }

    // MARK: Default browser

    @Test func defaultBrowserStatusFollowsController() {
        let browser = FakeDefaultBrowser()
        let (model, _) = makeModel(defaultBrowser: browser)
        #expect(model.isRouterDefault == false)
        #expect(model.currentDefaultName == "Safari")

        model.makeDefault()
        #expect(browser.makeDefaultCount == 1)
        browser.change(isRouter: true, name: "Browser Router")
        #expect(model.isRouterDefault)
    }

    @Test func refreshOnAppearRefreshesDefaultBrowserLoginItemAndBrowsers() {
        let browser = FakeDefaultBrowser()
        let loginItem = FakeLoginItem()
        var catalog = FakeCatalog()
        catalog.install(safariID, name: "Safari", browser: true)
        let editor = FakeEditor()
        let model = SettingsModel(
            editor: editor, defaultBrowser: browser, loginItem: loginItem, notifications: FakeNotificationPermission(),
            registry: BrowserRegistry(catalog: catalog, ownBundleIdentifier: routerID),
            applications: ApplicationList(scanner: FakeScanner(apps: [])), routerBundleIdentifier: routerID)
        #expect(model.fallbackOptions.count == 1)

        loginItem.current = .enabled
        model.refreshOnAppear()
        #expect(browser.refreshCount == 1)
        #expect(model.loginItem == .enabled)
    }

    // MARK: Notifications

    @Test func notificationToggleIsSavedThroughUpdate() {
        let (model, editor) = makeModel()
        #expect(model.configuration.showNotificationsOnRoutingErrors)  // On by default

        model.setShowNotificationsOnRoutingErrors(false)
        #expect(editor.updateCount == 1)
        #expect(editor.configuration.showNotificationsOnRoutingErrors == false)
        #expect(model.configuration.showNotificationsOnRoutingErrors == false)

        model.setShowNotificationsOnRoutingErrors(true)
        #expect(editor.configuration.showNotificationsOnRoutingErrors)
    }

    @Test func readOnlyStoreDoesNotChangeTheNotificationToggle() {
        let (model, editor) = makeModel()
        editor.externalChange(AppConfiguration(), writable: false, message: "Malformed")
        #expect(model.isEditable == false)  // the view disables the toggle

        model.setShowNotificationsOnRoutingErrors(false)
        #expect(editor.updateCount == 0)
        #expect(editor.configuration.showNotificationsOnRoutingErrors)
        #expect(model.lastError != nil)
    }

    @Test func permissionIsUnknownUntilRefreshed() async {
        let notifications = FakeNotificationPermission()
        notifications.current = .allowed
        let (model, _) = makeModel(notifications: notifications)
        #expect(model.notificationPermission == nil)
        #expect(model.notificationPermissionText == nil)

        await model.refreshNotificationPermission()
        #expect(model.notificationPermission == .allowed)
    }

    @Test(arguments: [
        (NotificationPermission.allowed, "Allowed"),
        (.notDetermined, "Not yet asked"),
        (.denied, "Denied in System Settings"),
        (.unavailable, "Not available outside the app bundle"),
    ])
    func permissionStateMapping(permission: NotificationPermission, text: String) async {
        let notifications = FakeNotificationPermission()
        notifications.current = permission
        let (model, _) = makeModel(notifications: notifications)
        await model.refreshNotificationPermission()
        #expect(model.notificationPermissionText == text)
    }

    @Test func allowNotificationsRequestsPermissionAndShowsTheAnswer() async {
        let notifications = FakeNotificationPermission()
        let (model, _) = makeModel(notifications: notifications)
        await model.refreshNotificationPermission()
        #expect(model.notificationPermission == .notDetermined)

        await model.allowNotifications()
        #expect(notifications.requestCount == 1)
        #expect(model.notificationPermission == .allowed)
    }

    @Test func deniedAnswerIsShown() async {
        let notifications = FakeNotificationPermission()
        notifications.grantOnRequest = false
        let (model, _) = makeModel(notifications: notifications)

        await model.allowNotifications()
        #expect(model.notificationPermission == .denied)
    }

    @Test func openNotificationSettingsCallsTheProvider() {
        let notifications = FakeNotificationPermission()
        let (model, _) = makeModel(notifications: notifications)
        model.openNotificationSettings()
        #expect(notifications.openedSettings == 1)
    }

    @Test func permissionIsNeverRequestedByRefreshing() async {
        let notifications = FakeNotificationPermission()
        let (model, _) = makeModel(notifications: notifications)
        model.refreshOnAppear()
        await model.refreshNotificationPermission()
        #expect(notifications.requestCount == 0)  // Never requested except on demand
    }

    // MARK: Rule editor presentation

    @Test func addAndEditPresentTheSheetInTheRightMode() {
        let (model, _) = makeModel(AppConfiguration(rules: [slackRule]))
        model.addRule()
        #expect(model.ruleEditor?.mode == .add)
        model.dismissRuleEditor()
        #expect(model.ruleEditor == nil)
        model.editRule(slackRule.id)
        #expect(model.ruleEditor?.mode == .edit(slackRule.id))
    }

    // MARK: Menu deep links

    @Test func showRuleSelectsRulesTabAndRule() {
        let (model, _) = makeModel(AppConfiguration(rules: [slackRule]))
        model.showRule(slackRule.id)
        #expect(model.selectedTab == .rules)
        #expect(model.selectedRuleIDs == [slackRule.id])
    }

    @Test func showRulesSelectsRulesTab() {
        let (model, _) = makeModel()
        model.showRules()
        #expect(model.selectedTab == .rules)
        #expect(model.ruleEditor == nil)
    }

    @Test func showAddRuleOpensRulesTabWithAddSheet() {
        let (model, _) = makeModel()
        model.showAddRule()
        #expect(model.selectedTab == .rules)
        #expect(model.ruleEditor?.mode == .add)
    }

    @Test func showAddRuleWhenReadOnlyOnlyOpensTheTab() {
        let (model, editor) = makeModel()
        editor.externalChange(editor.configuration, writable: false, message: "Configuration file is invalid")
        model.showAddRule()
        #expect(model.selectedTab == .rules)
        #expect(model.ruleEditor == nil)
    }
}

@MainActor
@Suite("SettingsModel — one table")
struct SettingsModelOneTableTests {
    private let meetRule = Rule(domain: "meet.google.com", targetBrowserIdentifier: edgeID)
    private let slackRule = Rule(sourceBundleIdentifier: slackID, targetBrowserIdentifier: edgeID)

    private func row(_ id: Rule.ID, in model: SettingsModel) -> RuleRow? {
        model.rows.first { $0.id == id }
    }

    // MARK: Rows

    @Test func rowsWithASiteReflectConfiguration() {
        let missing = Rule(domain: "example.com", targetBrowserIdentifier: "com.example.gone", isEnabled: false)
        let (model, _) = makeModel(AppConfiguration(routingRules: [meetRule, missing]))

        #expect(model.rows.map(\.id) == [missing.id, meetRule.id])  // sites sorted alphabetically by family
        let meet = row(meetRule.id, in: model)
        #expect(meet?.site == "meet.google.com")
        #expect(meet?.sourceName == nil)  // Any app
        #expect(meet?.sourceBundleIdentifier == nil)
        #expect(meet?.isSourceInstalled == true)
        #expect(meet?.targetBundleIdentifier == edgeID)
        #expect(meet?.isEnabled == true)
        #expect(meet?.isTargetInstalled == true)
        #expect(meet?.isFallback == false)
        #expect(meet?.warning == nil)
        #expect(Set(meet?.targetOptions.map(\.bundleIdentifier) ?? []) == [safariID, edgeID])

        let gone = row(missing.id, in: model)
        #expect(gone?.isEnabled == false)
        #expect(gone?.isTargetInstalled == false)
        #expect(gone?.warning == "com.example.gone is not installed; links use the fallback browser")
        #expect(gone?.targetOptions.last?.title == "⚠ com.example.gone (not installed)")
    }

    @Test func rulesOfEveryKindShareOneTableInCheckOrder() {
        let google = Rule(domain: "google.com", targetBrowserIdentifier: safariID)
        let slackMeet = Rule(sourceBundleIdentifier: slackID, domain: "meet.google.com", targetBrowserIdentifier: safariID)
        let example = Rule(domain: "example.com", targetBrowserIdentifier: safariID)
        let (model, _) = makeModel(AppConfiguration(routingRules: [slackRule, meetRule, google, slackMeet, example]))

        // Families alphabetically; inside one, the longer site first, and for one site the app first;
        // rules without a site last.
        #expect(model.rows.map(\.id) == [example.id, slackMeet.id, meetRule.id, google.id, slackRule.id])
        #expect(row(slackMeet.id, in: model)?.sourceName == "Slack")
        #expect(row(slackMeet.id, in: model)?.site == "meet.google.com")
        #expect(row(slackRule.id, in: model)?.site == nil)  // Any website
        #expect(!model.rows.contains { $0.isFallback })
    }

    @Test func rowWarningsFromHandEditedFile() {
        let noSource = Rule(sourceBundleIdentifier: "", targetBrowserIdentifier: edgeID)
        let emptySite = Rule(domain: "", targetBrowserIdentifier: edgeID)
        let wildcard = Rule(domain: "*.google.com", targetBrowserIdentifier: edgeID)
        let noTarget = Rule(domain: "example.com", targetBrowserIdentifier: "")
        let loop = Rule(domain: "loop.example.org", targetBrowserIdentifier: routerID)
        let meet = Rule(domain: "meet.google.com", targetBrowserIdentifier: edgeID)
        let meetAgain = Rule(domain: "MEET.google.com.", targetBrowserIdentifier: safariID)
        let meetOff = Rule(domain: "meet.google.com", targetBrowserIdentifier: safariID, isEnabled: false)
        let (model, _) = makeModel(AppConfiguration(
            routingRules: [noSource, emptySite, wildcard, noTarget, loop, meet, meetAgain, meetOff]))

        #expect(row(noSource.id, in: model)?.warning == "Rule 1 has an empty sourceBundleIdentifier and never matches")
        #expect(row(noSource.id, in: model)?.sourceName == "(no source)")
        #expect(row(emptySite.id, in: model)?.warning == "Rule 2 has an empty domain and never matches")
        #expect(row(wildcard.id, in: model)?.warning == "Rule 3 has an invalid domain and never matches")
        #expect(row(noTarget.id, in: model)?.warning == "Rule 4 has no targetBrowserIdentifier")
        #expect(row(loop.id, in: model)?.warning == "Rule 5 targets Browser Router itself (would loop)")
        #expect(row(meet.id, in: model)?.warning == "Several enabled rules for meet.google.com; the first one is used")
        #expect(row(meetAgain.id, in: model)?.warning == "Several enabled rules for meet.google.com; the first one is used")
        #expect(row(meetOff.id, in: model)?.warning == nil)  // disabled: not part of the duplicate
    }

    /// Each warning names positions in `routingRules`, which differ from the table's order; a row
    /// shows the warnings whose rule has its id.
    @Test func rowWarningsAreFoundByRuleID() {
        let app = Rule(sourceBundleIdentifier: slackID, targetBrowserIdentifier: "")
        let site = Rule(domain: "*.google.com", targetBrowserIdentifier: edgeID)
        let appAndSite = Rule(sourceBundleIdentifier: slackID, domain: "a.com", targetBrowserIdentifier: routerID)
        let (model, _) = makeModel(AppConfiguration(routingRules: [app, site, appAndSite]))

        #expect(model.rows.map(\.id) == [appAndSite.id, site.id, app.id])
        #expect(model.rows[0].warning == "Rule 3 targets Browser Router itself (would loop)")
        #expect(model.rows[1].warning == "Rule 2 has an invalid domain and never matches")
        #expect(model.rows[2].warning == "Rule 1 has no targetBrowserIdentifier")
    }

    @Test func externalConfigurationChangeRepublishesRowsWithASite() {
        let (model, editor) = makeModel()
        #expect(model.rows.isEmpty)
        editor.externalChange(AppConfiguration(routingRules: [meetRule]))
        #expect(model.rows.map(\.id) == [meetRule.id])
    }

    // MARK: Intents

    @Test func setRuleEnabledUpdatesARuleWithASite() {
        let (model, editor) = makeModel(AppConfiguration(routingRules: [meetRule]))
        model.setRuleEnabled(meetRule.id, false)
        #expect(editor.configuration.routingRules[0].isEnabled == false)
        #expect(model.rows[0].isEnabled == false)
    }

    @Test func setRuleTargetKeepsTheAppTheSiteAndEnabledState() {
        let disabled = Rule(sourceBundleIdentifier: slackID, domain: "Meet.Google.com", targetBrowserIdentifier: edgeID,
                            isEnabled: false)
        let (model, editor) = makeModel(AppConfiguration(routingRules: [disabled]))
        model.setRuleTarget(disabled.id, safariID)
        #expect(editor.configuration.routingRules == [
            Rule(id: disabled.id, sourceBundleIdentifier: slackID, domain: "Meet.Google.com",
                 targetBrowserIdentifier: safariID, isEnabled: false),
        ])
    }

    @Test func setRuleTargetOfARuleWithASiteFromChosenApplication() {
        var catalog = FakeCatalog.standard
        catalog.install("com.google.Chrome", name: "Google Chrome")
        let (model, editor) = makeModel(AppConfiguration(routingRules: [meetRule]), catalog: catalog)
        model.setRuleTarget(meetRule.id, applicationAt: URL(fileURLWithPath: "/Applications/Google Chrome.app"))
        #expect(editor.configuration.routingRules[0].targetBrowserIdentifier == "com.google.Chrome")
    }

    @Test func choosingTheRouterAsTargetOfARuleWithASiteIsRefused() {
        let (model, editor) = makeModel(AppConfiguration(routingRules: [meetRule]))
        model.setRuleTarget(meetRule.id, routerID)
        #expect(editor.configuration.routingRules == [meetRule])
        #expect(model.lastError != nil)
    }

    @Test func ruleRemovedMeanwhileIsReported() {
        let (model, _) = makeModel()
        model.setRuleEnabled(UUID(), true)
        #expect(model.lastError == "That rule no longer exists; the configuration file was changed")
        model.setRuleTarget(UUID(), safariID)
        #expect(model.lastError == "That rule no longer exists; the configuration file was changed")
    }

    @Test func deleteRulesOfEveryKindKeepsTheRestOfTheSelection() {
        let other = Rule(domain: "example.com", targetBrowserIdentifier: edgeID)
        let (model, editor) = makeModel(AppConfiguration(routingRules: [slackRule, meetRule, other]))
        model.selectedRuleIDs = [meetRule.id, slackRule.id]
        model.deleteRules([meetRule.id])
        #expect(editor.configuration.routingRules.map(\.id) == [slackRule.id, other.id])
        #expect(model.selectedRuleIDs == [slackRule.id])
    }

    @Test func selectionOfARemovedRuleIsDropped() {
        let (model, editor) = makeModel(AppConfiguration(routingRules: [meetRule]))
        model.selectedRuleIDs = [meetRule.id]
        editor.externalChange(AppConfiguration())
        #expect(model.selectedRuleIDs.isEmpty)
    }

    // MARK: Fallback row

    @Test func fallbackRowIsAnyAppAndAnyWebsiteWithTheFallbackBrowser() {
        let (model, _) = makeModel(AppConfiguration(fallbackBrowserIdentifier: edgeID, routingRules: [slackRule]))
        let fallback = model.fallbackRow
        #expect(fallback.id == SettingsModel.fallbackRowID)
        #expect(fallback.isFallback)
        #expect(fallback.sourceName == nil && fallback.site == nil)
        #expect(fallback.targetBundleIdentifier == edgeID)
        #expect(fallback.targetOptions == model.fallbackOptions)
        #expect(fallback.isEnabled && fallback.isTargetInstalled)
        #expect(fallback.warning == nil)
        #expect(!model.rows.map(\.id).contains(fallback.id))
    }

    @Test func fallbackRowEditsTheSameSettingAsGeneral() {
        var catalog = FakeCatalog.standard
        catalog.install("com.google.Chrome", name: "Google Chrome")
        let (model, editor) = makeModel(catalog: catalog)
        model.setRuleTarget(SettingsModel.fallbackRowID, edgeID)
        #expect(editor.configuration.fallbackBrowserIdentifier == edgeID)
        #expect(model.fallbackRow.targetBundleIdentifier == edgeID)

        model.setFallback(safariID)  // General
        #expect(model.fallbackRow.targetBundleIdentifier == safariID)

        model.setRuleTarget(SettingsModel.fallbackRowID, applicationAt: URL(fileURLWithPath: "/Applications/Google Chrome.app"))
        #expect(editor.configuration.fallbackBrowserIdentifier == "com.google.Chrome")
        #expect(editor.configuration.routingRules.isEmpty)
    }

    @Test func choosingTheRouterInTheFallbackRowIsRefused() {
        let (model, editor) = makeModel()
        model.setRuleTarget(SettingsModel.fallbackRowID, routerID)
        #expect(editor.configuration.fallbackBrowserIdentifier == safariID)
        #expect(model.lastError != nil)
    }

    @Test(arguments: [
        (routerID, "Fallback browser is Browser Router itself (would loop)"),
        ("", "No fallback browser configured"),
    ])
    func fallbackRowShowsFallbackWarnings(fallback: String, warning: String) {
        let (model, _) = makeModel(AppConfiguration(fallbackBrowserIdentifier: fallback, routingRules: []))
        #expect(model.fallbackRow.warning == warning)
    }

    @Test func fallbackRowCantBeSelectedDeletedTurnedOffOrEdited() {
        let (model, editor) = makeModel(AppConfiguration(routingRules: [slackRule, meetRule]))
        model.selectedRuleIDs = [SettingsModel.fallbackRowID, slackRule.id]
        #expect(model.selectedRuleIDs == [slackRule.id])

        model.deleteRules([SettingsModel.fallbackRowID])
        model.setRuleEnabled(SettingsModel.fallbackRowID, false)
        model.editRule(SettingsModel.fallbackRowID)
        #expect(editor.updateCount == 0)
        #expect(model.ruleEditor == nil)
        #expect(model.lastError == nil)

        model.deleteRules([SettingsModel.fallbackRowID, meetRule.id])
        #expect(editor.configuration.routingRules == [slackRule])
        #expect(editor.configuration.fallbackBrowserIdentifier == safariID)
    }

    // MARK: Read-only

    @Test func readOnlyRefusesEveryRowIntentTheFallbackRowIncluded() {
        let (model, editor) = makeModel(AppConfiguration(routingRules: [meetRule]))
        editor.externalChange(editor.configuration, writable: false, message: "Configuration file is invalid")

        model.setRuleEnabled(meetRule.id, false)
        model.setRuleTarget(meetRule.id, safariID)
        model.deleteRules([meetRule.id])
        model.setRuleTarget(SettingsModel.fallbackRowID, edgeID)
        #expect(editor.updateCount == 0)
        #expect(model.lastError?.contains("read-only") == true)
        #expect(model.rows.map(\.id) == [meetRule.id])
        #expect(model.fallbackRow.targetBundleIdentifier == safariID)
    }

    // MARK: Editor presentation and deep links

    @Test func editingARuleWithASitePrefillsTheSheet() {
        let (model, _) = makeModel(AppConfiguration(routingRules: [meetRule]))
        model.editRule(meetRule.id)
        #expect(model.ruleEditor?.mode == .edit(meetRule.id))
        #expect(model.ruleEditor?.isAnyApp == true)
        #expect(model.ruleEditor?.isAnyWebsite == false)
        #expect(model.ruleEditor?.site == "meet.google.com")
    }

    @Test func addedRuleIsSelectedWhenTheSheetCloses() {
        let (model, editor) = makeModel(AppConfiguration(routingRules: [slackRule]))
        model.selectedRuleIDs = [slackRule.id]
        model.addRule()
        model.ruleEditor?.isAnyApp = true
        model.ruleEditor?.isAnyWebsite = false
        model.ruleEditor?.site = "zoom.us"
        model.ruleEditor?.target = edgeID
        #expect(model.ruleEditor?.save() == true)
        model.dismissRuleEditor()

        let added = editor.configuration.routingRules.first { $0.domain == "zoom.us" }
        #expect(added != nil)
        #expect(model.selectedRuleIDs == Set([added?.id].compactMap { $0 }))
        #expect(model.ruleEditor == nil)
    }

    @Test func savedRuleIsSelectedWhenTheSheetCloses() {
        let (model, _) = makeModel(AppConfiguration(routingRules: [slackRule, meetRule]))
        model.selectedRuleIDs = [meetRule.id]
        model.editRule(slackRule.id)
        model.ruleEditor?.target = safariID
        #expect(model.ruleEditor?.save() == true)
        model.dismissRuleEditor()
        #expect(model.selectedRuleIDs == [slackRule.id])
    }

    @Test func cancelKeepsTheSelection() {
        let (model, _) = makeModel(AppConfiguration(routingRules: [slackRule, meetRule]))
        model.selectedRuleIDs = [meetRule.id]
        model.addRule()
        model.dismissRuleEditor()
        #expect(model.selectedRuleIDs == [meetRule.id])
        model.editRule(slackRule.id)
        model.dismissRuleEditor()
        #expect(model.selectedRuleIDs == [meetRule.id])
    }

    @Test func showRuleSelectsARuleWithASite() {
        let (model, _) = makeModel(AppConfiguration(routingRules: [meetRule]))
        model.showRule(meetRule.id)
        #expect(model.selectedTab == .rules)
        #expect(model.selectedRuleIDs == [meetRule.id])
    }
}

@MainActor
@Suite("SettingsModel — Recent shortcuts")
struct SettingsModelRecentShortcutTests {
    private let slackRule = Rule(sourceBundleIdentifier: slackID, targetBrowserIdentifier: edgeID)
    private let meetRule = Rule(domain: "meet.google.com", targetBrowserIdentifier: edgeID)

    @Test func newAppRuleOpensThePrefilledAddSheet() {
        let (model, editor) = makeModel()
        model.openRecentShortcut(.newAppRule(sourceBundleIdentifier: slackID))
        #expect(model.selectedTab == .rules)
        #expect(model.ruleEditor?.mode == .add)
        #expect(model.ruleEditor?.sourceBundleIdentifier == slackID)
        #expect(model.ruleEditor?.isAnyWebsite == true)
        #expect(model.ruleEditor?.target == "")  // no browser preselected
        #expect(model.ruleEditor?.canSave == false)
        #expect(editor.updateCount == 0)  // nothing saved before Add
    }

    @Test func prefilledAppRuleIsSavedOnlyByAdd() {
        let (model, editor) = makeModel()
        model.openRecentShortcut(.newAppRule(sourceBundleIdentifier: slackID))
        model.ruleEditor?.target = edgeID
        #expect(editor.updateCount == 0)
        #expect(model.ruleEditor?.save() == true)
        #expect(editor.configuration.routingRules.map(\.sourceBundleIdentifier) == [slackID])
    }

    @Test func editAppRuleOpensItsEditSheet() {
        let (model, editor) = makeModel(AppConfiguration(rules: [slackRule]))
        model.openRecentShortcut(.editAppRule(slackRule.id))
        #expect(model.selectedTab == .rules)
        #expect(model.ruleEditor?.mode == .edit(slackRule.id))
        #expect(model.ruleEditor?.target == edgeID)
        #expect(editor.updateCount == 0)
    }

    @Test func newDomainRuleOpensThePrefilledAddSheet() {
        let (model, editor) = makeModel()
        model.openRecentShortcut(.newDomainRule(domain: "bücher.de"))
        #expect(model.selectedTab == .rules)
        #expect(model.ruleEditor?.mode == .add)
        #expect(model.ruleEditor?.isAnyApp == true)
        #expect(model.ruleEditor?.isAnyWebsite == false)
        #expect(model.ruleEditor?.site == "bücher.de")  // exactly as shown
        #expect(model.ruleEditor?.target == "")
        #expect(model.ruleEditor?.validationMessage == nil)
        #expect(editor.updateCount == 0)
    }

    @Test func prefilledDomainRuleIsSavedOnlyByAdd() {
        let (model, editor) = makeModel()
        model.openRecentShortcut(.newDomainRule(domain: "zoom.us"))
        model.ruleEditor?.target = edgeID
        #expect(editor.updateCount == 0)
        #expect(model.ruleEditor?.save() == true)
        #expect(editor.configuration.routingRules.map(\.domain) == ["zoom.us"])
        #expect(editor.configuration.routingRules.map(\.sourceBundleIdentifier) == [nil])
    }

    @Test func editDomainRuleOpensItsEditSheet() {
        let (model, editor) = makeModel(AppConfiguration(routingRules: [meetRule]))
        model.openRecentShortcut(.editDomainRule(meetRule.id))
        #expect(model.selectedTab == .rules)
        #expect(model.ruleEditor?.mode == .edit(meetRule.id))
        #expect(model.ruleEditor?.site == "meet.google.com")
        #expect(editor.updateCount == 0)
    }

    @Test func newAppAndDomainRuleOpensThePrefilledAddSheet() {
        let (model, editor) = makeModel()
        model.openRecentShortcut(.newAppAndDomainRule(sourceBundleIdentifier: slackID, domain: "bücher.de"))
        #expect(model.selectedTab == .rules)
        #expect(model.ruleEditor?.mode == .add)
        #expect(model.ruleEditor?.isAnyApp == false)
        #expect(model.ruleEditor?.sourceBundleIdentifier == slackID)
        #expect(model.ruleEditor?.isAnyWebsite == false)
        #expect(model.ruleEditor?.site == "bücher.de")  // exactly as shown
        #expect(model.ruleEditor?.target == "")
        #expect(model.ruleEditor?.canSave == false)
        #expect(model.ruleEditor?.validationMessage == nil)
        #expect(editor.updateCount == 0)
    }

    @Test func prefilledAppAndDomainRuleIsSavedOnlyByAdd() {
        let (model, editor) = makeModel()
        model.openRecentShortcut(.newAppAndDomainRule(sourceBundleIdentifier: slackID, domain: "zoom.us"))
        model.ruleEditor?.target = edgeID
        #expect(editor.updateCount == 0)
        #expect(model.ruleEditor?.save() == true)
        #expect(editor.configuration.routingRules.map(\.sourceBundleIdentifier) == [slackID])
        #expect(editor.configuration.routingRules.map(\.domain) == ["zoom.us"])
    }

    @Test func editAppAndDomainRuleOpensItsEditSheet() {
        let rule = Rule(sourceBundleIdentifier: slackID, domain: "meet.google.com", targetBrowserIdentifier: edgeID)
        let (model, editor) = makeModel(AppConfiguration(routingRules: [rule]))
        model.openRecentShortcut(.editAppAndDomainRule(rule.id))
        #expect(model.selectedTab == .rules)
        #expect(model.ruleEditor?.mode == .edit(rule.id))
        #expect(model.ruleEditor?.sourceBundleIdentifier == slackID)
        #expect(model.ruleEditor?.site == "meet.google.com")
        #expect(editor.updateCount == 0)
    }

    @Test func aShortcutReplacesTheOtherSheet() {
        let (model, _) = makeModel()
        model.openRecentShortcut(.newAppRule(sourceBundleIdentifier: slackID))
        model.openRecentShortcut(.newDomainRule(domain: "zoom.us"))
        #expect(model.ruleEditor?.site == "zoom.us")
        #expect(model.ruleEditor?.isAnyApp == true)
        model.openRecentShortcut(.newAppRule(sourceBundleIdentifier: slackID))
        #expect(model.ruleEditor?.sourceBundleIdentifier == slackID)
        #expect(model.ruleEditor?.isAnyWebsite == true)
    }

    @Test(arguments: [
        RecentRuleShortcut.Action.newAppRule(sourceBundleIdentifier: slackID),
        .editAppRule(UUID()),
        .newDomainRule(domain: "zoom.us"),
        .editDomainRule(UUID()),
        .newAppAndDomainRule(sourceBundleIdentifier: slackID, domain: "zoom.us"),
        .editAppAndDomainRule(UUID()),
    ])
    func readOnlyOnlyOpensTheRulesTab(_ action: RecentRuleShortcut.Action) {
        let (model, editor) = makeModel()
        editor.externalChange(editor.configuration, writable: false, message: "Configuration file is invalid")
        model.openRecentShortcut(action)
        #expect(model.selectedTab == .rules)
        #expect(model.ruleEditor == nil)
        #expect(editor.updateCount == 0)
    }

    @Test func addRuleWithoutAShortcutHasNoSource() {
        let (model, _) = makeModel()
        model.addRule()
        #expect(model.ruleEditor?.sourceBundleIdentifier == "")
    }
}
