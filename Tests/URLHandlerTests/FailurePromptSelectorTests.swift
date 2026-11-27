import Foundation
import RouterCore
import Testing
@testable import URLRouting

private let failure = RoutingFailure(
    kind: .unavailable, intendedBrowserIdentifier: "com.example.not-installed",
    intendedBrowserName: "com.example.not-installed", alternativeBrowserIdentifier: "com.apple.Safari",
    alternativeBrowserName: "Safari", sourceName: "Slack", hosts: ["example.com"])

@MainActor
private struct Harness {
    let configuration: FakeConfiguration
    let center: FakeNotificationCenter
    let notification = FakeAlert(choice: .copyLink)  // stands in for NotificationFailurePrompt
    let alert = FakeAlert(choice: .openAlternative)
    let selector: FailurePromptSelector

    init(setting: Bool = true, status: NotificationAuthorization = .authorized, grantsRequest: Bool = true) {
        configuration = FakeConfiguration(AppConfiguration(showNotificationsOnRoutingErrors: setting))
        center = FakeNotificationCenter(status: status, grantsRequest: grantsRequest)
        selector = FailurePromptSelector(
            configuration: configuration, center: center, notification: notification, alert: alert)
    }
}

@Suite("FailurePromptSelector")
@MainActor
struct FailurePromptSelectorTests {
    @Test func settingOffUsesTheAlertWithoutQueryingTheCenter() async {
        let h = Harness(setting: false)
        #expect(await h.selector.chooseAction(for: failure) == .openAlternative)
        #expect(h.alert.shown.count == 1)
        #expect(h.notification.shown.isEmpty)
        #expect(h.center.statusCalls == 0)
        #expect(h.center.requestCalls == 0)
    }

    @Test func authorizedUsesTheNotification() async {
        let h = Harness(status: .authorized)
        #expect(await h.selector.chooseAction(for: failure) == .copyLink)
        #expect(h.notification.shown.count == 1)
        #expect(h.alert.shown.isEmpty)
        #expect(h.center.requestCalls == 0)
    }

    @Test func notDeterminedRequestsOnceThenUsesTheNotificationWhenGranted() async {
        let h = Harness(status: .notDetermined, grantsRequest: true)
        #expect(await h.selector.chooseAction(for: failure) == .copyLink)
        #expect(h.center.requestCalls == 1)
        #expect(h.notification.shown.count == 1)
        #expect(h.alert.shown.isEmpty)
    }

    @Test func notDeterminedRequestsOnceThenUsesTheAlertWhenDenied() async {
        let h = Harness(status: .notDetermined, grantsRequest: false)
        #expect(await h.selector.chooseAction(for: failure) == .openAlternative)
        #expect(h.center.requestCalls == 1)
        #expect(h.alert.shown.count == 1)
        #expect(h.notification.shown.isEmpty)
    }

    @Test(arguments: [NotificationAuthorization.denied, .unavailable])
    func deniedOrUnavailableUsesTheAlert(_ status: NotificationAuthorization) async {
        let h = Harness(status: status)
        #expect(await h.selector.chooseAction(for: failure) == .openAlternative)
        #expect(h.alert.shown.count == 1)
        #expect(h.notification.shown.isEmpty)
        #expect(h.center.requestCalls == 0)
    }

    @Test func statusIsReadAgainForEveryFailure() async {
        let h = Harness(status: .authorized)
        _ = await h.selector.chooseAction(for: failure)
        h.center.status = .denied  // revoked in System Settings while running
        _ = await h.selector.chooseAction(for: failure)
        #expect(h.center.statusCalls == 2)
        #expect(h.notification.shown.count == 1)
        #expect(h.alert.shown.count == 1)
    }

    @Test func settingIsReadForEveryFailure() async {
        let h = Harness(setting: true)
        _ = await h.selector.chooseAction(for: failure)
        h.configuration.configuration.showNotificationsOnRoutingErrors = false
        _ = await h.selector.chooseAction(for: failure)
        #expect(h.notification.shown.count == 1)
        #expect(h.alert.shown.count == 1)
    }

    @Test func finalErrorUsesTheNotificationWhenAllowed() async {
        let h = Harness(status: .authorized)
        await h.selector.showFinalError(for: failure, message: "boom")
        #expect(h.notification.finalErrors == ["boom"])
        #expect(h.alert.finalErrors.isEmpty)
    }

    @Test func finalErrorUsesTheAlertWhenNotAllowed() async {
        let h = Harness(status: .denied)
        await h.selector.showFinalError(for: failure, message: "boom")
        #expect(h.alert.finalErrors == ["boom"])
        #expect(h.notification.finalErrors.isEmpty)
    }

    @Test func finalErrorUsesTheAlertWhenTheSettingIsOffAndNeverRequests() async {
        let h = Harness(setting: false, status: .notDetermined)
        await h.selector.showFinalError(for: failure, message: "boom")
        #expect(h.alert.finalErrors == ["boom"])
        #expect(h.center.statusCalls == 0)
        #expect(h.center.requestCalls == 0)
    }
}
