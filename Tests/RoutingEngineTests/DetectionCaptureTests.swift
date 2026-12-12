import Foundation
import Testing
@testable import RouterCore

private func detection(_ host: String) -> CapturedDetection {
    CapturedDetection(
        date: Date(timeIntervalSince1970: 0), inputKind: .link, urlCount: 1, hosts: [host], senderPID: 42,
        hasAuditToken: true,
        trace: [ResolutionStep(pid: 42, executablePath: "/Applications/A.app/Contents/MacOS/A",
                               runningApplicationBundleID: "a.b", note: "application")],
        resolution: .identified(
            SourceApplication(bundleIdentifier: "a.b", name: "A", bundlePath: "/Applications/A.app", matchedPID: 42),
            method: .senderIsApplication, confidence: .high),
        matchedRule: .app(position: 1, sourceBundleIdentifier: "a.b"), reason: "rule", intendedBrowserIdentifier: "com.microsoft.edgemac")
}

@Suite("DetectionCapture")
struct DetectionCaptureTests {
    @Test func startsIdle() {
        #expect(DetectionCapture().state == .idle)
    }

    @Test func idleIgnoresOffers() {
        var capture = DetectionCapture()
        #expect(capture.offer(detection("a.example")) == false)
        #expect(capture.state == .idle)
    }

    @Test func armThenOfferCaptures() {
        var capture = DetectionCapture()
        capture.arm()
        #expect(capture.state == .armed)
        #expect(capture.offer(detection("a.example")) == true)
        #expect(capture.state == .captured(detection("a.example")))
    }

    @Test func secondOfferIsIgnored() {
        var capture = DetectionCapture()
        capture.arm()
        capture.offer(detection("first.example"))
        #expect(capture.offer(detection("second.example")) == false)
        #expect(capture.state == .captured(detection("first.example")))
    }

    @Test func stopReturnsToIdleAndIgnoresLaterOffers() {
        var capture = DetectionCapture()
        capture.arm()
        capture.stop()
        #expect(capture.state == .idle)
        #expect(capture.offer(detection("a.example")) == false)
    }

    @Test func stopDoesNotDiscardACapture() {
        var capture = DetectionCapture()
        capture.arm()
        capture.offer(detection("a.example"))
        capture.stop()
        #expect(capture.state == .captured(detection("a.example")))
    }

    @Test func reArmFromCapturedCapturesTheNextOne() {
        var capture = DetectionCapture()
        capture.arm()
        capture.offer(detection("first.example"))
        capture.arm()
        #expect(capture.state == .armed)
        capture.offer(detection("second.example"))
        #expect(capture.state == .captured(detection("second.example")))
    }

    @Test func armWhileArmedStaysArmed() {
        var capture = DetectionCapture()
        capture.arm()
        capture.arm()
        #expect(capture.state == .armed)
    }
}

@Suite("MatchedRule")
struct MatchedRuleTests {
    @Test(arguments: [
        (MatchedRule.app(position: 1, sourceBundleIdentifier: "a.b"), 1),
        (MatchedRule.domain(position: 2, domain: "example.com"), 2),
        (MatchedRule.appAndDomain(position: 3, sourceBundleIdentifier: "a.b", domain: "example.com"), 3),
    ])
    func everyKindHasItsPositionInTheList(rule: MatchedRule, position: Int) {
        #expect(rule.position == position)
    }
}
