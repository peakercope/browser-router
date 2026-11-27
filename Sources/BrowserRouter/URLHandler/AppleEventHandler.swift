import AppKit
import ApplicationDetector
import URLRouting

/// Receives GURL (http/https) and odoc (HTML file) events and hands them to the coordinator.
///
/// Everything up to the routing decision runs synchronously inside the handler:
/// the sender may exit, and its PID be reused, moments after sending.
@MainActor
final class AppleEventHandler: NSObject {
    private let service: URLHandlerService
    /// For Settings → Diagnostics.
    private(set) var isInstalled = false

    init(service: URLHandlerService) {
        self.service = service
    }

    /// Call from `applicationWillFinishLaunching` so the URL that cold-launches the app is captured.
    func install() {
        NSAppleEventManager.shared().setEventHandler(
            self,
            andSelector: #selector(handleGetURL(_:withReplyEvent:)),
            forEventClass: IncomingURLEvent.getURLClass,
            andEventID: IncomingURLEvent.getURLID)
        isInstalled = true
    }

    @objc private func handleGetURL(_ event: NSAppleEventDescriptor, withReplyEvent reply: NSAppleEventDescriptor) {
        let start = ContinuousClock.now  // first line: timings are measured from here
        let receivedAt = Date()
        guard let incoming = IncomingURLEvent(appleEvent: event, receivedAt: receivedAt) else { return }
        service.handle(incoming, startedAt: start)
    }

    /// Called from `NSApplicationDelegate.application(_:open:)`. Testing confirmed that
    /// `currentAppleEvent` is the odoc event there and carries 'spid'. AppKit's `urls` are
    /// authoritative for the files; the event supplies only the sender.
    func handleOpenDocuments(_ urls: [URL]) {
        let start = ContinuousClock.now  // first line: timings are measured from here
        let receivedAt = Date()
        let current = NSAppleEventManager.shared().currentAppleEvent
        let sender = current
            .flatMap { IncomingURLEvent(appleEvent: $0, receivedAt: receivedAt) }
            .flatMap { $0.kind == .openDocuments ? $0 : nil }
        service.handle(IncomingURLEvent(
            kind: .openDocuments,
            rawURLs: urls.map(\.absoluteString),
            senderPID: sender?.senderPID,
            senderAuditToken: sender?.senderAuditToken,
            receivedAt: receivedAt),
            startedAt: start)
    }
}
