import AppKit
import Foundation
import Testing
@testable import ApplicationDetector

@Suite("IncomingURLEvent from NSAppleEventDescriptor")
struct IncomingURLEventTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func makeEvent(_ eventClass: String, _ eventID: String) -> NSAppleEventDescriptor {
        NSAppleEventDescriptor(
            eventClass: FourCC.code(eventClass), eventID: FourCC.code(eventID),
            targetDescriptor: nil, returnID: AEReturnID(kAutoGenerateReturnID),
            transactionID: AETransactionID(kAnyTransactionID))
    }

    @Test func getURLWithSingleString() throws {
        let descriptor = makeEvent("GURL", "GURL")
        descriptor.setParam(NSAppleEventDescriptor(string: "https://example.com/a?b=c#d"), forKeyword: keyDirectObject)
        // macOS refuses to set 'spid' on an unsent event, so the sender comes in as metadata.
        let metadata = AppleEventMetadata(senderPID: 4321)

        let event = try #require(IncomingURLEvent(appleEvent: descriptor, senderMetadata: metadata, receivedAt: now))
        #expect(event.kind == .getURL)
        #expect(event.rawURLs == ["https://example.com/a?b=c#d"])
        #expect(event.senderPID == 4321)
        #expect(event.receivedAt == now)
    }

    @Test func getURLWithList() throws {
        let descriptor = makeEvent("GURL", "GURL")
        let list = NSAppleEventDescriptor.list()
        list.insert(NSAppleEventDescriptor(string: "https://one.example"), at: 1)
        list.insert(NSAppleEventDescriptor(string: "https://two.example"), at: 2)
        descriptor.setParam(list, forKeyword: keyDirectObject)

        let event = try #require(IncomingURLEvent(appleEvent: descriptor, receivedAt: now))
        #expect(event.rawURLs == ["https://one.example", "https://two.example"])
    }

    @Test func openDocumentsWithFileURLs() throws {
        let descriptor = makeEvent("aevt", "odoc")
        let list = NSAppleEventDescriptor.list()
        let a = URL(fileURLWithPath: "/tmp/a page.html")
        let b = URL(fileURLWithPath: "/tmp/b.xhtml")
        list.insert(NSAppleEventDescriptor(fileURL: a), at: 1)
        list.insert(NSAppleEventDescriptor(fileURL: b), at: 2)
        descriptor.setParam(list, forKeyword: keyDirectObject)

        let event = try #require(IncomingURLEvent(appleEvent: descriptor, receivedAt: now))
        #expect(event.kind == .openDocuments)
        #expect(event.rawURLs == [a.absoluteString, b.absoluteString])
    }

    @Test func openDocumentsWithSingleFile() throws {
        let descriptor = makeEvent("aevt", "odoc")
        let file = URL(fileURLWithPath: "/tmp/one.html")
        descriptor.setParam(NSAppleEventDescriptor(fileURL: file), forKeyword: keyDirectObject)
        let event = try #require(IncomingURLEvent(appleEvent: descriptor, receivedAt: now))
        #expect(event.rawURLs == [file.absoluteString])
    }

    @Test func unsentEventHasNoSenderPID() throws {
        let descriptor = makeEvent("GURL", "GURL")
        descriptor.setParam(NSAppleEventDescriptor(string: "https://example.com"), forKeyword: keyDirectObject)
        let event = try #require(IncomingURLEvent(appleEvent: descriptor, receivedAt: now))
        #expect(event.senderPID == nil || event.senderPID == 0)
        #expect(event.senderAuditToken == nil)
    }

    @Test func missingDirectObjectGivesNoURLs() throws {
        let event = try #require(IncomingURLEvent(appleEvent: makeEvent("GURL", "GURL"), receivedAt: now))
        #expect(event.rawURLs.isEmpty)
    }

    @Test func unrelatedEventIsNotAURLEvent() {
        #expect(IncomingURLEvent(appleEvent: makeEvent("aevt", "quit"), receivedAt: now) == nil)
    }

    @Test func carriesSenderAuditToken() throws {
        let descriptor = makeEvent("GURL", "GURL")
        let metadata = AppleEventMetadata(senderPID: 1234, senderAuditToken: AuditToken(pid: 1234, pidVersion: 7, euid: 501))
        let event = try #require(IncomingURLEvent(appleEvent: descriptor, senderMetadata: metadata, receivedAt: now))
        #expect(event.senderAuditToken?.pid == 1234)
        #expect(event.senderAuditToken?.pidVersion == 7)
    }
}
