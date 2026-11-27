import Foundation

public struct SourceApplication: Sendable, Hashable, Codable {
    public let bundleIdentifier: String
    public let name: String
    public let bundlePath: String
    /// PID of the process that matched (may be a helper or ancestor of the sender).
    public let matchedPID: Int32

    public init(bundleIdentifier: String, name: String, bundlePath: String, matchedPID: Int32) {
        self.bundleIdentifier = bundleIdentifier
        self.name = name
        self.bundlePath = bundlePath
        self.matchedPID = matchedPID
    }
}

public enum DetectionMethod: String, Sendable, Hashable, Codable {
    /// Sender PID is itself a top-level application bundle.
    case senderIsApplication
    /// Sender PID is a helper bundle/executable nested inside an application bundle.
    case senderInsideApplicationBundle
    /// Sender PID is not an app (e.g. /usr/bin/open); an ancestor process is.
    case senderAncestorApplication
}

public enum DetectionConfidence: String, Sendable, Hashable, Codable, Comparable {
    case low, medium, high

    private var rank: Int {
        switch self {
        case .low: 0
        case .medium: 1
        case .high: 2
        }
    }

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rank < rhs.rank }
}

public enum SourceResolution: Sendable, Hashable, Codable {
    case identified(SourceApplication, method: DetectionMethod, confidence: DetectionConfidence)
    case unknown(reason: String)
    case ambiguous(reason: String)

    public var application: SourceApplication? {
        if case let .identified(app, _, _) = self { return app }
        return nil
    }
}

/// One process examined while resolving a sender, for diagnostics.
public struct ResolutionStep: Sendable, Hashable, Codable {
    public let pid: Int32
    public let executablePath: String?
    public let runningApplicationBundleID: String?
    public let note: String

    public init(pid: Int32, executablePath: String?, runningApplicationBundleID: String?, note: String) {
        self.pid = pid
        self.executablePath = executablePath
        self.runningApplicationBundleID = runningApplicationBundleID
        self.note = note
    }
}

/// A resolution plus the trace of processes examined to reach it (diagnostics only).
public struct SourceResolutionReport: Sendable, Hashable, Codable {
    public let resolution: SourceResolution
    public let trace: [ResolutionStep]

    public init(resolution: SourceResolution, trace: [ResolutionStep]) {
        self.resolution = resolution
        self.trace = trace
    }
}
