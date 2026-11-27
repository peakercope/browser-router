import Foundation

/// What kind of input an event carried.
public enum RoutingInputKind: String, Sendable, Hashable {
    /// An http(s) link (GURL).
    case link
    /// Local HTML files (odoc).
    case htmlFile
}

/// One routing event, already redacted: it holds hosts only, never a full URL.
public struct RoutingEvent: Sendable, Hashable, Identifiable {
    public enum Outcome: Sendable, Hashable {
        case opened
        case openedAlternative
        case copied
        case cancelled
        case failed(String)
        /// Nothing valid to open; the associated text reveals at most the scheme.
        case rejected(String)

        public var summary: String {
            switch self {
            case .opened: "opened"
            case .openedAlternative: "opened in alternative"
            case .copied: "link copied"
            case .cancelled: "cancelled"
            case let .failed(message): "failed: \(message)"
            case let .rejected(reason): "rejected: \(reason)"
            }
        }
    }

    public let id: UUID
    public let date: Date
    public let sourceName: String?
    public let sourceBundleIdentifier: String?
    public let browserIdentifier: String?
    public let browserName: String?
    /// `RoutingDecision.Reason.summary`, e.g. "rule" or "unknown source: …".
    public let reason: String
    public let hosts: [String]
    public let outcome: Outcome
    public let inputKind: RoutingInputKind
    /// Number of URLs in the event (a count only, never the URLs).
    public let urlCount: Int
    public let detection: Detection
    public let timings: Timings

    public init(
        id: UUID = UUID(), date: Date, sourceName: String?, sourceBundleIdentifier: String?,
        browserIdentifier: String?, browserName: String?, reason: String, hosts: [String], outcome: Outcome,
        inputKind: RoutingInputKind, urlCount: Int, detection: Detection, timings: Timings
    ) {
        self.id = id
        self.date = date
        self.sourceName = sourceName
        self.sourceBundleIdentifier = sourceBundleIdentifier
        self.browserIdentifier = browserIdentifier
        self.browserName = browserName
        self.reason = reason
        self.hosts = hosts
        self.outcome = outcome
        self.inputKind = inputKind
        self.urlCount = urlCount
        self.detection = detection
        self.timings = timings
    }
}

extension RoutingEvent {
    /// How the source was detected. URL-free.
    public struct Detection: Sendable, Hashable {
        public let senderPID: Int32?
        /// `nil` unless the source was identified.
        public let method: DetectionMethod?
        public let confidence: DetectionConfidence?
        /// "identified" / "unknown: …" / "ambiguous: …" ("not resolved" for rejected input).
        public let resolutionSummary: String

        public init(senderPID: Int32?, method: DetectionMethod?, confidence: DetectionConfidence?, resolutionSummary: String) {
            self.senderPID = senderPID
            self.method = method
            self.confidence = confidence
            self.resolutionSummary = resolutionSummary
        }

        public init(senderPID: Int32?, resolution: SourceResolution) {
            switch resolution {
            case let .identified(_, method, confidence):
                self.init(senderPID: senderPID, method: method, confidence: confidence, resolutionSummary: "identified")
            case let .unknown(reason):
                self.init(senderPID: senderPID, method: nil, confidence: nil, resolutionSummary: "unknown: \(reason)")
            case let .ambiguous(reason):
                self.init(senderPID: senderPID, method: nil, confidence: nil, resolutionSummary: "ambiguous: \(reason)")
            }
        }

        /// The input was rejected before the source was resolved.
        public static func notResolved(senderPID: Int32?) -> Detection {
            Detection(senderPID: senderPID, method: nil, confidence: nil, resolutionSummary: "not resolved")
        }
    }

    /// Measured from the first line of the Apple Event handler.
    public struct Timings: Sendable, Hashable {
        /// Handler entry → routing decision (or rejection).
        public let decision: Duration
        /// Handler entry → `launcher.open` first called; `nil` if nothing was launched.
        public let launchRequested: Duration?

        public init(decision: Duration, launchRequested: Duration?) {
            self.decision = decision
            self.launchRequested = launchRequested
        }
    }
}

extension Duration {
    /// Whole microseconds, for logs and the diagnostic report.
    public var wholeMicroseconds: Int64 {
        let (seconds, attoseconds) = components
        return seconds * 1_000_000 + attoseconds / 1_000_000_000_000
    }
}

/// In-memory ring buffer of the most recent routing events, newest first. Never written to disk.
public struct RoutingEventLog: Sendable, Hashable {
    public let capacity: Int
    public private(set) var events: [RoutingEvent] = []

    /// 50 events, in memory only.
    public init(capacity: Int = 50) {
        self.capacity = max(1, capacity)
    }

    public mutating func append(_ event: RoutingEvent) {
        events.insert(event, at: 0)
        if events.count > capacity { events.removeLast(events.count - capacity) }
    }
}
