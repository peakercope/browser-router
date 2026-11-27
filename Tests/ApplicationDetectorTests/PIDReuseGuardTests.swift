import Foundation
import Testing
@testable import ApplicationDetector
import RouterCore

@Suite("AppleEventSourceResolver — PID-reuse guard & protocol")
struct PIDReuseGuardTests {
    private let slackPath = "/Applications/Slack.app"
    private let receivedAt = Date(timeIntervalSince1970: 1_800_000_000)

    private func inspector(senderStarted: Date?) -> FakeInspector {
        var fake = FakeInspector()
        fake.bundles[slackPath] = BundleInfo(bundleIdentifier: "com.tinyspeck.slackmacgap", name: "Slack")
        fake.add(100, parent: 1, path: "\(slackPath)/Contents/MacOS/Slack", started: senderStarted)
        return fake
    }

    private func event(pid: Int32?) -> IncomingURLEvent {
        IncomingURLEvent(kind: .getURL, rawURLs: ["https://example.com"], senderPID: pid,
                         senderAuditToken: nil, receivedAt: receivedAt)
    }

    @Test func senderStartedBeforeReceiptIsIdentified() {
        let resolver = AppleEventSourceResolver(inspector: inspector(senderStarted: receivedAt - 60), ownPID: 999)
        let report = resolver.resolveSource(for: event(pid: 100))
        #expect(report.resolution.application?.bundleIdentifier == "com.tinyspeck.slackmacgap")
    }

    @Test func senderStartedAfterReceiptIsReusedPID() {
        let resolver = AppleEventSourceResolver(inspector: inspector(senderStarted: receivedAt + 0.5), ownPID: 999)
        let report = resolver.resolveSource(for: event(pid: 100))
        #expect(report.resolution == .unknown(reason: "Sender PID reused"))
    }

    @Test func unreadableStartTimeDoesNotBlockButIsTraced() {
        let resolver = AppleEventSourceResolver(inspector: inspector(senderStarted: nil), ownPID: 999)
        let report = resolver.resolveSource(for: event(pid: 100))
        #expect(report.resolution.application?.bundleIdentifier == "com.tinyspeck.slackmacgap")
        #expect(report.trace.contains { $0.note.contains("PID-reuse check skipped") })
    }

    @Test func missingPIDInEventIsUnknown() {
        let resolver = AppleEventSourceResolver(inspector: inspector(senderStarted: nil), ownPID: 999)
        guard case .unknown = resolver.resolveSource(for: event(pid: nil)).resolution else {
            Issue.record("expected unknown"); return
        }
    }

    @Test func usableThroughTheProtocol() {
        let resolver: any ApplicationSourceResolver =
            AppleEventSourceResolver(inspector: inspector(senderStarted: receivedAt - 1), ownPID: 999)
        #expect(resolver.resolveSource(for: event(pid: 100)).resolution.application != nil)
    }

    @Test func liveInspectorReadsOwnStartTime() throws {
        let snapshot = try #require(LiveProcessInspector().snapshot(of: ProcessInfo.processInfo.processIdentifier))
        let start = try #require(snapshot.startTime)
        #expect(start <= Date())
        #expect(start > Date().addingTimeInterval(-24 * 3600))
        #expect(snapshot.executablePath != nil)
    }

    @Test func liveInspectorReturnsNilForImpossiblePID() {
        #expect(LiveProcessInspector().snapshot(of: 0) == nil)
        #expect(LiveProcessInspector().snapshot(of: -1) == nil)
    }
}
