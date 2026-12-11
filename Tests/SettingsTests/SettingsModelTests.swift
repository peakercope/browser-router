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
    private let slackRule = RoutingRule(sourceBundleIdentifier: slackID, targetBrowserIdentifier: edgeID)

    // MARK: Rows

    @Test func rowsReflectConfiguration() {
        let missing = RoutingRule(sourceBundleIdentifier: "com.hnc.Discord", targetBrowserIdentifier: "com.example.gone",
                                  isEnabled: false)
        let (model, _) = makeModel(AppConfiguration(rules: [slackRule, missing]))

        #expect(model.rows.map(\.id) == [slackRule.id, missing.id])
        #expect(model.rows[0].sourceName == "Slack")
        #expect(model.rows[0].sourceBundleIdentifier == slackID)
        #expect(model.rows[0].targetBundleIdentifier == edgeID)
        #expect(model.rows[0].isEnabled)
        #expect(model.rows[0].isSourceInstalled && model.rows[0].isTargetInstalled)
        #expect(model.rows[0].warning == nil)
        #expect(model.rows[0].sourceApplicationURL?.path == "/Applications/Slack.app")

        #expect(model.rows[1].sourceName == "com.hnc.Discord")  // not installed: shown by ID
        #expect(!model.rows[1].isSourceInstalled)
        #expect(!model.rows[1].isTargetInstalled)
        #expect(model.rows[1].warning?.contains("not installed") == true)
        #expect(model.rows[1].targetOptions.last?.title == "⚠ com.example.gone (not installed)")
    }

    @Test func rowWarningIncludesDuplicateFromHandEditedFile() {
        let duplicate = RoutingRule(sourceBundleIdentifier: slackID.uppercased(), targetBrowserIdentifier: safariID)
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
        #expect(editor.configuration.rules[0].isEnabled == false)
        #expect(model.rows[0].isEnabled == false)
    }

    @Test func setRuleTargetKeepsSourceAndEnabledState() {
        let disabled = RoutingRule(sourceBundleIdentifier: slackID, targetBrowserIdentifier: edgeID, isEnabled: false)
        let (model, editor) = makeModel(AppConfiguration(rules: [disabled]))
        model.setRuleTarget(disabled.id, safariID)
        #expect(editor.configuration.rules == [
            RoutingRule(id: disabled.id, sourceBundleIdentifier: slackID, targetBrowserIdentifier: safariID, isEnabled: false),
        ])
    }

    @Test func setRuleTargetFromChosenApplication() {
        var catalog = FakeCatalog.standard
        catalog.install("org.mozilla.firefox", name: "Firefox")
        let (model, editor) = makeModel(AppConfiguration(rules: [slackRule]), catalog: catalog)
        model.setRuleTarget(slackRule.id, applicationAt: URL(fileURLWithPath: "/Applications/Firefox.app"))
        #expect(editor.configuration.rules[0].targetBrowserIdentifier == "org.mozilla.firefox")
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
        let other = RoutingRule(sourceBundleIdentifier: "com.microsoft.VSCode", targetBrowserIdentifier: edgeID)
        let (model, editor) = makeModel(AppConfiguration(rules: [slackRule, other]))
        model.selectedRuleIDs = [slackRule.id]
        model.deleteRules([slackRule.id])
        #expect(editor.configuration.rules.map(\.id) == [other.id])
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
@Suite("SettingsModel — domain rules")
struct SettingsModelDomainRuleTests {
    private let meetRule = DomainRule(domain: "meet.google.com", targetBrowserIdentifier: edgeID)
    private let slackRule = RoutingRule(sourceBundleIdentifier: slackID, targetBrowserIdentifier: edgeID)

    // MARK: Rows

    @Test func domainRowsReflectConfiguration() {
        let missing = DomainRule(domain: "example.com", targetBrowserIdentifier: "com.example.gone", isEnabled: false)
        let (model, _) = makeModel(AppConfiguration(domainRules: [meetRule, missing]))

        #expect(model.domainRows.map(\.id) == [meetRule.id, missing.id])
        #expect(model.domainRows[0].domain == "meet.google.com")
        #expect(model.domainRows[0].targetBundleIdentifier == edgeID)
        #expect(model.domainRows[0].isEnabled)
        #expect(model.domainRows[0].isTargetInstalled)
        #expect(model.domainRows[0].warning == nil)
        #expect(Set(model.domainRows[0].targetOptions.map(\.bundleIdentifier)) == [safariID, edgeID])

        #expect(model.domainRows[1].isEnabled == false)
        #expect(!model.domainRows[1].isTargetInstalled)
        #expect(model.domainRows[1].warning == "com.example.gone is not installed; links use the fallback browser")
        #expect(model.domainRows[1].targetOptions.last?.title == "⚠ com.example.gone (not installed)")
    }

    @Test func domainRowsAndAppRowsAreSeparate() {
        let (model, _) = makeModel(AppConfiguration(rules: [slackRule], domainRules: [meetRule]))
        #expect(model.rows.map(\.id) == [slackRule.id])
        #expect(model.domainRows.map(\.id) == [meetRule.id])
    }

    @Test func domainRowWarningsFromHandEditedFile() {
        let config = AppConfiguration(
            rules: [RoutingRule(sourceBundleIdentifier: "", targetBrowserIdentifier: edgeID)],
            domainRules: [
                DomainRule(domain: "", targetBrowserIdentifier: edgeID),
                DomainRule(domain: "*.google.com", targetBrowserIdentifier: edgeID),
                DomainRule(domain: "example.com", targetBrowserIdentifier: ""),
                DomainRule(domain: "loop.example.org", targetBrowserIdentifier: routerID),
                DomainRule(domain: "meet.google.com", targetBrowserIdentifier: edgeID),
                DomainRule(domain: "MEET.google.com.", targetBrowserIdentifier: safariID),
                DomainRule(domain: "meet.google.com", targetBrowserIdentifier: safariID, isEnabled: false),
            ])
        let (model, _) = makeModel(config)
        let warnings = model.domainRows.map(\.warning)

        #expect(warnings[0] == "Domain rule 1 has no domain")
        #expect(warnings[1] == "Domain rule 2 has an invalid domain and never matches")
        #expect(warnings[2] == "Domain rule 3 has no targetBrowserIdentifier")
        #expect(warnings[3] == "Domain rule for loop.example.org targets Browser Router itself (would loop)")
        #expect(warnings[4] == "Several enabled domain rules for meet.google.com; the first one is used")
        #expect(warnings[5] == "Several enabled domain rules for meet.google.com; the first one is used")
        #expect(warnings[6] == nil)  // disabled: not part of the duplicate
        #expect(model.rows[0].warning == "Rule 1 has no sourceBundleIdentifier")  // app-rule warnings stay on app rows
    }

    @Test func externalConfigurationChangeRepublishesDomainRows() {
        let (model, editor) = makeModel()
        #expect(model.domainRows.isEmpty)
        editor.externalChange(AppConfiguration(domainRules: [meetRule]))
        #expect(model.domainRows.map(\.id) == [meetRule.id])
    }

    // MARK: Intents

    @Test func setDomainRuleEnabledUpdatesThatRule() {
        let (model, editor) = makeModel(AppConfiguration(domainRules: [meetRule]))
        model.setDomainRuleEnabled(meetRule.id, false)
        #expect(editor.configuration.domainRules[0].isEnabled == false)
        #expect(model.domainRows[0].isEnabled == false)
    }

    @Test func setDomainRuleTargetKeepsDomainAndEnabledState() {
        let disabled = DomainRule(domain: "Meet.Google.com", targetBrowserIdentifier: edgeID, isEnabled: false)
        let (model, editor) = makeModel(AppConfiguration(domainRules: [disabled]))
        model.setDomainRuleTarget(disabled.id, safariID)
        #expect(editor.configuration.domainRules == [
            DomainRule(id: disabled.id, domain: "Meet.Google.com", targetBrowserIdentifier: safariID, isEnabled: false),
        ])
    }

    @Test func setDomainRuleTargetFromChosenApplication() {
        var catalog = FakeCatalog.standard
        catalog.install("com.google.Chrome", name: "Google Chrome")
        let (model, editor) = makeModel(AppConfiguration(domainRules: [meetRule]), catalog: catalog)
        model.setDomainRuleTarget(meetRule.id, applicationAt: URL(fileURLWithPath: "/Applications/Google Chrome.app"))
        #expect(editor.configuration.domainRules[0].targetBrowserIdentifier == "com.google.Chrome")
    }

    @Test func choosingTheRouterAsDomainRuleTargetIsRefused() {
        let (model, editor) = makeModel(AppConfiguration(domainRules: [meetRule]))
        model.setDomainRuleTarget(meetRule.id, routerID)
        #expect(editor.configuration.domainRules == [meetRule])
        #expect(model.lastError != nil)
    }

    @Test func domainRuleRemovedMeanwhileIsReported() {
        let (model, _) = makeModel()
        model.setDomainRuleEnabled(UUID(), true)
        #expect(model.lastError == "That rule no longer exists; the configuration file was changed")
        model.setDomainRuleTarget(UUID(), safariID)
        #expect(model.lastError == "That rule no longer exists; the configuration file was changed")
    }

    @Test func deleteDomainRulesRemovesThemAndClearsSelection() {
        let other = DomainRule(domain: "example.com", targetBrowserIdentifier: edgeID)
        let (model, editor) = makeModel(AppConfiguration(rules: [slackRule], domainRules: [meetRule, other]))
        model.selectedDomainRuleIDs = [meetRule.id]
        model.selectedRuleIDs = [slackRule.id]
        model.deleteDomainRules([meetRule.id])
        #expect(editor.configuration.domainRules.map(\.id) == [other.id])
        #expect(editor.configuration.rules == [slackRule])
        #expect(model.selectedDomainRuleIDs.isEmpty)
        #expect(model.selectedRuleIDs == [slackRule.id])
    }

    @Test func selectionOfARemovedDomainRuleIsDropped() {
        let (model, editor) = makeModel(AppConfiguration(domainRules: [meetRule]))
        model.selectedDomainRuleIDs = [meetRule.id]
        editor.externalChange(AppConfiguration())
        #expect(model.selectedDomainRuleIDs.isEmpty)
    }

    // MARK: Read-only

    @Test func readOnlyDomainRuleIntentsAreNoOps() {
        let (model, editor) = makeModel(AppConfiguration(domainRules: [meetRule]))
        editor.externalChange(editor.configuration, writable: false, message: "Configuration file is invalid")

        model.setDomainRuleEnabled(meetRule.id, false)
        model.setDomainRuleTarget(meetRule.id, safariID)
        model.deleteDomainRules([meetRule.id])
        #expect(editor.updateCount == 0)
        #expect(model.lastError?.contains("read-only") == true)
        #expect(model.domainRows.map(\.id) == [meetRule.id])
    }

    // MARK: Editor presentation and deep links

    @Test func addAndEditPresentTheDomainSheetInTheRightMode() {
        let (model, _) = makeModel(AppConfiguration(domainRules: [meetRule]))
        model.addDomainRule()
        #expect(model.domainRuleEditor?.mode == .add)
        #expect(model.ruleEditor == nil)
        model.dismissDomainRuleEditor()
        #expect(model.domainRuleEditor == nil)
        model.editDomainRule(meetRule.id)
        #expect(model.domainRuleEditor?.mode == .edit(meetRule.id))
        #expect(model.domainRuleEditor?.domain == "meet.google.com")
    }

    @Test func showDomainRuleSelectsRulesTabAndRule() {
        let (model, _) = makeModel(AppConfiguration(domainRules: [meetRule]))
        model.showDomainRule(meetRule.id)
        #expect(model.selectedTab == .rules)
        #expect(model.selectedDomainRuleIDs == [meetRule.id])
    }
}

@MainActor
@Suite("SettingsModel — Recent shortcuts")
struct SettingsModelRecentShortcutTests {
    private let slackRule = RoutingRule(sourceBundleIdentifier: slackID, targetBrowserIdentifier: edgeID)
    private let meetRule = DomainRule(domain: "meet.google.com", targetBrowserIdentifier: edgeID)

    @Test func newAppRuleOpensThePrefilledAddSheet() {
        let (model, editor) = makeModel()
        model.openRecentShortcut(.newAppRule(sourceBundleIdentifier: slackID))
        #expect(model.selectedTab == .rules)
        #expect(model.ruleEditor?.mode == .add)
        #expect(model.ruleEditor?.sourceBundleIdentifier == slackID)
        #expect(model.ruleEditor?.target == "")  // no browser preselected
        #expect(model.ruleEditor?.canSave == false)
        #expect(model.domainRuleEditor == nil)
        #expect(editor.updateCount == 0)  // nothing saved before Add
    }

    @Test func prefilledAppRuleIsSavedOnlyByAdd() {
        let (model, editor) = makeModel()
        model.openRecentShortcut(.newAppRule(sourceBundleIdentifier: slackID))
        model.ruleEditor?.target = edgeID
        #expect(editor.updateCount == 0)
        #expect(model.ruleEditor?.save() == true)
        #expect(editor.configuration.rules.map(\.sourceBundleIdentifier) == [slackID])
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
        #expect(model.domainRuleEditor?.mode == .add)
        #expect(model.domainRuleEditor?.domain == "bücher.de")  // exactly as shown
        #expect(model.domainRuleEditor?.target == "")
        #expect(model.domainRuleEditor?.validationMessage == nil)
        #expect(model.ruleEditor == nil)
        #expect(editor.updateCount == 0)
    }

    @Test func prefilledDomainRuleIsSavedOnlyByAdd() {
        let (model, editor) = makeModel()
        model.openRecentShortcut(.newDomainRule(domain: "zoom.us"))
        model.domainRuleEditor?.target = edgeID
        #expect(editor.updateCount == 0)
        #expect(model.domainRuleEditor?.save() == true)
        #expect(editor.configuration.domainRules.map(\.domain) == ["zoom.us"])
    }

    @Test func editDomainRuleOpensItsEditSheet() {
        let (model, editor) = makeModel(AppConfiguration(domainRules: [meetRule]))
        model.openRecentShortcut(.editDomainRule(meetRule.id))
        #expect(model.selectedTab == .rules)
        #expect(model.domainRuleEditor?.mode == .edit(meetRule.id))
        #expect(model.domainRuleEditor?.domain == "meet.google.com")
        #expect(editor.updateCount == 0)
    }

    @Test func aShortcutReplacesTheOtherSheet() {
        let (model, _) = makeModel()
        model.openRecentShortcut(.newAppRule(sourceBundleIdentifier: slackID))
        model.openRecentShortcut(.newDomainRule(domain: "zoom.us"))
        #expect(model.ruleEditor == nil)
        #expect(model.domainRuleEditor?.domain == "zoom.us")
        model.openRecentShortcut(.newAppRule(sourceBundleIdentifier: slackID))
        #expect(model.domainRuleEditor == nil)
        #expect(model.ruleEditor?.sourceBundleIdentifier == slackID)
    }

    @Test(arguments: [
        RecentRuleShortcut.Action.newAppRule(sourceBundleIdentifier: slackID),
        .editAppRule(UUID()),
        .newDomainRule(domain: "zoom.us"),
        .editDomainRule(UUID()),
    ])
    func readOnlyOnlyOpensTheRulesTab(_ action: RecentRuleShortcut.Action) {
        let (model, editor) = makeModel()
        editor.externalChange(editor.configuration, writable: false, message: "Configuration file is invalid")
        model.openRecentShortcut(action)
        #expect(model.selectedTab == .rules)
        #expect(model.ruleEditor == nil)
        #expect(model.domainRuleEditor == nil)
        #expect(editor.updateCount == 0)
    }

    @Test func addRuleWithoutAShortcutHasNoSource() {
        let (model, _) = makeModel()
        model.addRule()
        #expect(model.ruleEditor?.sourceBundleIdentifier == "")
    }
}
