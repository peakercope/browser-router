import ApplicationDetector
import BrowserSupport
import Foundation
import RouterCore
@testable import URLRouting

final class FakeResolver: ApplicationSourceResolver, @unchecked Sendable {
    // @unchecked: test-only; mutated and read on the main actor only.
    var resolution: SourceResolution
    var trace: [ResolutionStep] = []
    var calls: [IncomingURLEvent] = []

    init(_ resolution: SourceResolution) { self.resolution = resolution }

    func resolveSource(for event: IncomingURLEvent) -> SourceResolutionReport {
        calls.append(event)
        return SourceResolutionReport(resolution: resolution, trace: trace)
    }
}

struct FakeDirectory: BrowserDirectory {
    var installed: [String: String]  // bundle ID → name
    func isInstalled(bundleIdentifier: String) -> Bool { installed[bundleIdentifier] != nil }
    func displayName(forBundleIdentifier bundleIdentifier: String) -> String? { installed[bundleIdentifier] }
}

@MainActor
final class FakeLauncher: BrowserOpening {
    struct Call: Equatable { let urls: [URL]; let browser: String }
    var calls: [Call] = []
    var failures: [String: BrowserLaunchError] = [:]

    func open(_ urls: [URL], inBrowser bundleIdentifier: String) async throws(BrowserLaunchError) {
        calls.append(Call(urls: urls, browser: bundleIdentifier))
        if let error = failures[bundleIdentifier] { throw error }
    }
}

@MainActor
final class FakePrompter: FailurePrompting {
    var choice: FailurePromptChoice
    var shown: [RoutingFailure] = []
    var finalErrors: [String] = []

    init(choice: FailurePromptChoice) { self.choice = choice }

    func chooseAction(for failure: RoutingFailure) async -> FailurePromptChoice {
        shown.append(failure)
        return choice
    }

    func showFinalError(for failure: RoutingFailure, message: String) async {
        finalErrors.append(message)
    }
}

@MainActor
final class FakePasteboard: LinkCopying {
    var copied: [[URL]] = []
    func copy(_ urls: [URL]) { copied.append(urls) }
}

@MainActor
final class FakeConfiguration: ConfigurationProviding {
    var configuration: AppConfiguration
    init(_ configuration: AppConfiguration) { self.configuration = configuration }
}

@MainActor
final class FakeRecorder: RoutingEventRecording {
    var events: [RoutingEvent] = []
    func record(_ event: RoutingEvent) { events.append(event) }
}

/// A clock that moves forward by `step` on every reading, so timings are deterministic and ordered.
@MainActor
final class StepClock {
    let base = ContinuousClock.now
    let step: Duration
    private(set) var readings = 0

    init(step: Duration = .milliseconds(1)) { self.step = step }

    func now() -> ContinuousClock.Instant {
        readings += 1
        return base.advanced(by: step * readings)
    }
}

@MainActor
final class FakeObserver: DetectionObserving {
    var observed: [CapturedDetection] = []
    func observe(_ detection: CapturedDetection) { observed.append(detection) }
}

struct FakePostError: Error {}

/// `UserNotificationCenter` without the system. `holdPosts` suspends `post` until `releasePosts()`.
@MainActor
final class FakeNotificationCenter: UserNotificationCenter {
    var status: NotificationAuthorization
    var grantsRequest: Bool
    var postError: (any Error)?
    var holdPosts = false
    private(set) var statusCalls = 0
    private(set) var requestCalls = 0
    private(set) var posted: [FailureNotification] = []
    private(set) var removed: [String] = []
    private(set) var removeAllCalls = 0
    private var heldPosts: [CheckedContinuation<Void, Never>] = []

    init(status: NotificationAuthorization = .authorized, grantsRequest: Bool = true) {
        self.status = status
        self.grantsRequest = grantsRequest
    }

    func authorizationStatus() async -> NotificationAuthorization {
        statusCalls += 1
        return status
    }

    func requestAuthorization() async -> Bool {
        requestCalls += 1
        status = grantsRequest ? .authorized : .denied
        return grantsRequest
    }

    func post(_ notification: FailureNotification) async throws {
        posted.append(notification)
        if holdPosts { await withCheckedContinuation { heldPosts.append($0) } }
        if let postError { throw postError }
    }

    func releasePosts() {
        let held = heldPosts
        heldPosts = []
        held.forEach { $0.resume() }
    }

    func removeDelivered(ids: [String]) { removed += ids }
    func removeAllDelivered() { removeAllCalls += 1 }

    /// Lets suspended main-actor tasks run until `count` notifications have been posted.
    func waitForPosts(_ count: Int) async {
        while posted.count < count { await Task.yield() }
    }
}

/// The modal alert, faked: answers with `choice` and records what it was shown.
@MainActor
final class FakeAlert: FailurePrompting {
    var choice: FailurePromptChoice
    private(set) var shown: [RoutingFailure] = []
    private(set) var finalErrors: [String] = []

    init(choice: FailurePromptChoice = .cancel) { self.choice = choice }

    func chooseAction(for failure: RoutingFailure) async -> FailurePromptChoice {
        shown.append(failure)
        return choice
    }

    func showFinalError(for failure: RoutingFailure, message: String) async {
        finalErrors.append(message)
    }
}

/// A prompt that stays pending until `answer(_:)`, like an unanswered notification.
@MainActor
final class SuspendingPrompter: FailurePrompting {
    private(set) var shown: [RoutingFailure] = []
    private var pending: [CheckedContinuation<FailurePromptChoice, Never>] = []

    func chooseAction(for failure: RoutingFailure) async -> FailurePromptChoice {
        shown.append(failure)
        return await withCheckedContinuation { pending.append($0) }
    }

    func showFinalError(for failure: RoutingFailure, message: String) async {}

    func answer(_ choice: FailurePromptChoice) {
        let waiting = pending
        pending = []
        waiting.forEach { $0.resume(returning: choice) }
    }

    func waitUntilShown(_ count: Int) async {
        while shown.count < count { await Task.yield() }
    }
}

/// The configuration as tests built it before rules became one list: the rules without a site
/// first, then the rules with a site, in `routingRules`. Rule positions in warnings follow that order.
extension AppConfiguration {
    init(
        routingEnabled: Bool = true,
        fallbackBrowserIdentifier: String = AppConfiguration.defaultFallbackBrowserIdentifier,
        matchAncestorApplications: Bool = false,
        rules: [Rule],
        domainRules: [Rule] = []
    ) {
        self.init(
            routingEnabled: routingEnabled, fallbackBrowserIdentifier: fallbackBrowserIdentifier,
            matchAncestorApplications: matchAncestorApplications, routingRules: rules + domainRules)
    }

    init(
        routingEnabled: Bool = true,
        fallbackBrowserIdentifier: String = AppConfiguration.defaultFallbackBrowserIdentifier,
        matchAncestorApplications: Bool = false,
        domainRules: [Rule]
    ) {
        self.init(
            routingEnabled: routingEnabled, fallbackBrowserIdentifier: fallbackBrowserIdentifier,
            matchAncestorApplications: matchAncestorApplications, routingRules: domainRules)
    }
}
