import Foundation
import Testing
@testable import RouterCore

private func event(_ n: Int) -> RoutingEvent {
    RoutingEvent(date: Date(timeIntervalSince1970: TimeInterval(n)), sourceName: "App \(n)",
                 sourceBundleIdentifier: "app.\(n)", browserIdentifier: "com.apple.Safari",
                 browserName: "Safari", reason: "no rule", hosts: ["h\(n).example"], outcome: .opened,
                 inputKind: .link, urlCount: 1,
                 detection: .init(senderPID: 100, method: .senderIsApplication, confidence: .high,
                                  resolutionSummary: "identified"),
                 timings: .init(decision: .microseconds(200), launchRequested: .microseconds(300)))
}

@Suite("RoutingEventLog")
struct RoutingEventLogTests {
    @Test func newestFirst() {
        var log = RoutingEventLog()
        log.append(event(1))
        log.append(event(2))
        #expect(log.events.map(\.sourceName) == ["App 2", "App 1"])
    }

    /// 50 events in memory (the menu still shows the newest 20).
    @Test func keepsOnlyTheLastFifty() {
        var log = RoutingEventLog()
        for n in 1...55 { log.append(event(n)) }
        #expect(log.capacity == 50)
        #expect(log.events.count == 50)
        #expect(log.events.first?.sourceName == "App 55")
        #expect(log.events.last?.sourceName == "App 6")
    }

    @Test func customCapacity() {
        var log = RoutingEventLog(capacity: 2)
        for n in 1...3 { log.append(event(n)) }
        #expect(log.events.map(\.sourceName) == ["App 3", "App 2"])
    }

    @Test func storesDiagnosticFields() {
        var log = RoutingEventLog()
        log.append(event(1))
        let stored = log.events[0]
        #expect(stored.inputKind == .link)
        #expect(stored.urlCount == 1)
        #expect(stored.detection.senderPID == 100)
        #expect(stored.detection.method == .senderIsApplication)
        #expect(stored.detection.confidence == .high)
        #expect(stored.detection.resolutionSummary == "identified")
        #expect(stored.timings.decision == .microseconds(200))
        #expect(stored.timings.launchRequested == .microseconds(300))
    }

    @Test func eventsCarryNoFullURLsByConstruction() {
        // The model only has `hosts`; there is no field that could hold a path, query or fragment.
        // `urlCount` is the only label mentioning URLs, and it is a number.
        let sample = event(1)
        let children = Mirror(reflecting: sample).children
        let urlLabels = children.compactMap(\.label).filter { $0.lowercased().contains("url") }
        #expect(urlLabels == ["urlCount"])
        #expect(children.first { $0.label == "urlCount" }?.value is Int)
        #expect(Mirror(reflecting: sample.detection).children.allSatisfy { !($0.value is URL) })
    }

    @Test func outcomeSummaries() {
        #expect(RoutingEvent.Outcome.opened.summary == "opened")
        #expect(RoutingEvent.Outcome.failed("x").summary == "failed: x")
    }
}

@Suite("RoutingEvent.Detection")
struct RoutingEventDetectionTests {
    private let app = SourceApplication(bundleIdentifier: "a.b", name: "A", bundlePath: "/Applications/A.app", matchedPID: 7)

    @Test func identifiedCarriesMethodAndConfidence() {
        let detection = RoutingEvent.Detection(
            senderPID: 7, resolution: .identified(app, method: .senderInsideApplicationBundle, confidence: .high))
        #expect(detection == .init(senderPID: 7, method: .senderInsideApplicationBundle, confidence: .high,
                                   resolutionSummary: "identified"))
    }

    @Test func unknownHasNoMethodOrConfidence() {
        let detection = RoutingEvent.Detection(senderPID: nil, resolution: .unknown(reason: "No sender PID"))
        #expect(detection == .init(senderPID: nil, method: nil, confidence: nil, resolutionSummary: "unknown: No sender PID"))
    }

    @Test func ambiguousHasNoMethodOrConfidence() {
        let detection = RoutingEvent.Detection(senderPID: 9, resolution: .ambiguous(reason: "two apps"))
        #expect(detection == .init(senderPID: 9, method: nil, confidence: nil, resolutionSummary: "ambiguous: two apps"))
    }
}
