import Combine
import Foundation
import RouterCore

/// One row of the Diagnostics tab's Status section.
public struct DiagnosticsStatusRow: Identifiable, Equatable, Sendable {
    public enum Kind: Equatable, Hashable, Sendable {
        case defaultBrowser, linkHandler, sourceDetection, accessibility, notifications, configuration
    }

    public enum Action: Equatable, Sendable {
        case makeDefault, openNotificationSettings
    }

    public let id: Kind
    public let label: String
    public let value: String
    public let isWarning: Bool
    public let action: Action?
}

/// One labelled value of the captured detection.
public struct DiagnosticsField: Identifiable, Equatable, Sendable {
    public let label: String
    public let value: String
    public var id: String { label }
}

/// One process examined while resolving the captured link's sender.
public struct DiagnosticsTraceRow: Identifiable, Equatable, Sendable {
    public let id: Int
    public let pid: String
    public let executable: String
    public let bundleIdentifier: String
    public let note: String
}

/// One row of Recent Routing Events. Hosts only, never URLs.
public struct DiagnosticsEventRow: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let time: String
    public let source: String
    public let methodConfidence: String
    public let browser: String
    public let reason: String
    public let outcome: String
    public let hosts: String
}

/// Backs Settings → Diagnostics: status, Test Source Detection, Test Rules,
/// recent events and Copy Diagnostic Report. No SwiftUI; testable with fakes.
@MainActor
public final class DiagnosticsModel: ObservableObject {
    @Published public private(set) var statusRows: [DiagnosticsStatusRow] = []
    @Published public private(set) var captureState: DetectionCapture.State = .idle
    @Published public private(set) var captureFields: [DiagnosticsField] = []
    @Published public private(set) var traceRows: [DiagnosticsTraceRow] = []
    @Published public private(set) var eventRows: [DiagnosticsEventRow] = []
    /// `nil` until the first check finishes.
    @Published public private(set) var notificationPermission: NotificationPermission?
    /// Whether the Test Rules sheet is shown (view state lives here).
    @Published public var isRuleTesterPresented = false
    /// Test Rules…; set by the app's wiring. It holds the tester's URL, which never reaches `diagnostics`.
    public var ruleTester: RuleTesterModel?

    private let diagnostics: any DiagnosticsProviding
    private let editor: any ConfigurationEditing
    private let defaultBrowser: any DefaultBrowserControlling
    private let notifications: any NotificationPermissionProviding
    private var subscriptions: Set<AnyCancellable> = []

    public init(
        diagnostics: any DiagnosticsProviding,
        editor: any ConfigurationEditing,
        defaultBrowser: any DefaultBrowserControlling,
        notifications: any NotificationPermissionProviding
    ) {
        self.diagnostics = diagnostics
        self.editor = editor
        self.defaultBrowser = defaultBrowser
        self.notifications = notifications
        applyStatus()
        applyDiagnostics()

        editor.configurationPublisher
            .sink { [weak self] _ in self?.applyStatus() }
            .store(in: &subscriptions)
        defaultBrowser.defaultBrowserChanges
            .sink { [weak self] in self?.applyStatus() }
            .store(in: &subscriptions)
        diagnostics.diagnosticsChanges
            .sink { [weak self] in self?.applyDiagnostics() }
            .store(in: &subscriptions)
    }

    // MARK: - Intents

    /// When the window appears or the app becomes active.
    public func refreshOnAppear() {
        defaultBrowser.refresh()
        applyStatus()
        applyDiagnostics()
        Task { await refreshNotificationPermission() }
    }

    /// Reads the permission without ever requesting it.
    public func refreshNotificationPermission() async {
        notificationPermission = await notifications.permission()
        applyStatus()
    }

    /// Test…: capture the next link.
    public func startCapture() {
        diagnostics.armCapture()
    }

    public func stopCapture() {
        diagnostics.stopCapture()
    }

    public func makeDefault() {
        defaultBrowser.makeRouterDefault()
    }

    /// Test Rules….
    public func showRuleTester() {
        guard ruleTester != nil else { return }
        isRuleTesterPresented = true
    }

    /// Done, or the sheet closing any other way: the URL is not kept.
    public func closeRuleTester() {
        isRuleTesterPresented = false
        ruleTester?.dismiss()
    }

    public func openNotificationSettings() {
        notifications.openNotificationSettings()
    }

    /// Plain text on the clipboard; no hosts, no URLs.
    public func copyReport() {
        let inputs = diagnostics.reportInputs(notificationPermission: notificationPermission?.displayText ?? "not checked")
        diagnostics.copyToPasteboard(DiagnosticReport.make(inputs))
    }

    // MARK: - Status

    private func applyStatus() {
        statusRows = [
            defaultBrowserRow(),
            DiagnosticsStatusRow(
                id: .linkHandler, label: "Link handler",
                value: diagnostics.isLinkHandlerInstalled ? "✓ Installed" : "⚠ Not installed",
                isWarning: !diagnostics.isLinkHandlerInstalled, action: nil),
            DiagnosticsStatusRow(
                id: .sourceDetection, label: "Source detection", value: "Apple Event sender (PID)",
                isWarning: false, action: nil),
            // Nothing is requested.
            DiagnosticsStatusRow(
                id: .accessibility, label: "Accessibility permission",
                value: "Not required — Browser Router identifies the source from the Apple Event sender.",
                isWarning: false, action: nil),
            notificationsRow(),
            DiagnosticsStatusRow(
                id: .configuration, label: "Configuration",
                value: editor.isConfigurationWritable
                    ? "✓ Loaded" : "⚠ " + (editor.storeMessage ?? "The configuration file can't be edited"),
                isWarning: !editor.isConfigurationWritable, action: nil),
        ]
    }

    private func defaultBrowserRow() -> DiagnosticsStatusRow {
        let http = diagnostics.defaultHandler(forScheme: "http")
        let https = diagnostics.defaultHandler(forScheme: "https")
        let isRouter = http.isRouter && https.isRouter
        let value: String
        if isRouter {
            value = "✓ Browser Router"
        } else if http.name == https.name {
            value = "⚠ \(http.name)"
        } else {
            value = "⚠ \(http.name) (http) / \(https.name) (https)"
        }
        return DiagnosticsStatusRow(
            id: .defaultBrowser, label: "Default browser (http / https)", value: value,
            isWarning: !isRouter, action: isRouter ? nil : .makeDefault)
    }

    private func notificationsRow() -> DiagnosticsStatusRow {
        let isOn = editor.configuration.showNotificationsOnRoutingErrors
        let value = !isOn ? "Off" : notificationPermission.map { "On · \($0.displayText)" } ?? "On"
        let isDenied = notificationPermission == .denied
        return DiagnosticsStatusRow(
            id: .notifications, label: "Notifications", value: value,
            isWarning: isOn && isDenied, action: isDenied ? .openNotificationSettings : nil)
    }

    // MARK: - Capture and events

    private func applyDiagnostics() {
        captureState = diagnostics.capture.state
        if case let .captured(detection) = captureState {
            captureFields = fields(for: detection)
            traceRows = detection.trace.enumerated().map { index, step in
                DiagnosticsTraceRow(
                    id: index, pid: String(step.pid), executable: step.executablePath ?? "—",
                    bundleIdentifier: step.runningApplicationBundleID ?? "—", note: step.note)
            }
        } else {
            captureFields = []
            traceRows = []
        }
        eventRows = diagnostics.recentEvents.map(row(for:))
    }

    private func fields(for detection: CapturedDetection) -> [DiagnosticsField] {
        let app: String
        var bundleID = "—", method = "—", confidence = "—"
        switch detection.resolution {
        case let .identified(source, detectionMethod, detectionConfidence)?:
            app = source.name
            bundleID = source.bundleIdentifier
            method = detectionMethod.rawValue
            confidence = detectionConfidence.rawValue
        case .unknown?: app = "Unknown"
        case .ambiguous?: app = "Ambiguous"
        case nil: app = "Not resolved"
        }
        let browser = detection.intendedBrowserIdentifier.map { id in
            diagnostics.displayName(forBundleIdentifier: id).map { "\($0) (\(id))" } ?? id
        } ?? "none"
        return [
            DiagnosticsField(label: "App", value: app),
            DiagnosticsField(label: "Bundle ID", value: bundleID),
            DiagnosticsField(label: "Sender PID", value: detection.senderPID.map(String.init) ?? "none"),
            DiagnosticsField(label: "Method", value: method),
            DiagnosticsField(label: "Confidence", value: confidence),
            DiagnosticsField(label: "Rule", value: Self.ruleText(detection.matchedRule)),
            DiagnosticsField(label: "Browser", value: browser),
            DiagnosticsField(label: "Reason", value: detection.reason),
            DiagnosticsField(label: "Hosts", value: detection.hosts.isEmpty ? "none" : detection.hosts.joined(separator: ", ")),
        ]
    }

    /// On screen only: the site is shown here, never in the diagnostic report.
    private static func ruleText(_ rule: MatchedRule?) -> String {
        switch rule {
        case nil: "none"
        case let .app(_, source)?: "App: \(source)"
        case let .domain(_, domain)?: "Domain: \(domain)"
        case let .appAndDomain(_, source, domain)?: "App and domain: \(source) · \(domain)"
        }
    }

    private func row(for event: RoutingEvent) -> DiagnosticsEventRow {
        let detection = event.detection
        let methodConfidence = detection.method.map { method in
            "\(method.rawValue) · \(detection.confidence?.rawValue ?? "—")"
        } ?? "—"
        return DiagnosticsEventRow(
            id: event.id,
            time: event.date.formatted(date: .omitted, time: .standard),
            source: event.sourceName ?? event.sourceBundleIdentifier ?? "Unknown",
            methodConfidence: methodConfidence,
            browser: event.browserName ?? event.browserIdentifier ?? "—",
            reason: event.reason,
            outcome: event.outcome.summary,
            hosts: event.hosts.joined(separator: ", "))
    }
}
