import Foundation
import Testing
@testable import ApplicationDetector
import RouterCore

@Suite("AuditToken / FourCC")
struct AuditTokenTests {
    @Test func decodesPIDAndVersion() {
        var values: [UInt32] = [0, 501, 20, 501, 20, 1234, 100_004, 77]
        let data = Data(bytes: &values, count: 32)
        let token = AuditToken(data: data)
        #expect(token?.pid == 1234)
        #expect(token?.pidVersion == 77)
        #expect(token?.euid == 501)
    }

    @Test func rejectsWrongSize() {
        #expect(AuditToken(data: Data(count: 16)) == nil)
    }

    @Test func fourCCRoundTrip() {
        #expect(FourCC.string(FourCC.code("GURL")) == "GURL")
        #expect(FourCC.code("spid") == 0x7370_6964)
    }

    @Test func extractsFromSyntheticEvent() {
        let event = NSAppleEventDescriptor(
            eventClass: FourCC.code("GURL"), eventID: FourCC.code("GURL"),
            targetDescriptor: nil, returnID: AEReturnID(kAutoGenerateReturnID),
            transactionID: AETransactionID(kAnyTransactionID))
        event.setParam(NSAppleEventDescriptor(string: "https://example.com/a?b=c"), forKeyword: FourCC.code("----"))
        let metadata = AppleEventMetadata.extract(from: event)
        #expect(metadata.eventClass == "GURL")
        #expect(metadata.directObject == "https://example.com/a?b=c")
        // A locally constructed (never sent) event carries no sender attributes.
        #expect(metadata.senderPID == nil || metadata.senderPID == 0)
        #expect(metadata.senderWasOverridden == false)
    }

    @Test func overrideDetection() {
        var metadata = AppleEventMetadata(senderPID: 10)
        metadata.actualSenderAuditToken = AuditToken(pid: 20, pidVersion: 1, euid: 501)
        #expect(metadata.senderWasOverridden)
        metadata.actualSenderAuditToken = AuditToken(pid: 10, pidVersion: 1, euid: 501)
        #expect(!metadata.senderWasOverridden)
    }
}
