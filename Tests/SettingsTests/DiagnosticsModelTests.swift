import BrowserSupport
import Foundation
import RouterCore
import Testing
@testable import SettingsSupport

@MainActor
private struct Harness {
    let diagnostics = FakeDiagnostics()
    let editor: FakeEditor
    let defaultBrowser = FakeDefaultBrowser()
    let notifications = FakeNotificationPermission()
    let model: DiagnosticsModel

    init(_ config: AppConfiguration = AppConfiguration(), configure: (FakeDiagnostics, FakeNotificationPermission) -> Void = { _, _ in }) {
        editor = FakeEditor(config)
        configure(diagnostics, notifications)
        model = DiagnosticsModel(
            diagnostics: diagnostics, editor: editor, defaultBrowser: defaultBrowser, notifications: notifications)
    }
}

@MainActor
private func row(_ model: DiagnosticsModel, _ kind: DiagnosticsStatusRow.Kind) -> DiagnosticsStatusRow? {
    model.statusRows.first { $0.id == kind }
}

private let slack = SourceApplication(
    bundleIdentifier: slackID, name: "Slack", bundlePath: "/Applications/Slack.app", matchedPID: 4242)

private func detection(
    resolution: SourceResolution?, rule: MatchedRule? = .app(position: 1, sourceBundleIdentifier: slackID), browser: String? = edgeID,
    reason: String = "rule"
) -> CapturedDetection {
    CapturedDetection(
        date: Date(timeIntervalSince1970: 1_800_000_000), inputKind: .link, urlCount: 1,
        hosts: ["example.com", "docs.example.com"], senderPID: 4242, hasAuditToken: true,
        trace: [
            ResolutionStep(pid: 4242, executablePath: "/Applications/Slack.app/Contents/MacOS/Slack",
                           runningApplicationBundleID: slackID, note: "sender is a regular app"),
            ResolutionStep(pid: 1, executablePath: nil, runningApplicationBundleID: nil, note: "launchd"),
        ],
        resolution: resolution, matchedRule: rule, reason: reason, intendedBrowserIdentifier: browser)
}

private func event(
    method: DetectionMethod? = .senderIsApplication, confidence: DetectionConfidence? = .high,
    outcome: RoutingEvent.Outcome = .opened
) -> RoutingEvent {
    RoutingEvent(
        date: Date(timeIntervalSince1970: 1_800_000_000), sourceName: "Slack", sourceBundleIdentifier: slackID,
        browserIdentifier: edgeID, browserName: "Microsoft Edge", reason: "rule",
        hosts: ["example.com", "docs.example.com"], outcome: outcome, inputKind: .link, urlCount: 2,
        detection: .init(senderPID: 4242, method: method, confidence: confidence,
                         resolutionSummary: method == nil ? "unknown: no sender" : "identified"),
        timings: .init(decision: .microseconds(300), launchRequested: .microseconds(900)))
}

@MainActor
@Suite("DiagnosticsModel")
struct DiagnosticsModelTests {
    // MARK: Status rows

    @Test func statusRowsInOrder() {
        let h = Harness()
        #expect(h.model.statusRows.map(\.id) == [
            .defaultBrowser, .linkHandler, .sourceDetection, .accessibility, .notifications, .configuration,
        ])
        #expect(row(h.model, .sourceDetection)?.value == "Apple Event sender (PID)")
    }

    @Test func accessibilityIsNotRequired() {
        let h = Harness()
        let accessibility = row(h.model, .accessibility)
        #expect(accessibility?.label == "Accessibility permission")
        #expect(accessibility?.value == "Not required — Browser Router identifies the source from the Apple Event sender.")
        #expect(accessibility?.isWarning == false)
        #expect(accessibility?.action == nil)
    }

    @Test func defaultBrowserIsRouterForBothSchemes() {
        let h = Harness()
        let browser = row(h.model, .defaultBrowser)
        #expect(browser?.value == "✓ Browser Router")
        #expect(browser?.isWarning == false)
        #expect(browser?.action == nil)
    }

    @Test func defaultBrowserIsAnotherBrowser() {
        let h = Harness { diagnostics, _ in
            diagnostics.handlers = ["http": .init(name: "Safari", isRouter: false), "https": .init(name: "Safari", isRouter: false)]
        }
        let browser = row(h.model, .defaultBrowser)
        #expect(browser?.value == "⚠ Safari")
        #expect(browser?.isWarning == true)
        #expect(browser?.action == .makeDefault)
    }

    @Test func defaultBrowserDiffersPerScheme() {
        let h = Harness { diagnostics, _ in
            diagnostics.handlers["https"] = .init(name: "Safari", isRouter: false)
        }
        #expect(row(h.model, .defaultBrowser)?.value == "⚠ Browser Router (http) / Safari (https)")
        #expect(row(h.model, .defaultBrowser)?.action == .makeDefault)
    }

    @Test func makeDefaultAsksTheControllerAndRowFollowsTheChange() {
        let h = Harness { diagnostics, _ in
            diagnostics.handlers = ["http": .init(name: "Safari", isRouter: false), "https": .init(name: "Safari", isRouter: false)]
        }
        h.model.makeDefault()
        #expect(h.defaultBrowser.makeDefaultCount == 1)

        h.diagnostics.handlers = ["http": .init(name: "Browser Router", isRouter: true),
                                  "https": .init(name: "Browser Router", isRouter: true)]
        h.defaultBrowser.change(isRouter: true, name: "Browser Router")  // macOS prompt accepted
        #expect(row(h.model, .defaultBrowser)?.value == "✓ Browser Router")
    }

    @Test func refreshOnAppearRereadsDefaultBrowserAndHandler() {
        let h = Harness()
        h.diagnostics.handlers["http"] = .init(name: "Safari", isRouter: false)
        h.diagnostics.isLinkHandlerInstalled = false
        h.model.refreshOnAppear()
        #expect(h.defaultBrowser.refreshCount == 1)
        #expect(row(h.model, .defaultBrowser)?.isWarning == true)
        #expect(row(h.model, .linkHandler)?.value == "⚠ Not installed")
    }

    @Test func linkHandlerInstalled() {
        let h = Harness()
        #expect(row(h.model, .linkHandler)?.value == "✓ Installed")
        #expect(row(h.model, .linkHandler)?.isWarning == false)
    }

    @Test func configurationLoaded() {
        let h = Harness()
        #expect(row(h.model, .configuration)?.value == "✓ Loaded")
        #expect(row(h.model, .configuration)?.isWarning == false)
    }

    @Test(arguments: [
        "Configuration file is invalid: Unexpected character at line 1",
        "Config is from a newer version (v2). Read-only.",
        "Configuration file error: Permission denied",
    ])
    func configurationReadOnlyShowsTheStoreMessage(message: String) {
        let h = Harness()
        h.editor.externalChange(AppConfiguration(), writable: false, message: message)
        #expect(row(h.model, .configuration)?.value == "⚠ \(message)")
        #expect(row(h.model, .configuration)?.isWarning == true)
    }

    @Test func notificationsOffWhenTheSettingIsOff() async {
        var config = AppConfiguration()
        config.showNotificationsOnRoutingErrors = false
        let h = Harness(config) { _, notifications in notifications.current = .allowed }
        await h.model.refreshNotificationPermission()
        #expect(row(h.model, .notifications)?.value == "Off")
        #expect(row(h.model, .notifications)?.action == nil)
    }

    @Test func notificationsOnAndAllowed() async {
        let h = Harness { _, notifications in notifications.current = .allowed }
        #expect(row(h.model, .notifications)?.value == "On")  // permission not checked yet
        await h.model.refreshNotificationPermission()
        #expect(row(h.model, .notifications)?.value == "On · Allowed")
        #expect(row(h.model, .notifications)?.isWarning == false)
    }

    @Test func notificationsDeniedOffersSystemSettings() async {
        let h = Harness { _, notifications in notifications.current = .denied }
        await h.model.refreshNotificationPermission()
        #expect(row(h.model, .notifications)?.value == "On · Denied in System Settings")
        #expect(row(h.model, .notifications)?.isWarning == true)
        #expect(row(h.model, .notifications)?.action == .openNotificationSettings)

        h.model.openNotificationSettings()
        #expect(h.notifications.openedSettings == 1)
        #expect(h.notifications.requestCount == 0)  // Never requested from Diagnostics
    }

    @Test func notificationsRowFollowsTheSetting() async {
        let h = Harness { _, notifications in notifications.current = .allowed }
        await h.model.refreshNotificationPermission()
        var config = AppConfiguration()
        config.showNotificationsOnRoutingErrors = false
        h.editor.externalChange(config)
        #expect(row(h.model, .notifications)?.value == "Off")
    }

    // MARK: Capture

    @Test func captureStartsIdle() {
        let h = Harness()
        #expect(h.model.captureState == .idle)
        #expect(h.model.captureFields.isEmpty)
        #expect(h.model.traceRows.isEmpty)
    }

    @Test func testArmsAndStopDisarms() {
        let h = Harness()
        h.model.startCapture()
        #expect(h.model.captureState == .armed)
        h.model.stopCapture()
        #expect(h.model.captureState == .idle)
    }

    @Test func capturedIdentifiedLinkShowsTheFullResult() {
        let h = Harness { diagnostics, _ in diagnostics.names[edgeID] = "Microsoft Edge" }
        h.model.startCapture()
        h.diagnostics.deliver(detection(resolution: .identified(slack, method: .senderIsApplication, confidence: .high)))

        guard case .captured = h.model.captureState else {
            Issue.record("not captured: \(h.model.captureState)")
            return
        }
        #expect(h.model.captureFields.map(\.label) == [
            "App", "Bundle ID", "Sender PID", "Method", "Confidence", "Rule", "Browser", "Reason", "Hosts",
        ])
        #expect(h.model.captureFields.map(\.value) == [
            "Slack", slackID, "4242", "senderIsApplication", "high", "App: \(slackID)",
            "Microsoft Edge (\(edgeID))", "rule", "example.com, docs.example.com",
        ])
        #expect(h.model.traceRows.map(\.pid) == ["4242", "1"])
        #expect(h.model.traceRows[0].executable == "/Applications/Slack.app/Contents/MacOS/Slack")
        #expect(h.model.traceRows[0].bundleIdentifier == slackID)
        #expect(h.model.traceRows[0].note == "sender is a regular app")
        #expect(h.model.traceRows[1].executable == "—")
        #expect(h.model.traceRows[1].bundleIdentifier == "—")
    }

    @Test func capturedUnknownSourceShowsUnknown() {
        let h = Harness()
        h.model.startCapture()
        h.diagnostics.deliver(detection(
            resolution: .unknown(reason: "sender exited"), rule: nil, browser: safariID,
            reason: "unknown source: sender exited"))
        let values = Dictionary(uniqueKeysWithValues: h.model.captureFields.map { ($0.label, $0.value) })
        #expect(values["App"] == "Unknown")
        #expect(values["Bundle ID"] == "—")
        #expect(values["Method"] == "—")
        #expect(values["Confidence"] == "—")
        #expect(values["Rule"] == "none")
        #expect(values["Browser"] == safariID)  // no display name known: the ID
        #expect(values["Reason"] == "unknown source: sender exited")
    }

    @Test func capturedDomainRuleShowsItsDomainOnScreen() {
        let h = Harness()
        h.model.startCapture()
        h.diagnostics.deliver(detection(
            resolution: .unknown(reason: "sender exited"), rule: .domain(position: 2, domain: "meet.google.com"),
            reason: "domain rule"))
        let values = Dictionary(uniqueKeysWithValues: h.model.captureFields.map { ($0.label, $0.value) })
        #expect(values["Rule"] == "Domain: meet.google.com")
        #expect(values["Reason"] == "domain rule")
    }

    @Test func capturedAppAndDomainRuleShowsTheAppAndTheDomainOnScreen() {
        let h = Harness()
        h.model.startCapture()
        h.diagnostics.deliver(detection(
            resolution: .identified(slack, method: .senderIsApplication, confidence: .high),
            rule: .appAndDomain(position: 1, sourceBundleIdentifier: slackID, domain: "meet.google.com"),
            reason: "app and domain rule"))
        let values = Dictionary(uniqueKeysWithValues: h.model.captureFields.map { ($0.label, $0.value) })
        #expect(values["Rule"] == "App and domain: \(slackID) · meet.google.com")
        #expect(values["Reason"] == "app and domain rule")
    }

    @Test func capturedRejectedInputIsNotResolved() {
        let h = Harness()
        h.model.startCapture()
        h.diagnostics.deliver(detection(resolution: nil, rule: nil, browser: nil, reason: "unsupported scheme"))
        let values = Dictionary(uniqueKeysWithValues: h.model.captureFields.map { ($0.label, $0.value) })
        #expect(values["App"] == "Not resolved")
        #expect(values["Browser"] == "none")
    }

    @Test func linkWithoutArmingIsNotCaptured() {
        let h = Harness()
        h.diagnostics.deliver(detection(resolution: .identified(slack, method: .senderIsApplication, confidence: .high)))
        #expect(h.model.captureState == .idle)
        #expect(h.model.captureFields.isEmpty)
    }

    @Test func retestFromCapturedWaitsAgain() {
        let h = Harness()
        h.model.startCapture()
        h.diagnostics.deliver(detection(resolution: .identified(slack, method: .senderIsApplication, confidence: .high)))
        h.model.startCapture()
        #expect(h.model.captureState == .armed)
        #expect(h.model.captureFields.isEmpty)
    }

    // MARK: Recent events

    @Test func eventRowsShowMethodConfidenceAndHosts() {
        let h = Harness()
        h.diagnostics.record(event())
        #expect(h.model.eventRows.count == 1)
        let row = h.model.eventRows[0]
        #expect(row.time == Date(timeIntervalSince1970: 1_800_000_000).formatted(date: .omitted, time: .standard))
        #expect(row.source == "Slack")
        #expect(row.methodConfidence == "senderIsApplication · high")
        #expect(row.browser == "Microsoft Edge")
        #expect(row.reason == "rule")
        #expect(row.outcome == "opened")
        #expect(row.hosts == "example.com, docs.example.com")
    }

    @Test func eventRowWithoutIdentifiedSource() {
        let h = Harness()
        h.diagnostics.record(event(method: nil, confidence: nil, outcome: .cancelled))
        #expect(h.model.eventRows[0].methodConfidence == "—")
        #expect(h.model.eventRows[0].outcome == "cancelled")
    }

    @Test func eventRowsAreNewestFirst() {
        let h = Harness()
        let first = event()
        let second = event(outcome: .copied)
        h.diagnostics.record(first)
        h.diagnostics.record(second)
        #expect(h.model.eventRows.map(\.id) == [second.id, first.id])
    }

    // MARK: Report

    @Test func copyReportPutsTheBuilderOutputOnThePasteboard() async {
        let h = Harness { _, notifications in notifications.current = .allowed }
        await h.model.refreshNotificationPermission()
        h.model.copyReport()

        var expected = sampleReportInputs()
        expected.notificationPermission = "Allowed"
        #expect(h.diagnostics.copied == [DiagnosticReport.make(expected)])
    }

    @Test func copyReportBeforeThePermissionIsKnown() {
        let h = Harness()
        h.model.copyReport()
        var expected = sampleReportInputs()
        expected.notificationPermission = "not checked"
        #expect(h.diagnostics.copied == [DiagnosticReport.make(expected)])
    }
}

@MainActor
@Suite("DiagnosticsModel — Test Rules")
struct DiagnosticsModelRuleTesterTests {
    private func tester(_ editor: FakeEditor) -> RuleTesterModel {
        RuleTesterModel(
            editor: editor,
            registry: BrowserRegistry(catalog: FakeCatalog.standard, ownBundleIdentifier: routerID),
            applications: ApplicationList(scanner: FakeScanner(apps: [])),
            engine: RoutingEngine(routerBundleIdentifier: routerID))
    }

    @Test func showRuleTesterPresentsTheSheet() {
        let h = Harness()
        h.model.ruleTester = tester(h.editor)
        #expect(h.model.isRuleTesterPresented == false)
        h.model.showRuleTester()
        #expect(h.model.isRuleTesterPresented)
    }

    @Test func withoutATesterNothingIsPresented() {
        let h = Harness()
        h.model.showRuleTester()
        #expect(h.model.isRuleTesterPresented == false)
    }

    @Test func closingTheTesterClearsTheURL() {
        let h = Harness()
        let tester = tester(h.editor)
        h.model.ruleTester = tester
        h.model.showRuleTester()
        tester.urlText = "https://example.com/private?token=secret"
        h.model.closeRuleTester()
        #expect(h.model.isRuleTesterPresented == false)
        #expect(tester.urlText.isEmpty)
    }

    @Test func closingTwiceIsHarmless() {
        let h = Harness()
        h.model.ruleTester = tester(h.editor)
        h.model.showRuleTester()
        h.model.closeRuleTester()
        h.model.closeRuleTester()  // Done, then the sheet's onDismiss
        #expect(h.model.isRuleTesterPresented == false)
    }

    @Test func theTesterNeverReachesTheDiagnosticsProvider() {
        let h = Harness()
        let tester = tester(h.editor)
        h.model.ruleTester = tester
        h.model.showRuleTester()
        tester.urlText = "https://example.com/private?token=secret"
        _ = tester.result
        h.model.closeRuleTester()
        #expect(h.diagnostics.recentEvents.isEmpty)
        #expect(h.diagnostics.copied.isEmpty)
        #expect(h.editor.updateCount == 0)
    }
}
