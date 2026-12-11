import Foundation
import Testing
@testable import RouterCore

private let home = "/Users/tester"
private let hostMarker = "HOSTMARKER-7f3a.example"
private let domainMarker = "DOMAINMARKER-2b9d.example"

private let slack = SourceApplication(
    bundleIdentifier: "com.tinyspeck.slackmacgap", name: "Slack", bundlePath: "/Applications/Slack.app", matchedPID: 321)

private func event(hosts: [String] = [hostMarker, "second.example"], outcome: RoutingEvent.Outcome = .opened) -> RoutingEvent {
    RoutingEvent(
        id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!,
        date: Date(timeIntervalSince1970: 1_800_000_000), sourceName: "Slack",
        sourceBundleIdentifier: "com.tinyspeck.slackmacgap", browserIdentifier: "com.microsoft.edgemac",
        browserName: "Microsoft Edge", reason: "rule", hosts: hosts, outcome: outcome, inputKind: .link, urlCount: 2,
        detection: .init(senderPID: 321, method: .senderIsApplication, confidence: .high, resolutionSummary: "identified"),
        timings: .init(decision: .microseconds(1_234), launchRequested: .microseconds(5_678)))
}

private func capture() -> CapturedDetection {
    CapturedDetection(
        date: Date(timeIntervalSince1970: 1_800_000_100), inputKind: .link, urlCount: 1, hosts: [hostMarker],
        senderPID: 321, hasAuditToken: true,
        trace: [ResolutionStep(pid: 321, executablePath: "\(home)/Applications/Slack.app/Contents/MacOS/Slack",
                               runningApplicationBundleID: "com.tinyspeck.slackmacgap", note: "application bundle")],
        resolution: .identified(slack, method: .senderIsApplication, confidence: .high),
        matchedRule: .app(sourceBundleIdentifier: "com.tinyspeck.slackmacgap"), reason: "rule", intendedBrowserIdentifier: "com.microsoft.edgemac")
}

private func inputs(
    rules: [RoutingRule] = [
        RoutingRule(sourceBundleIdentifier: "com.tinyspeck.slackmacgap", targetBrowserIdentifier: "com.microsoft.edgemac"),
        RoutingRule(sourceBundleIdentifier: "com.microsoft.VSCode", targetBrowserIdentifier: "com.example.gone",
                    isEnabled: false),
    ],
    domainRules: [DomainRule] = [],
    capture: CapturedDetection? = capture(),
    events: [RoutingEvent] = [event()]
) -> DiagnosticReport.Inputs {
    DiagnosticReport.Inputs(
        appVersion: "0.9.0", appBuild: "2", macOSVersion: "27.2", architecture: "arm64",
        generatedAt: Date(timeIntervalSince1970: 1_800_000_200), homeDirectory: home,
        defaultBrowserForHTTP: .init(name: "Browser Router", isRouter: true),
        defaultBrowserForHTTPS: .init(name: "Safari", isRouter: false),
        isLinkHandlerInstalled: true,
        configurationPath: "\(home)/Library/Application Support/BrowserRouter/config.json",
        storeStatus: "loaded",
        configuration: AppConfiguration(
            routingEnabled: true, fallbackBrowserIdentifier: "com.apple.Safari", matchAncestorApplications: false,
            showNotificationsOnRoutingErrors: true, rules: rules, domainRules: domainRules),
        notificationPermission: "allowed",
        installedIdentifiers: ["com.apple.Safari", "com.microsoft.edgemac"],
        browsers: [.init(name: "Safari", bundleIdentifier: "com.apple.Safari"),
                   .init(name: "Microsoft Edge", bundleIdentifier: "com.microsoft.edgemac")],
        capture: capture,
        events: events)
}

@Suite("DiagnosticReport")
struct DiagnosticReportTests {
    @Test func containsVersionsAndPlatform() {
        let report = DiagnosticReport.make(inputs())
        #expect(report.contains("Browser Router 0.9.0 (2)"))
        #expect(report.contains("macOS 27.2"))
        #expect(report.contains("arm64"))
        #expect(report.contains("2027-01-15T08:03:20Z"))  // generatedAt, UTC
    }

    @Test func containsStatusSection() {
        let report = DiagnosticReport.make(inputs())
        #expect(report.contains("Default browser (http): Browser Router ✓"))
        #expect(report.contains("Default browser (https): Safari (not Browser Router)"))
        #expect(report.contains("Link handler installed: yes"))
        #expect(report.contains("Configuration file: ~/Library/Application Support/BrowserRouter/config.json"))
        #expect(report.contains("Configuration status: loaded"))
    }

    @Test func containsSettings() {
        let report = DiagnosticReport.make(inputs())
        #expect(report.contains("Routing enabled: yes"))
        #expect(report.contains("Match apps started from a rule's app: no"))
        #expect(report.contains("Notifications on routing errors: on"))
        #expect(report.contains("Notification permission: allowed"))
    }

    @Test func containsFallbackAndRulesWithInstallState() {
        let report = DiagnosticReport.make(inputs())
        #expect(report.contains("Fallback: com.apple.Safari (installed)"))
        #expect(report.contains("com.tinyspeck.slackmacgap → com.microsoft.edgemac, enabled, target installed"))
        #expect(report.contains("com.microsoft.VSCode → com.example.gone, disabled, target NOT installed"))
    }

    @Test func containsBrowsers() {
        let report = DiagnosticReport.make(inputs())
        #expect(report.contains("Safari — com.apple.Safari"))
        #expect(report.contains("Microsoft Edge — com.microsoft.edgemac"))
    }

    @Test func containsCaptureWithTraceButNoHosts() {
        let report = DiagnosticReport.make(inputs())
        #expect(report.contains("Sender PID: 321 (audit token: yes)"))
        #expect(report.contains("Resolution: identified — Slack (com.tinyspeck.slackmacgap), method senderIsApplication, confidence high"))
        #expect(report.contains("Matched rule: com.tinyspeck.slackmacgap"))
        #expect(report.contains("Browser: com.microsoft.edgemac"))
        #expect(report.contains("pid 321  ~/Applications/Slack.app/Contents/MacOS/Slack  com.tinyspeck.slackmacgap  application bundle"))
        #expect(report.contains("Hosts: 1"))
    }

    @Test func eventsShowDetectionTimingsAndHostCountOnly() {
        let report = DiagnosticReport.make(inputs())
        #expect(report.contains(
            "2027-01-15T08:00:00Z  link  source=com.tinyspeck.slackmacgap pid=321 method=senderIsApplication "
                + "confidence=high reason=\"rule\" browser=com.microsoft.edgemac outcome=\"opened\" hosts=2 "
                + "decision_us=1234 launch_us=5678"))
    }

    @Test func eventsWithoutDetectionOrLaunchUseNone() {
        let rejected = RoutingEvent(
            date: Date(timeIntervalSince1970: 1_800_000_000), sourceName: nil, sourceBundleIdentifier: nil,
            browserIdentifier: nil, browserName: nil, reason: "invalid input", hosts: [],
            outcome: .rejected("Unsupported scheme: ftp"), inputKind: .htmlFile, urlCount: 1,
            detection: .notResolved(senderPID: nil),
            timings: .init(decision: .microseconds(10), launchRequested: nil))
        let report = DiagnosticReport.make(inputs(events: [rejected]))
        #expect(report.contains(
            "2027-01-15T08:00:00Z  htmlFile  source=unknown pid=none method=none confidence=none "
                + "reason=\"invalid input\" browser=none outcome=\"rejected: Unsupported scheme: ftp\" hosts=0 "
                + "decision_us=10 launch_us=none"))
    }

    @Test func noHostsAndNoHomePathAnywhere() {
        let report = DiagnosticReport.make(inputs())
        #expect(!report.contains(hostMarker))
        #expect(!report.contains("second.example"))
        #expect(!report.contains(home))
    }

    @Test func homePathInResolutionReasonsIsRedacted() {
        let unknown = CapturedDetection(
            date: Date(timeIntervalSince1970: 0), inputKind: .link, urlCount: 1, hosts: [hostMarker], senderPID: 5,
            hasAuditToken: false, trace: [], resolution: .unknown(reason: "No app bundle at \(home)/bin/tool"),
            matchedRule: nil, reason: "unknown source: No app bundle at \(home)/bin/tool",
            intendedBrowserIdentifier: "com.apple.Safari")
        let report = DiagnosticReport.make(inputs(capture: unknown))
        #expect(report.contains("~/bin/tool"))
        #expect(!report.contains(home))
        #expect(report.contains("Matched rule: none"))
    }

    @Test func emptyRulesCaptureAndEvents() {
        let report = DiagnosticReport.make(inputs(rules: [], capture: nil, events: []))
        #expect(report.contains("Rules (0)\n  none"))
        #expect(report.contains("Last detection capture\n  none"))
        #expect(report.contains("Recent routing events (0, newest first)\n  none"))
    }

    @Test func isDeterministicForFixedInputs() {
        #expect(DiagnosticReport.make(inputs()) == DiagnosticReport.make(inputs()))
    }

    // MARK: Domain rules (never their domains)

    @Test func domainRulesAreListedWithTargetAndStateButNoDomain() {
        let report = DiagnosticReport.make(inputs(domainRules: [
            DomainRule(domain: domainMarker, targetBrowserIdentifier: "com.microsoft.edgemac"),
            DomainRule(domain: "meet.\(domainMarker)", targetBrowserIdentifier: "com.example.gone", isEnabled: false),
        ]))
        #expect(report.contains("""
            Domain rules (2)
              1. (domain hidden) → com.microsoft.edgemac, enabled, installed
              2. (domain hidden) → com.example.gone, disabled, not installed
            """))
        #expect(!report.contains(domainMarker))
    }

    @Test func noDomainRulesShowsNone() {
        let report = DiagnosticReport.make(inputs(domainRules: []))
        #expect(report.contains("Domain rules (0)\n  none"))
    }

    @Test func captureOfADomainRuleShowsItsPositionButNoDomainOrHost() {
        let domainCapture = CapturedDetection(
            date: Date(timeIntervalSince1970: 0), inputKind: .link, urlCount: 1, hosts: ["app.\(domainMarker)"],
            senderPID: 5, hasAuditToken: false, trace: [], resolution: .unknown(reason: "Sender exited"),
            matchedRule: .domain(position: 2, domain: domainMarker), reason: "domain rule",
            intendedBrowserIdentifier: "com.microsoft.edgemac")
        let report = DiagnosticReport.make(inputs(
            domainRules: [DomainRule(domain: "other.example", targetBrowserIdentifier: "com.apple.Safari"),
                          DomainRule(domain: domainMarker, targetBrowserIdentifier: "com.microsoft.edgemac")],
            capture: domainCapture))
        #expect(report.contains("Matched rule: domain rule 2"))
        #expect(report.contains("Reason: domain rule"))
        #expect(!report.contains(domainMarker))
        #expect(!report.contains("other.example"))
    }

    @Test func appRuleCaptureIsUnchanged() {
        let report = DiagnosticReport.make(inputs())
        #expect(report.contains("Matched rule: com.tinyspeck.slackmacgap\n"))
    }
}
