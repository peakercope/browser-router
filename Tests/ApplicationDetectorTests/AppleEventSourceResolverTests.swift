import Foundation
import Testing
@testable import ApplicationDetector
import RouterCore

/// Fake process table for deterministic resolver tests.
struct FakeInspector: ProcessInspecting {
    var processes: [Int32: ProcessSnapshot] = [:]
    var bundles: [String: BundleInfo] = [:]

    func snapshot(of pid: Int32) -> ProcessSnapshot? { processes[pid] }
    func bundleInfo(atPath path: String) -> BundleInfo? { bundles[path] }

    mutating func add(_ pid: Int32, parent: Int32?, path: String?, app: String? = nil, started: Date? = nil) {
        processes[pid] = ProcessSnapshot(pid: pid, parentPID: parent, executablePath: path,
                                         runningApplicationBundleID: app, startTime: started)
    }
}

private let slackPath = "/Applications/Slack.app"
private let codePath = "/Applications/Visual Studio Code.app"

private func standardInspector() -> FakeInspector {
    var fake = FakeInspector()
    fake.bundles[slackPath] = BundleInfo(bundleIdentifier: "com.tinyspeck.slackmacgap", name: "Slack")
    fake.bundles[codePath] = BundleInfo(bundleIdentifier: "com.microsoft.VSCode", name: "Code")
    fake.add(100, parent: 1, path: "\(slackPath)/Contents/MacOS/Slack", app: "com.tinyspeck.slackmacgap")
    fake.add(101, parent: 100, path: "\(slackPath)/Contents/Frameworks/Slack Helper.app/Contents/MacOS/Slack Helper")
    fake.add(200, parent: 1, path: "\(codePath)/Contents/MacOS/Code", app: "com.microsoft.VSCode")
    fake.add(201, parent: 200, path: "\(codePath)/Contents/Frameworks/Code Helper (Plugin).app/Contents/MacOS/Code Helper (Plugin)")
    fake.add(202, parent: 201, path: "/bin/zsh")
    fake.add(203, parent: 202, path: "/usr/bin/open")
    fake.add(300, parent: 1, path: "/usr/libexec/somedaemon")
    return fake
}

@Suite("AppleEventSourceResolver")
struct AppleEventSourceResolverTests {
    let resolver = AppleEventSourceResolver(inspector: standardInspector(), ownPID: 999)

    @Test func senderIsTopLevelApplication() {
        let report = resolver.resolve(senderPID: 100)
        guard case let .identified(app, method, confidence) = report.resolution else {
            Issue.record("expected identified, got \(report.resolution)"); return
        }
        #expect(app.bundleIdentifier == "com.tinyspeck.slackmacgap")
        #expect(method == .senderIsApplication)
        #expect(confidence == .high)
    }

    @Test func helperMapsToEnclosingApplication() {
        let report = resolver.resolve(senderPID: 101)
        guard case let .identified(app, method, confidence) = report.resolution else {
            Issue.record("expected identified"); return
        }
        #expect(app.bundleIdentifier == "com.tinyspeck.slackmacgap")
        #expect(app.matchedPID == 101)
        #expect(method == .senderInsideApplicationBundle)
        #expect(confidence == .high)
    }

    @Test func nonApplicationSenderWalksAncestry() {
        let report = resolver.resolve(senderPID: 203)
        guard case let .identified(app, method, confidence) = report.resolution else {
            Issue.record("expected identified"); return
        }
        #expect(app.bundleIdentifier == "com.microsoft.VSCode")
        #expect(app.matchedPID == 201)
        #expect(method == .senderAncestorApplication)
        #expect(confidence == .medium)
        #expect(report.trace.count == 3)
    }

    @Test func missingPIDIsUnknown() {
        #expect(resolver.resolve(senderPID: nil).resolution.application == nil)
        #expect(resolver.resolve(senderPID: 0).resolution.application == nil)
        #expect(resolver.resolve(senderPID: -5).resolution.application == nil)
    }

    @Test func exitedProcessIsUnknown() {
        guard case let .unknown(reason) = resolver.resolve(senderPID: 4242).resolution else {
            Issue.record("expected unknown"); return
        }
        #expect(reason.contains("no longer exists"))
    }

    @Test func daemonWithoutAppAncestorIsUnknown() {
        guard case .unknown = resolver.resolve(senderPID: 300).resolution else {
            Issue.record("expected unknown"); return
        }
    }

    @Test func ownProcessIsUnknown() {
        guard case .unknown = resolver.resolve(senderPID: 999).resolution else {
            Issue.record("expected unknown"); return
        }
    }

    @Test func bundleWithoutIdentifierKeepsWalking() {
        var fake = standardInspector()
        fake.add(400, parent: 100, path: "/Users/x/Odd.app/Contents/MacOS/Odd")  // no BundleInfo registered
        let report = AppleEventSourceResolver(inspector: fake, ownPID: 999).resolve(senderPID: 400)
        #expect(report.resolution.application?.bundleIdentifier == "com.tinyspeck.slackmacgap")
    }

    @Test func ancestryLoopIsAmbiguous() {
        var fake = FakeInspector()
        fake.add(10, parent: 11, path: "/bin/a")
        fake.add(11, parent: 10, path: "/bin/b")
        guard case .ambiguous = AppleEventSourceResolver(inspector: fake, ownPID: 1).resolve(senderPID: 10).resolution else {
            Issue.record("expected ambiguous"); return
        }
    }

    @Test func depthLimitIsAmbiguous() {
        var fake = FakeInspector()
        for pid in Int32(10)..<Int32(40) { fake.add(pid, parent: pid + 1, path: "/bin/x") }
        let resolver = AppleEventSourceResolver(inspector: fake, ownPID: 1, maxAncestorDepth: 5)
        guard case .ambiguous = resolver.resolve(senderPID: 10).resolution else {
            Issue.record("expected ambiguous"); return
        }
    }

    @Test(arguments: [
        ("/Applications/Slack.app/Contents/Frameworks/Slack Helper.app/Contents/MacOS/Slack Helper", "/Applications/Slack.app"),
        ("/Applications/Visual Studio Code.app/Contents/MacOS/Code", "/Applications/Visual Studio Code.app"),
        ("/usr/bin/open", nil),
        ("relative/Foo.app/x", nil),
    ] as [(String, String?)])
    func outermostBundle(path: String, expected: String?) {
        #expect(AppleEventSourceResolver.outermostApplicationBundlePath(for: path) == expected)
    }
}
