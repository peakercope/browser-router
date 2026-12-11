import Foundation

/// Copy Diagnostic Report: plain text for a bug report. Pure and deterministic.
///
/// Contains **no URLs, no hosts and no domains**: events and the capture show a host *count*, and
/// domain rules are listed by position as `(domain hidden)`. Every occurrence of the home folder is
/// replaced with `~`.
public enum DiagnosticReport {
    public struct DefaultHandler: Sendable, Hashable {
        public let name: String
        public let isRouter: Bool

        public init(name: String, isRouter: Bool) {
            self.name = name
            self.isRouter = isRouter
        }
    }

    public struct BrowserLine: Sendable, Hashable {
        public let name: String
        public let bundleIdentifier: String

        public init(name: String, bundleIdentifier: String) {
            self.name = name
            self.bundleIdentifier = bundleIdentifier
        }
    }

    /// Value types only, gathered by the app at click time.
    public struct Inputs: Sendable, Hashable {
        public var appVersion: String
        public var appBuild: String
        public var macOSVersion: String
        public var architecture: String
        public var generatedAt: Date
        /// Replaced with `~` everywhere in the output.
        public var homeDirectory: String
        public var defaultBrowserForHTTP: DefaultHandler
        public var defaultBrowserForHTTPS: DefaultHandler
        public var isLinkHandlerInstalled: Bool
        public var configurationPath: String
        public var storeStatus: String
        public var configuration: AppConfiguration
        public var notificationPermission: String
        /// Which of the fallback and rule targets are installed.
        public var installedIdentifiers: Set<String>
        public var browsers: [BrowserLine]
        public var capture: CapturedDetection?
        /// Newest first.
        public var events: [RoutingEvent]

        public init(
            appVersion: String, appBuild: String, macOSVersion: String, architecture: String, generatedAt: Date,
            homeDirectory: String, defaultBrowserForHTTP: DefaultHandler, defaultBrowserForHTTPS: DefaultHandler,
            isLinkHandlerInstalled: Bool, configurationPath: String, storeStatus: String,
            configuration: AppConfiguration, notificationPermission: String, installedIdentifiers: Set<String>,
            browsers: [BrowserLine], capture: CapturedDetection?, events: [RoutingEvent]
        ) {
            self.appVersion = appVersion
            self.appBuild = appBuild
            self.macOSVersion = macOSVersion
            self.architecture = architecture
            self.generatedAt = generatedAt
            self.homeDirectory = homeDirectory
            self.defaultBrowserForHTTP = defaultBrowserForHTTP
            self.defaultBrowserForHTTPS = defaultBrowserForHTTPS
            self.isLinkHandlerInstalled = isLinkHandlerInstalled
            self.configurationPath = configurationPath
            self.storeStatus = storeStatus
            self.configuration = configuration
            self.notificationPermission = notificationPermission
            self.installedIdentifiers = installedIdentifiers
            self.browsers = browsers
            self.capture = capture
            self.events = events
        }
    }

    public static func make(_ inputs: Inputs) -> String {
        let config = inputs.configuration
        var lines: [String] = [
            "Browser Router Diagnostic Report",
            "Browser Router \(inputs.appVersion) (\(inputs.appBuild)) · macOS \(inputs.macOSVersion) · \(inputs.architecture)",
            "Generated: \(timestamp(inputs.generatedAt))",
            "",
            "Status",
            "  Default browser (http): \(handler(inputs.defaultBrowserForHTTP))",
            "  Default browser (https): \(handler(inputs.defaultBrowserForHTTPS))",
            "  Link handler installed: \(yesNo(inputs.isLinkHandlerInstalled))",
            "  Source detection: Apple Event sender (PID)",
            "  Configuration file: \(inputs.configurationPath)",
            "  Configuration status: \(inputs.storeStatus)",
            "",
            "Settings",
            "  Routing enabled: \(yesNo(config.routingEnabled))",
            "  Match apps started from a rule's app: \(yesNo(config.matchAncestorApplications))",
            "  Notifications on routing errors: \(config.showNotificationsOnRoutingErrors ? "on" : "off")",
            "  Notification permission: \(inputs.notificationPermission)",
            "",
            "Fallback: \(config.fallbackBrowserIdentifier) (\(installed(config.fallbackBrowserIdentifier, inputs)))",
            "",
            "Rules (\(config.rules.count))",
        ]
        lines += config.rules.isEmpty ? ["  none"] : config.rules.enumerated().map { index, rule in
            let state = rule.isEnabled ? "enabled" : "disabled"
            let target = inputs.installedIdentifiers.contains(rule.targetBrowserIdentifier)
                ? "target installed" : "target NOT installed"
            return "  \(index + 1). \(rule.sourceBundleIdentifier) → \(rule.targetBrowserIdentifier), \(state), \(target)"
        }

        lines += ["", "Domain rules (\(config.domainRules.count))"]
        lines += config.domainRules.isEmpty ? ["  none"] : config.domainRules.enumerated().map { index, rule in
            let state = rule.isEnabled ? "enabled" : "disabled"
            let target = inputs.installedIdentifiers.contains(rule.targetBrowserIdentifier) ? "installed" : "not installed"
            return "  \(index + 1). (domain hidden) → \(rule.targetBrowserIdentifier), \(state), \(target)"
        }

        lines += ["", "Browsers (\(inputs.browsers.count))"]
        lines += inputs.browsers.isEmpty ? ["  none"] : inputs.browsers.map { "  \($0.name) — \($0.bundleIdentifier)" }

        lines += ["", "Last detection capture"]
        lines += inputs.capture.map(captureLines) ?? ["  none"]

        lines += ["", "Recent routing events (\(inputs.events.count), newest first)"]
        lines += inputs.events.isEmpty ? ["  none"] : inputs.events.map { "  " + eventLine($0) }

        let text = lines.joined(separator: "\n") + "\n"
        return redactingHome(text, home: inputs.homeDirectory)
    }

    // MARK: - Sections

    /// Without hosts (only their count) and without the matched domain rule's domain.
    private static func captureLines(_ capture: CapturedDetection) -> [String] {
        var lines = [
            "  Captured: \(timestamp(capture.date))",
            "  Input: \(capture.inputKind.rawValue), URLs: \(capture.urlCount), Hosts: \(capture.hosts.count)",
            "  Sender PID: \(capture.senderPID.map(String.init) ?? "none") (audit token: \(yesNo(capture.hasAuditToken)))",
            "  Resolution: \(resolution(capture.resolution))",
            "  Matched rule: \(matchedRule(capture.matchedRule))",
            "  Reason: \(capture.reason)",
            "  Browser: \(capture.intendedBrowserIdentifier ?? "none")",
            "  Trace (\(capture.trace.count))",
        ]
        lines += capture.trace.map { step in
            "    pid \(step.pid)  \(step.executablePath ?? "-")  \(step.runningApplicationBundleID ?? "-")  \(step.note)"
        }
        return lines
    }

    private static func matchedRule(_ rule: MatchedRule?) -> String {
        switch rule {
        case nil: "none"
        case let .app(source)?: source
        case let .domain(position, _)?: "domain rule \(position)"
        }
    }

    private static func resolution(_ resolution: SourceResolution?) -> String {
        switch resolution {
        case nil:
            "not resolved"
        case let .identified(app, method, confidence)?:
            "identified — \(app.name) (\(app.bundleIdentifier)), method \(method.rawValue), confidence \(confidence.rawValue)"
        case let .unknown(reason)?:
            "unknown — \(reason)"
        case let .ambiguous(reason)?:
            "ambiguous — \(reason)"
        }
    }

    private static func eventLine(_ event: RoutingEvent) -> String {
        let detection = event.detection
        return [
            timestamp(event.date),
            event.inputKind.rawValue,
            "source=\(event.sourceBundleIdentifier ?? "unknown")"
                + " pid=\(detection.senderPID.map(String.init) ?? "none")"
                + " method=\(detection.method?.rawValue ?? "none")"
                + " confidence=\(detection.confidence?.rawValue ?? "none")"
                + " reason=\"\(event.reason)\""
                + " browser=\(event.browserIdentifier ?? "none")"
                + " outcome=\"\(event.outcome.summary)\""
                + " hosts=\(event.hosts.count)"
                + " decision_us=\(event.timings.decision.wholeMicroseconds)"
                + " launch_us=\(event.timings.launchRequested.map { String($0.wholeMicroseconds) } ?? "none")",
        ].joined(separator: "  ")
    }

    // MARK: - Formatting

    private static func handler(_ handler: DefaultHandler) -> String {
        handler.isRouter ? "\(handler.name) ✓" : "\(handler.name) (not Browser Router)"
    }

    private static func installed(_ id: String, _ inputs: Inputs) -> String {
        inputs.installedIdentifiers.contains(id) ? "installed" : "NOT installed"
    }

    private static func yesNo(_ value: Bool) -> String { value ? "yes" : "no" }

    private static func timestamp(_ date: Date) -> String {
        date.formatted(.iso8601)
    }

    private static func redactingHome(_ text: String, home: String) -> String {
        let trimmed = home.hasSuffix("/") ? String(home.dropLast()) : home
        guard !trimmed.isEmpty else { return text }
        return text.replacingOccurrences(of: trimmed + "/", with: "~/")
    }
}
