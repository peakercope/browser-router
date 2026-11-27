import Foundation
import RouterCore
import Testing
@testable import URLRouting

private func failure(
    alternative: (id: String, name: String)? = ("com.apple.Safari", "Safari"),
    source: String? = "Slack", hosts: [String] = ["example.com", "b.example"]
) -> RoutingFailure {
    RoutingFailure(
        kind: .unavailable, intendedBrowserIdentifier: "com.example.not-installed",
        intendedBrowserName: "com.example.not-installed",
        alternativeBrowserIdentifier: alternative?.id, alternativeBrowserName: alternative?.name,
        sourceName: source, hosts: hosts)
}

@MainActor
private struct Harness {
    let center = FakeNotificationCenter()
    let alert = FakeAlert(choice: .copyLink)
    let prompt: NotificationFailurePrompt

    init() {
        prompt = NotificationFailurePrompt(center: center, alert: alert)
    }

    /// Starts a prompt and waits until its notification has been posted.
    func start(_ failure: RoutingFailure) async -> (Task<FailurePromptChoice, Never>, FailureNotification) {
        let before = center.posted.count
        let task = Task { await prompt.chooseAction(for: failure) }
        await center.waitForPosts(before + 1)
        return (task, center.posted[before])
    }
}

@Suite("NotificationFailurePrompt")
@MainActor
struct NotificationFailurePromptTests {
    @Test func postsTitleBodyAndAlternativeAndNothingElse() async {
        let h = Harness()
        let (task, posted) = await h.start(failure())
        #expect(UUID(uuidString: posted.id) != nil)  // opaque id only
        #expect(posted == FailureNotification(
            id: posted.id,
            title: "Couldn't open link in com.example.not-installed",
            body: "From Slack: example.com, b.example",
            alternativeBrowserIdentifier: "com.apple.Safari",
            alternativeBrowserName: "Safari",
            isInformational: false))
        h.prompt.handle(.dismissed, forID: posted.id)
        _ = await task.value
    }

    @Test func unknownSourceAndNoHostsReadNaturally() async {
        let h = Harness()
        let (task, posted) = await h.start(failure(source: nil, hosts: []))
        #expect(posted.body == "From an unknown app: a link")
        h.prompt.handle(.dismissed, forID: posted.id)
        _ = await task.value
    }

    @Test func noAlternativeMeansNoOpenAction() async {
        let h = Harness()
        let (task, posted) = await h.start(failure(alternative: nil))
        #expect(posted.alternativeBrowserIdentifier == nil)
        #expect(posted.alternativeBrowserName == nil)
        h.prompt.handle(.copyLink, forID: posted.id)
        #expect(await task.value == .copyLink)
    }

    @Test(arguments: [
        (FailureNotificationResponse.openAlternative, FailurePromptChoice.openAlternative),
        (.copyLink, .copyLink),
        (.dismissed, .cancel),
    ])
    func responseMapsToChoiceAndRemovesTheNotification(
        _ response: FailureNotificationResponse, _ expected: FailurePromptChoice
    ) async {
        let h = Harness()
        let (task, posted) = await h.start(failure())
        h.prompt.handle(response, forID: posted.id)
        #expect(await task.value == expected)
        #expect(h.center.removed.contains(posted.id))
        #expect(h.alert.shown.isEmpty)
    }

    @Test func bodyClickShowsTheAlertAndReturnsItsChoice() async {
        let h = Harness()
        h.alert.choice = .openAlternative
        let (task, posted) = await h.start(failure())
        h.prompt.handle(.bodyClicked, forID: posted.id)
        #expect(await task.value == .openAlternative)
        #expect(h.alert.shown == [failure()])
        #expect(h.center.removed.contains(posted.id))
    }

    @Test func postFailureFallsBackToTheAlert() async {
        let h = Harness()
        h.center.postError = FakePostError()
        let choice = await h.prompt.chooseAction(for: failure())
        #expect(choice == .copyLink)
        #expect(h.alert.shown == [failure()])
    }

    @Test func unknownIDIsIgnoredAndItsNotificationRemoved() async {
        let h = Harness()
        let (task, posted) = await h.start(failure())
        h.prompt.handle(.openAlternative, forID: "stale-from-an-earlier-run")
        #expect(h.center.removed == ["stale-from-an-earlier-run"])
        h.prompt.handle(.copyLink, forID: posted.id)
        #expect(await task.value == .copyLink)
    }

    @Test func secondResponseForTheSameIDIsIgnored() async {
        let h = Harness()
        let (task, posted) = await h.start(failure())
        h.prompt.handle(.copyLink, forID: posted.id)
        h.prompt.handle(.openAlternative, forID: posted.id)  // must not resume twice
        #expect(await task.value == .copyLink)
    }

    @Test func responseArrivingWhilePostingIsKept() async {
        let h = Harness()
        h.center.holdPosts = true
        let task = Task { await h.prompt.chooseAction(for: failure()) }
        await h.center.waitForPosts(1)
        h.prompt.handle(.copyLink, forID: h.center.posted[0].id)
        h.center.releasePosts()
        #expect(await task.value == .copyLink)
    }

    @Test func cancelAllResolvesEveryPendingPromptAsCancelAndRemovesNotifications() async {
        let h = Harness()
        let (first, one) = await h.start(failure())
        let (second, two) = await h.start(failure(hosts: ["other.example"]))
        h.prompt.cancelAll()
        #expect(await first.value == .cancel)
        #expect(await second.value == .cancel)
        #expect(Set(h.center.removed).isSuperset(of: [one.id, two.id]))
        #expect(h.alert.shown.isEmpty)
    }

    @Test func responseAfterCancelAllIsIgnored() async {
        let h = Harness()
        let (task, posted) = await h.start(failure())
        h.prompt.cancelAll()
        h.prompt.handle(.openAlternative, forID: posted.id)
        #expect(await task.value == .cancel)
    }

    @Test func cancelAllWhilePostingCancels() async {
        let h = Harness()
        h.center.holdPosts = true
        let task = Task { await h.prompt.chooseAction(for: failure()) }
        await h.center.waitForPosts(1)
        h.prompt.cancelAll()
        h.center.releasePosts()
        #expect(await task.value == .cancel)
    }

    @Test func finalErrorIsAnInformationalNotification() async {
        let h = Harness()
        await h.prompt.showFinalError(for: failure(), message: "Failed to open in com.apple.Safari: boom")
        let posted = h.center.posted.first
        #expect(posted?.isInformational == true)
        #expect(posted?.title == "Couldn't open link in Safari")
        #expect(posted?.body == "Failed to open in com.apple.Safari: boom\n\nThe link was not opened. Use Copy Link next time to keep it.")
        #expect(posted?.alternativeBrowserIdentifier == nil)
        #expect(h.alert.finalErrors.isEmpty)
    }

    @Test func finalErrorFallsBackToTheAlertWhenPostingFails() async {
        let h = Harness()
        h.center.postError = FakePostError()
        await h.prompt.showFinalError(for: failure(), message: "boom")
        #expect(h.alert.finalErrors == ["boom"])
    }
}
