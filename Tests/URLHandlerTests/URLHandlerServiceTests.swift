import ApplicationDetector
import BrowserSupport
import Foundation
import RouterCore
import Testing
@testable import URLRouting

private let router = "com.peakercope.BrowserRouter"
private let safari = "com.apple.Safari"
private let edge = "com.microsoft.edgemac"
private let slackID = "com.tinyspeck.slackmacgap"

private let slack = SourceApplication(bundleIdentifier: slackID, name: "Slack",
                                      bundlePath: "/Applications/Slack.app", matchedPID: 100)

@MainActor
private struct Harness {
    let resolver: FakeResolver
    let launcher = FakeLauncher()
    let prompter: FakePrompter
    let pasteboard = FakePasteboard()
    let recorder = FakeRecorder()
    let configuration: FakeConfiguration
    let clock = StepClock()
    let observer = FakeObserver()
    let service: URLHandlerService

    init(
        resolution: SourceResolution = .identified(slack, method: .senderIsApplication, confidence: .high),
        rules: [Rule] = [Rule(sourceBundleIdentifier: slackID, targetBrowserIdentifier: edge)],
        domainRules: [Rule] = [],
        routingRules: [Rule]? = nil,
        installed: [String: String] = [safari: "Safari", edge: "Microsoft Edge"],
        choice: FailurePromptChoice = .cancel
    ) {
        resolver = FakeResolver(resolution)
        prompter = FakePrompter(choice: choice)
        configuration = FakeConfiguration(
            routingRules.map { AppConfiguration(routingRules: $0) } ?? AppConfiguration(rules: rules, domainRules: domainRules))
        service = URLHandlerService(
            resolver: resolver, engine: RoutingEngine(routerBundleIdentifier: router),
            browsers: FakeDirectory(installed: installed), launcher: launcher,
            configuration: configuration, prompter: prompter, pasteboard: pasteboard, recorder: recorder,
            observer: observer, clock: { [clock] in clock.now() })
    }

    func event(
        _ urls: [String], kind: IncomingURLEvent.Kind = .getURL, auditToken: AuditToken? = nil
    ) -> IncomingURLEvent {
        IncomingURLEvent(kind: kind, rawURLs: urls, senderPID: 100, senderAuditToken: auditToken, receivedAt: Date())
    }

    func handle(_ urls: [String], kind: IncomingURLEvent.Kind = .getURL) async {
        await service.handle(event(urls, kind: kind))?.value
    }
}

@Suite("URLHandlerService")
@MainActor
struct URLHandlerServiceTests {
    @Test func successfulOpenIsLoggedWithHostOnly() async {
        let h = Harness()
        await h.handle(["https://example.com/private/path?token=SECRET#frag"])

        #expect(h.launcher.calls == [.init(urls: [URL(string: "https://example.com/private/path?token=SECRET#frag")!], browser: edge)])
        #expect(h.prompter.shown.isEmpty)
        let event = h.recorder.events.first
        #expect(h.recorder.events.count == 1)
        #expect(event?.outcome == .opened)
        #expect(event?.sourceName == "Slack")
        #expect(event?.browserName == "Microsoft Edge")
        #expect(event?.hosts == ["example.com"])
        #expect(event?.reason == "rule")
        #expect(!String(describing: h.recorder.events).contains("SECRET"))
    }

    @Test func sourceIsResolvedSynchronouslyInsideHandle() {
        let h = Harness()
        let task = h.service.handle(h.event(["https://example.com"]))
        // Before the async part runs, the resolver has already been called exactly once.
        #expect(h.resolver.calls.count == 1)
        #expect(h.launcher.calls.isEmpty)
        task?.cancel()
    }

    @Test func severalURLsGoToOneLaunchCallAndResolveOnce() async {
        let h = Harness()
        await h.handle(["https://a.example/1", "https://b.example/2?x=1"])
        #expect(h.launcher.calls.count == 1)
        #expect(h.launcher.calls.first?.urls.count == 2)
        #expect(h.resolver.calls.count == 1)
        #expect(h.recorder.events.first?.hosts == ["a.example", "b.example"])
    }

    @Test func invalidURLsAreDroppedIndividually() async {
        let h = Harness()
        await h.handle(["javascript:alert(1)", "https://ok.example/"])
        #expect(h.launcher.calls.first?.urls == [URL(string: "https://ok.example/")!])
    }

    @Test func allURLsInvalidOpensAndPromptsNothing() async {
        let h = Harness()
        await h.handle(["javascript:alert(1)", "mailto:a@b.c", ""])
        #expect(h.launcher.calls.isEmpty)
        #expect(h.prompter.shown.isEmpty)
        #expect(h.resolver.calls.isEmpty)
        #expect(h.recorder.events.first?.outcome == .rejected("Unsupported scheme: javascript"))
    }

    @Test func unknownSourceGoesToFallback() async {
        let h = Harness(resolution: .unknown(reason: "Sender exited"))
        await h.handle(["https://example.com"])
        #expect(h.launcher.calls.first?.browser == safari)
        #expect(h.recorder.events.first?.sourceName == nil)
        #expect(h.recorder.events.first?.reason == "unknown source: Sender exited")
    }

    @Test func launchFailurePromptsWithAlternative() async {
        let h = Harness()
        h.launcher.failures[edge] = .launchFailed(bundleIdentifier: edge, message: "boom")
        await h.handle(["https://example.com/x"])

        let failure = h.prompter.shown.first
        #expect(h.prompter.shown.count == 1)
        #expect(failure?.kind == .launchFailed("Failed to open in \(edge): boom"))
        #expect(failure?.intendedBrowserIdentifier == edge)
        #expect(failure?.intendedBrowserName == "Microsoft Edge")
        #expect(failure?.alternativeBrowserIdentifier == safari)
        #expect(failure?.alternativeBrowserName == "Safari")
        #expect(failure?.sourceName == "Slack")
        #expect(failure?.hosts == ["example.com"])
    }

    @Test func openAlternativeLaunchesSameURLsInAlternative() async {
        let h = Harness(choice: .openAlternative)
        h.launcher.failures[edge] = .launchFailed(bundleIdentifier: edge, message: "boom")
        let urls = ["https://a.example/1?q=1#f", "https://b.example/"]
        await h.handle(urls)

        #expect(h.launcher.calls.map(\.browser) == [edge, safari])
        #expect(h.launcher.calls[1].urls == urls.map { URL(string: $0)! })
        #expect(h.recorder.events.first?.outcome == .openedAlternative)
        #expect(h.recorder.events.first?.browserName == "Safari")
    }

    @Test func unavailableBrowserPromptsWithoutLaunching() async {
        let h = Harness(installed: [safari: "Safari"])
        await h.handle(["https://example.com"])
        #expect(h.launcher.calls.isEmpty)
        #expect(h.prompter.shown.first?.kind == .unavailable)
        #expect(h.prompter.shown.first?.intendedBrowserName == edge)  // not installed → bundle ID shown
        #expect(h.recorder.events.first?.outcome == .cancelled)
    }

    @Test func cancelOpensNothing() async {
        let h = Harness(installed: [safari: "Safari"], choice: .cancel)
        await h.handle(["https://example.com"])
        #expect(h.launcher.calls.isEmpty)
        #expect(h.pasteboard.copied.isEmpty)
        #expect(h.recorder.events.first?.outcome == .cancelled)
    }

    @Test func copyLinkPutsAllURLsOnPasteboard() async {
        let h = Harness(installed: [safari: "Safari"], choice: .copyLink)
        let urls = ["https://a.example/1?token=x", "https://b.example/2#f"]
        await h.handle(urls)
        #expect(h.pasteboard.copied == [urls.map { URL(string: $0)! }])
        #expect(h.launcher.calls.isEmpty)
        #expect(h.recorder.events.first?.outcome == .copied)
    }

    @Test func alternativeFailureShowsFinalErrorAndDoesNotRetryAgain() async {
        let h = Harness(choice: .openAlternative)
        h.launcher.failures[edge] = .launchFailed(bundleIdentifier: edge, message: "boom")
        h.launcher.failures[safari] = .launchFailed(bundleIdentifier: safari, message: "also boom")
        await h.handle(["https://example.com"])

        #expect(h.launcher.calls.count == 2)
        #expect(h.prompter.finalErrors.count == 1)
        guard case .failed = h.recorder.events.first?.outcome else {
            Issue.record("expected failed, got \(String(describing: h.recorder.events.first?.outcome))"); return
        }
    }

    @Test func noAlternativeAvailable() async {
        let h = Harness(installed: [:], choice: .openAlternative)
        await h.handle(["https://example.com"])
        #expect(h.prompter.shown.first?.alternativeBrowserIdentifier == nil)
        // .openAlternative without an alternative must not launch anything.
        #expect(h.launcher.calls.isEmpty)
    }

    @Test func htmlFileEventsAreValidatedAsFiles() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("URLHandler-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let html = dir.appendingPathComponent("page.html")
        let text = dir.appendingPathComponent("notes.txt")
        try Data("<html/>".utf8).write(to: html)
        try Data("x".utf8).write(to: text)

        let h = Harness()
        await h.handle([html.absoluteString, text.absoluteString], kind: .openDocuments)
        #expect(h.launcher.calls.first?.urls == [html])
        #expect(h.launcher.calls.first?.browser == edge)  // same source rules apply
        #expect(h.recorder.events.first?.hosts == ["local file (.html)"])
    }

    @Test func webURLInOpenDocumentsIsRejected() async {
        let h = Harness()
        await h.handle(["https://example.com"], kind: .openDocuments)
        #expect(h.launcher.calls.isEmpty)
    }

    @Test func configurationIsReadAtEventTime() async {
        let h = Harness()
        h.configuration.configuration.routingEnabled = false
        await h.handle(["https://example.com"])
        #expect(h.launcher.calls.first?.browser == safari)
        #expect(h.recorder.events.first?.reason == "routing disabled")
    }

    // MARK: - Diagnostic fields and timings

    @Test func identifiedEventRecordsDetectionFields() async {
        let h = Harness()
        await h.handle(["https://example.com/a?token=x", "https://b.example/"])
        let event = h.recorder.events.first
        #expect(event?.inputKind == .link)
        #expect(event?.urlCount == 2)
        #expect(event?.detection == .init(senderPID: 100, method: .senderIsApplication, confidence: .high,
                                          resolutionSummary: "identified"))
    }

    @Test func unknownSourceRecordsSummaryWithoutMethod() async {
        let h = Harness(resolution: .unknown(reason: "Sender exited"))
        await h.handle(["https://example.com"])
        #expect(h.recorder.events.first?.detection == .init(
            senderPID: 100, method: nil, confidence: nil, resolutionSummary: "unknown: Sender exited"))
    }

    @Test func ambiguousSourceRecordsSummaryWithoutMethod() async {
        let h = Harness(resolution: .ambiguous(reason: "two candidates"))
        await h.handle(["https://example.com"])
        #expect(h.recorder.events.first?.detection == .init(
            senderPID: 100, method: nil, confidence: nil, resolutionSummary: "ambiguous: two candidates"))
    }

    @Test func mediumConfidenceMatchRecordsItsMethodAndConfidence() async {
        let h = Harness(resolution: .identified(slack, method: .senderAncestorApplication, confidence: .medium))
        await h.handle(["https://example.com"])
        let detection = h.recorder.events.first?.detection
        #expect(detection?.method == .senderAncestorApplication)
        #expect(detection?.confidence == .medium)
        #expect(h.recorder.events.first?.reason == "parent-process match ignored")
    }

    @Test func htmlFileEventRecordsItsInputKind() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("URLHandler-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let html = dir.appendingPathComponent("page.html")
        try Data("<html/>".utf8).write(to: html)

        let h = Harness()
        await h.handle([html.absoluteString], kind: .openDocuments)
        #expect(h.recorder.events.first?.inputKind == .htmlFile)
        #expect(h.recorder.events.first?.urlCount == 1)
    }

    @Test func rejectedEventRecordsSenderPIDAndInputKind() async {
        let h = Harness()
        await h.handle(["javascript:alert(1)", "mailto:a@b.c"])
        let event = h.recorder.events.first
        #expect(event?.inputKind == .link)
        #expect(event?.urlCount == 2)
        #expect(event?.detection == .init(senderPID: 100, method: nil, confidence: nil, resolutionSummary: "not resolved"))
    }

    @Test func timingsAreMeasuredFromTheGivenStartAndOrdered() async {
        let h = Harness()
        let start = h.clock.base  // earlier than every clock reading
        await h.service.handle(h.event(["https://example.com"]), startedAt: start)?.value

        let timings = h.recorder.events.first?.timings
        #expect((timings?.decision ?? .zero) > .zero)
        let launch = timings?.launchRequested
        #expect(launch != nil)
        #expect((launch ?? .zero) > (timings?.decision ?? .zero))
    }

    @Test func withoutAStartTheHandlerEntryIsUsed() async {
        let h = Harness()
        await h.handle(["https://example.com"])
        // Entry is the first reading, the decision the next one.
        #expect(h.recorder.events.first?.timings.decision == h.clock.step)
    }

    @Test func noLaunchMeansNoLaunchTiming() async {
        let h = Harness(installed: [safari: "Safari"], choice: .cancel)
        await h.handle(["https://example.com"])
        #expect(h.recorder.events.first?.timings.launchRequested == nil)
    }

    @Test func rejectedEventHasADecisionTimeAndNoLaunchTime() async {
        let h = Harness()
        await h.handle(["javascript:alert(1)"])
        let timings = h.recorder.events.first?.timings
        #expect((timings?.decision ?? .zero) > .zero)
        #expect(timings?.launchRequested == nil)
    }

    // MARK: - Detection capture hook

    @Test func observerIsCalledSynchronouslyWithTheFullDetection() {
        let h = Harness()
        let step = ResolutionStep(pid: 100, executablePath: "/Applications/Slack.app/Contents/MacOS/Slack",
                                  runningApplicationBundleID: slackID, note: "application")
        h.resolver.trace = [step]
        let task = h.service.handle(h.event(["https://example.com/p?q=SECRET", "https://b.example/"]))

        // Before the async part runs.
        #expect(h.launcher.calls.isEmpty)
        let observed = h.observer.observed
        #expect(observed.count == 1)
        let captured = observed.first
        #expect(captured?.inputKind == .link)
        #expect(captured?.urlCount == 2)
        #expect(captured?.hosts == ["example.com", "b.example"])
        #expect(captured?.senderPID == 100)
        #expect(captured?.hasAuditToken == false)
        #expect(captured?.trace == [step])
        #expect(captured?.resolution == .identified(slack, method: .senderIsApplication, confidence: .high))
        #expect(captured?.matchedRule == .app(position: 1, sourceBundleIdentifier: slackID))
        #expect(captured?.reason == "rule")
        #expect(captured?.intendedBrowserIdentifier == edge)
        #expect(!String(describing: observed).contains("SECRET"))
        task?.cancel()
    }

    @Test func observerSeesWhetherAnAuditTokenWasPresent() {
        let h = Harness()
        h.service.handle(h.event(["https://example.com"], auditToken: AuditToken(pid: 100, pidVersion: 1, euid: 501)))?.cancel()
        #expect(h.observer.observed.first?.hasAuditToken == true)
    }

    @Test func observerGetsNoRuleSourceWhenNoRuleMatched() {
        let h = Harness(resolution: .unknown(reason: "Sender exited"))
        h.service.handle(h.event(["https://example.com"]))?.cancel()
        let captured = h.observer.observed.first
        #expect(captured?.matchedRule == nil)
        #expect(captured?.reason == "unknown source: Sender exited")
        #expect(captured?.intendedBrowserIdentifier == safari)
    }

    @Test func observerIsCalledForRejectedEvents() {
        let h = Harness()
        let task = h.service.handle(h.event(["javascript:alert(1)"]))
        #expect(task == nil)
        let captured = h.observer.observed.first
        #expect(h.observer.observed.count == 1)
        #expect(captured?.resolution == nil)
        #expect(captured?.hosts == [])
        #expect(captured?.urlCount == 1)
        #expect(captured?.senderPID == 100)
        #expect(captured?.intendedBrowserIdentifier == nil)
        #expect(captured?.reason == "invalid input: Unsupported scheme: javascript")
        #expect(h.resolver.calls.isEmpty)
    }

    @Test func routingContinuesNormallyAfterObservation() async {
        let h = Harness()
        await h.handle(["https://example.com"])
        #expect(h.observer.observed.count == 1)
        #expect(h.launcher.calls.map(\.browser) == [edge])
        #expect(h.recorder.events.first?.outcome == .opened)
    }

    // MARK: - Non-blocking failures

    @Test func pendingFailureDoesNotDelayASecondEventsLaunch() async {
        let resolver = FakeResolver(.identified(slack, method: .senderIsApplication, confidence: .high))
        let launcher = FakeLauncher()
        let prompter = SuspendingPrompter()
        let recorder = FakeRecorder()
        let service = URLHandlerService(
            resolver: resolver, engine: RoutingEngine(routerBundleIdentifier: router),
            browsers: FakeDirectory(installed: [safari: "Safari"]), launcher: launcher,  // Edge missing
            configuration: FakeConfiguration(AppConfiguration(
                rules: [Rule(sourceBundleIdentifier: slackID, targetBrowserIdentifier: edge)])),
            prompter: prompter, pasteboard: FakePasteboard(), recorder: recorder)

        let first = service.handle(IncomingURLEvent(
            kind: .getURL, rawURLs: ["https://slack.example/"], senderPID: 100, senderAuditToken: nil, receivedAt: Date()))
        await prompter.waitUntilShown(1)  // first event now waits on its notification

        resolver.resolution = .unknown(reason: "Sender exited")
        await service.handle(IncomingURLEvent(
            kind: .getURL, rawURLs: ["https://notes.example/"], senderPID: 200, senderAuditToken: nil, receivedAt: Date()))?.value

        #expect(launcher.calls == [.init(urls: [URL(string: "https://notes.example/")!], browser: safari)])
        #expect(recorder.events.map(\.outcome) == [.opened])

        prompter.answer(.cancel)
        await first?.value
        #expect(recorder.events.map(\.outcome) == [.opened, .cancelled])
    }

    @Test func quittingWithAPendingNotificationRecordsCancelled() async {
        let center = FakeNotificationCenter(status: .authorized)
        let prompt = NotificationFailurePrompt(center: center, alert: FakeAlert())
        let launcher = FakeLauncher()
        let recorder = FakeRecorder()
        let pasteboard = FakePasteboard()
        let service = URLHandlerService(
            resolver: FakeResolver(.identified(slack, method: .senderIsApplication, confidence: .high)),
            engine: RoutingEngine(routerBundleIdentifier: router),
            browsers: FakeDirectory(installed: [safari: "Safari"]), launcher: launcher,
            configuration: FakeConfiguration(AppConfiguration(
                rules: [Rule(sourceBundleIdentifier: slackID, targetBrowserIdentifier: edge)])),
            prompter: prompt, pasteboard: pasteboard, recorder: recorder)

        let task = service.handle(IncomingURLEvent(
            kind: .getURL, rawURLs: ["https://example.com/"], senderPID: 100, senderAuditToken: nil, receivedAt: Date()))
        await center.waitForPosts(1)
        prompt.cancelAll()  // applicationWillTerminate
        await task?.value

        #expect(recorder.events.map(\.outcome) == [.cancelled])
        #expect(launcher.calls.isEmpty)
        #expect(pasteboard.copied.isEmpty)
        #expect(center.removed.contains(center.posted[0].id))
    }
}

/// Domain rules at the event level: one decision and one launch per event (D4).
@Suite("URLHandlerService — domain rules")
@MainActor
struct URLHandlerServiceDomainRuleTests {
    static let chrome = "com.google.Chrome"
    static let installed = [safari: "Safari", edge: "Microsoft Edge", chrome: "Google Chrome"]
    let meet = Rule(domain: "meet.google.com", targetBrowserIdentifier: Self.chrome)
    let google = Rule(domain: "google.com", targetBrowserIdentifier: safari)

    @Test func unknownSenderWithADomainRuleOpensInTheRulesBrowser() async {
        let h = Harness(resolution: .unknown(reason: "Sender exited"), domainRules: [meet], installed: Self.installed)
        await h.handle(["https://meet.google.com/abc?token=SECRET"])

        #expect(h.launcher.calls == [.init(urls: [URL(string: "https://meet.google.com/abc?token=SECRET")!],
                                           browser: Self.chrome)])
        let event = h.recorder.events.first
        #expect(h.recorder.events.count == 1)
        #expect(event?.outcome == .opened)
        #expect(event?.reason == "domain rule")
        #expect(event?.sourceName == nil)
        #expect(event?.sourceBundleIdentifier == nil)
        #expect(event?.browserName == "Google Chrome")
        #expect(event?.hosts == ["meet.google.com"])
        #expect(!String(describing: h.recorder.events).contains("SECRET"))
    }

    @Test func domainRuleBeatsTheSendersAppRule() async {
        let h = Harness(domainRules: [meet], installed: Self.installed)  // Slack → Edge app rule
        await h.handle(["https://meet.google.com/abc"])
        #expect(h.launcher.calls.first?.browser == Self.chrome)
        #expect(h.recorder.events.first?.reason == "domain rule")
        #expect(h.recorder.events.first?.sourceName == "Slack")
    }

    @Test func severalURLsWithTheSameDomainRuleOpenTogetherInItsBrowser() async {
        let h = Harness(domainRules: [meet], installed: Self.installed)
        await h.handle(["https://meet.google.com/a", "https://meet.google.com/b"])
        #expect(h.launcher.calls.count == 1)
        #expect(h.launcher.calls.first?.urls.count == 2)
        #expect(h.launcher.calls.first?.browser == Self.chrome)
        #expect(h.recorder.events.first?.reason == "domain rule")
    }

    @Test func mixedURLsOpenTogetherByTheAppRule() async {
        let h = Harness(domainRules: [meet], installed: Self.installed)
        await h.handle(["https://meet.google.com/a", "https://example.com/b"])
        #expect(h.launcher.calls.count == 1)
        #expect(h.launcher.calls.first?.urls.count == 2)
        #expect(h.launcher.calls.first?.browser == edge)
        #expect(h.recorder.events.first?.reason == "rule")
    }

    @Test func urlsWithTwoDifferentDomainRulesOpenTogetherByTheAppRule() async {
        let h = Harness(domainRules: [meet, google], installed: Self.installed)
        await h.handle(["https://meet.google.com/a", "https://docs.google.com/b"])
        #expect(h.launcher.calls.count == 1)
        #expect(h.launcher.calls.first?.urls.count == 2)
        #expect(h.launcher.calls.first?.browser == edge)
        #expect(h.recorder.events.first?.reason == "rule")
    }

    @Test func mixedURLsFromAnUnknownSenderGoToTheFallback() async {
        let h = Harness(resolution: .unknown(reason: "Sender exited"), domainRules: [meet], installed: Self.installed)
        await h.handle(["https://meet.google.com/a", "https://example.com/b"])
        #expect(h.launcher.calls.count == 1)
        #expect(h.launcher.calls.first?.browser == safari)
        #expect(h.recorder.events.first?.reason == "unknown source: Sender exited")
    }

    @Test func rejectedURLsDoNotCountForTheDomainDecision() async {
        let h = Harness(resolution: .unknown(reason: "Sender exited"), domainRules: [meet], installed: Self.installed)
        await h.handle(["javascript:alert(1)", "https://meet.google.com/a"])
        #expect(h.launcher.calls.first?.urls == [URL(string: "https://meet.google.com/a")!])
        #expect(h.launcher.calls.first?.browser == Self.chrome)
        #expect(h.recorder.events.first?.reason == "domain rule")
    }

    @Test func missingDomainRuleBrowserPromptsAndNeverUsesTheAppRule() async {
        let h = Harness(domainRules: [meet])  // Chrome not installed; Slack → Edge app rule exists
        await h.handle(["https://meet.google.com/abc"])
        #expect(h.launcher.calls.isEmpty)
        #expect(h.prompter.shown.first?.kind == .unavailable)
        #expect(h.prompter.shown.first?.intendedBrowserName == Self.chrome)
        #expect(h.recorder.events.first?.reason == "domain rule")
    }

    @Test func htmlFileEventsAreUnchangedByDomainRules() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("URLHandler-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let html = dir.appendingPathComponent("page.html")
        try Data("<html/>".utf8).write(to: html)
        let local = Rule(domain: "localhost", targetBrowserIdentifier: Self.chrome)

        let h = Harness(domainRules: [local], installed: Self.installed)
        await h.handle([html.absoluteString], kind: .openDocuments)
        #expect(h.launcher.calls.first?.urls == [html])
        #expect(h.launcher.calls.first?.browser == edge)
        #expect(h.recorder.events.first?.reason == "rule")
    }

    @Test func observerGetsTheDomainRulesPositionAndDomain() {
        let h = Harness(domainRules: [google, meet], installed: Self.installed)
        h.service.handle(h.event(["https://meet.google.com/abc"]))?.cancel()
        let captured = h.observer.observed.first
        // The position in the one list of rules: the Slack app rule comes first.
        #expect(captured?.matchedRule == .domain(position: 3, domain: "meet.google.com"))
        #expect(captured?.reason == "domain rule")
    }
}

/// Rules for an app and a site at the event level.
@Suite("URLHandlerService — rules for an app and a site")
@MainActor
struct URLHandlerServiceAppAndSiteRuleTests {
    static let chrome = "com.google.Chrome"
    static let installed = [safari: "Safari", edge: "Microsoft Edge", chrome: "Google Chrome"]
    /// Slack · meet.google.com → Chrome; meet.google.com → Safari; Slack → Edge.
    static let rules = [
        Rule(sourceBundleIdentifier: slackID, domain: "meet.google.com", targetBrowserIdentifier: chrome),
        Rule(domain: "meet.google.com", targetBrowserIdentifier: safari),
        Rule(sourceBundleIdentifier: slackID, targetBrowserIdentifier: edge),
    ]

    @Test func anAppAndASiteRuleOpensTheLinkAndIsRecordedWithItsReason() async {
        let h = Harness(routingRules: Self.rules, installed: Self.installed)
        await h.handle(["https://meet.google.com/abc?token=SECRET"])

        #expect(h.launcher.calls == [.init(urls: [URL(string: "https://meet.google.com/abc?token=SECRET")!],
                                           browser: Self.chrome)])
        let event = h.recorder.events.first
        #expect(h.recorder.events.count == 1)
        #expect(event?.outcome == .opened)
        #expect(event?.reason == "app and domain rule")
        #expect(event?.sourceName == "Slack")
        #expect(event?.browserName == "Google Chrome")
        #expect(event?.hosts == ["meet.google.com"])
        #expect(!String(describing: h.recorder.events).contains("SECRET"))
    }

    @Test func withAnUnknownSenderTheSiteRuleApplies() async {
        let h = Harness(resolution: .unknown(reason: "Sender exited"), routingRules: Self.rules, installed: Self.installed)
        await h.handle(["https://meet.google.com/abc"])
        #expect(h.launcher.calls.first?.browser == safari)
        #expect(h.recorder.events.first?.reason == "domain rule")
    }

    @Test func severalURLsWithTheSameAppAndSiteRuleOpenInOneLaunch() async {
        let h = Harness(routingRules: Self.rules, installed: Self.installed)
        await h.handle(["https://meet.google.com/a", "https://MEET.google.com/b"])
        #expect(h.launcher.calls.count == 1)
        #expect(h.launcher.calls.first?.urls.count == 2)
        #expect(h.launcher.calls.first?.browser == Self.chrome)
        #expect(h.recorder.events.count == 1)
        #expect(h.recorder.events.first?.reason == "app and domain rule")
    }

    @Test(arguments: [
        ("https://meet.google.com/abc", true,
         MatchedRule.appAndDomain(position: 1, sourceBundleIdentifier: slackID, domain: "meet.google.com")),
        ("https://meet.google.com/abc", false, MatchedRule.domain(position: 2, domain: "meet.google.com")),
        ("https://example.com/", true, MatchedRule.app(position: 3, sourceBundleIdentifier: slackID)),
    ])
    func observerGetsTheKindAndPositionOfTheMatchedRule(url: String, senderIsKnown: Bool, expected: MatchedRule) {
        let resolution: SourceResolution = senderIsKnown
            ? .identified(slack, method: .senderIsApplication, confidence: .high) : .unknown(reason: "Sender exited")
        let h = Harness(resolution: resolution, routingRules: Self.rules, installed: Self.installed)
        h.service.handle(h.event([url]))?.cancel()
        #expect(h.observer.observed.first?.matchedRule == expected)
    }
}
