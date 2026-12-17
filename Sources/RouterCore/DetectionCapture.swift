import Foundation

/// The rule that decided a link, as Diagnostics shows it: its kind and its 1-based position in
/// `routingRules`. The site (as entered) is shown on screen only; the diagnostic report prints the
/// position and never the site.
public enum MatchedRule: Sendable, Hashable {
    /// A rule for an app, on any website.
    case app(position: Int, sourceBundleIdentifier: String)
    /// A rule for a site, from any app.
    case domain(position: Int, domain: String)
    /// A rule for an app and a site.
    case appAndDomain(position: Int, sourceBundleIdentifier: String, domain: String)

    /// The 1-based position in `routingRules`.
    public var position: Int {
        switch self {
        case let .app(position, _), let .domain(position, _), let .appAndDomain(position, _, _): position
        }
    }
}

/// The full detection trace of one link, captured for Settings → Diagnostics.
///
/// Holds hosts (shown in the UI only) but never a full URL. The diagnostic report leaves the
/// hosts out.
public struct CapturedDetection: Sendable, Hashable {
    public let date: Date
    public let inputKind: RoutingInputKind
    public let urlCount: Int
    /// UI only; never in the report.
    public let hosts: [String]
    public let senderPID: Int32?
    public let hasAuditToken: Bool
    /// Every process examined while resolving the sender.
    public let trace: [ResolutionStep]
    /// Method, confidence, app name and bundle ID. `nil` when the input was rejected before resolving.
    public let resolution: SourceResolution?
    /// The rule that matched, if one did.
    public let matchedRule: MatchedRule?
    /// The decision reason (`RoutingDecision.Reason.summary`), or why the input was rejected.
    public let reason: String
    /// The browser the engine chose; `nil` for rejected input.
    public let intendedBrowserIdentifier: String?

    public init(
        date: Date, inputKind: RoutingInputKind, urlCount: Int, hosts: [String], senderPID: Int32?,
        hasAuditToken: Bool, trace: [ResolutionStep], resolution: SourceResolution?, matchedRule: MatchedRule?,
        reason: String, intendedBrowserIdentifier: String?
    ) {
        self.date = date
        self.inputKind = inputKind
        self.urlCount = urlCount
        self.hosts = hosts
        self.senderPID = senderPID
        self.hasAuditToken = hasAuditToken
        self.trace = trace
        self.resolution = resolution
        self.matchedRule = matchedRule
        self.reason = reason
        self.intendedBrowserIdentifier = intendedBrowserIdentifier
    }
}

/// "Test Source Detection": capture the next link only. No timeouts, no timing-based guessing.
public struct DetectionCapture: Sendable, Hashable {
    public enum State: Sendable, Hashable {
        case idle
        case armed
        case captured(CapturedDetection)
    }

    public private(set) var state: State = .idle

    public init() {}

    /// From idle or captured: wait for the next link. Already armed: no change.
    public mutating func arm() {
        state = .armed
    }

    /// Armed → idle. A finished capture is kept.
    public mutating func stop() {
        if state == .armed { state = .idle }
    }

    /// Armed → captured. Returns `false` (and changes nothing) in any other state.
    @discardableResult
    public mutating func offer(_ detection: CapturedDetection) -> Bool {
        guard state == .armed else { return false }
        state = .captured(detection)
        return true
    }
}
