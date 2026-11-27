import Foundation
import RouterCore

/// Resolves an Apple Event sender PID to the application that owns it.
///
/// Strategy (each step is deterministic; no timing heuristics, no frontmost-app guessing):
/// 1. Sender PID's executable lives inside an `.app` → the *outermost* `.app` is the source.
///    (Electron/Chromium helpers such as `Slack Helper.app` map to `Slack.app`.)
/// 2. Otherwise (e.g. `/usr/bin/open`, a CLI tool), walk the parent-process chain until a
///    process inside an `.app` is found. This is reported with lower confidence because
///    the ancestor *launched* the sender; it did not necessarily *choose* the URL.
/// 3. Nothing found → `.unknown`. Callers must then use the fallback browser.
///
/// PID-reuse guard: if the sender process started *after* the event was received, the
/// PID now belongs to a different process and the result is `.unknown("Sender PID reused")`.
public struct AppleEventSourceResolver: ApplicationSourceResolver {
    public let inspector: any ProcessInspecting
    public let ownPID: Int32
    public let maxAncestorDepth: Int

    public init(inspector: any ProcessInspecting, ownPID: Int32, maxAncestorDepth: Int = 12) {
        self.inspector = inspector
        self.ownPID = ownPID
        self.maxAncestorDepth = maxAncestorDepth
    }

    public func resolveSource(for event: IncomingURLEvent) -> SourceResolutionReport {
        resolve(senderPID: event.senderPID, receivedAt: event.receivedAt)
    }

    /// `receivedAt` enables the PID-reuse guard; without it the guard is not applied.
    public func resolve(senderPID: Int32?, receivedAt: Date? = nil) -> SourceResolutionReport {
        var trace: [ResolutionStep] = []

        guard let senderPID, senderPID > 0 else {
            return SourceResolutionReport(
                resolution: .unknown(reason: "Apple Event carried no sender PID"), trace: trace)
        }
        guard senderPID != ownPID else {
            return SourceResolutionReport(
                resolution: .unknown(reason: "Event was sent by this process"), trace: trace)
        }

        var currentPID = senderPID
        var visited: Set<Int32> = []
        for depth in 0...maxAncestorDepth {
            guard visited.insert(currentPID).inserted else {
                return SourceResolutionReport(
                    resolution: .ambiguous(reason: "Process ancestry loop at PID \(currentPID)"), trace: trace)
            }
            guard let snapshot = inspector.snapshot(of: currentPID) else {
                let reason = depth == 0
                    ? "Sender PID \(currentPID) no longer exists or is not inspectable"
                    : "Ancestor PID \(currentPID) is not inspectable"
                trace.append(ResolutionStep(pid: currentPID, executablePath: nil,
                                            runningApplicationBundleID: nil, note: reason))
                return SourceResolutionReport(resolution: .unknown(reason: reason), trace: trace)
            }

            if depth == 0, let receivedAt {
                if let startTime = snapshot.startTime {
                    if startTime > receivedAt {
                        trace.append(ResolutionStep(
                            pid: currentPID, executablePath: snapshot.executablePath,
                            runningApplicationBundleID: snapshot.runningApplicationBundleID,
                            note: "Process started after the event was received; PID was reused"))
                        return SourceResolutionReport(resolution: .unknown(reason: "Sender PID reused"), trace: trace)
                    }
                } else {
                    trace.append(ResolutionStep(
                        pid: currentPID, executablePath: snapshot.executablePath,
                        runningApplicationBundleID: snapshot.runningApplicationBundleID,
                        note: "PID-reuse check skipped: process start time unavailable"))
                }
            }

            if let appPath = Self.outermostApplicationBundlePath(for: snapshot.executablePath),
               let info = inspector.bundleInfo(atPath: appPath) {
                let isTopLevel = Self.isTopLevelExecutable(snapshot.executablePath, ofBundle: appPath)
                let method: DetectionMethod
                let confidence: DetectionConfidence
                if depth == 0 {
                    method = isTopLevel ? .senderIsApplication : .senderInsideApplicationBundle
                    confidence = .high
                } else {
                    method = .senderAncestorApplication
                    confidence = .medium
                }
                trace.append(ResolutionStep(
                    pid: currentPID, executablePath: snapshot.executablePath,
                    runningApplicationBundleID: snapshot.runningApplicationBundleID,
                    note: "Matched application bundle \(appPath) (\(info.bundleIdentifier))"))
                let app = SourceApplication(bundleIdentifier: info.bundleIdentifier, name: info.name,
                                            bundlePath: appPath, matchedPID: currentPID)
                if app.matchedPID == ownPID {
                    return SourceResolutionReport(
                        resolution: .unknown(reason: "Ancestry led back to this application"), trace: trace)
                }
                return SourceResolutionReport(
                    resolution: .identified(app, method: method, confidence: confidence), trace: trace)
            }

            trace.append(ResolutionStep(
                pid: currentPID, executablePath: snapshot.executablePath,
                runningApplicationBundleID: snapshot.runningApplicationBundleID,
                note: "Not inside an application bundle; checking parent \(snapshot.parentPID.map(String.init) ?? "unknown")"))

            guard let parent = snapshot.parentPID, parent > 1 else {
                return SourceResolutionReport(
                    resolution: .unknown(reason: "No application bundle in sender's process ancestry"),
                    trace: trace)
            }
            currentPID = parent
        }
        return SourceResolutionReport(
            resolution: .ambiguous(reason: "Ancestry deeper than \(maxAncestorDepth) levels"), trace: trace)
    }

    /// `/Applications/Slack.app/Contents/Frameworks/Slack Helper.app/Contents/MacOS/Slack Helper`
    /// → `/Applications/Slack.app`
    public static func outermostApplicationBundlePath(for executablePath: String?) -> String? {
        guard let executablePath, executablePath.hasPrefix("/") else { return nil }
        var result: [Substring] = []
        for component in executablePath.split(separator: "/", omittingEmptySubsequences: true) {
            result.append(component)
            if component.lowercased().hasSuffix(".app") {
                return "/" + result.joined(separator: "/")
            }
        }
        return nil
    }

    static func isTopLevelExecutable(_ executablePath: String?, ofBundle appPath: String) -> Bool {
        guard let executablePath else { return false }
        let relative = executablePath.dropFirst(appPath.count)
        // `<App>.app/Contents/MacOS/<exe>` with no nested bundle in between.
        return relative.hasPrefix("/Contents/MacOS/") && !relative.dropFirst(1).contains(".app/")
    }
}
