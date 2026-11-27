import Foundation

/// Decoded subset of a kernel `audit_token_t` carried in an Apple Event
/// (`keySenderAuditTokenAttr` 'tokn' / `keyActualSenderAuditToken` 'acat').
///
/// `audit_token_t` is `struct { unsigned int val[8]; }`. libbsm's
/// `audit_token_to_pid()` returns `val[5]` and `audit_token_to_pidversion()`
/// returns `val[7]`. Decoding here keeps the logic unit-testable without
/// linking libbsm; the decoded PID is cross-checked against 'spid' at runtime.
public struct AuditToken: Sendable, Hashable, Codable {
    public let pid: Int32
    public let pidVersion: Int32
    public let euid: UInt32

    public init(pid: Int32, pidVersion: Int32, euid: UInt32) {
        self.pid = pid
        self.pidVersion = pidVersion
        self.euid = euid
    }

    public init?(data: Data) {
        guard data.count == 8 * MemoryLayout<UInt32>.size else { return nil }
        let values: [UInt32] = data.withUnsafeBytes { raw in
            (0..<8).map { raw.loadUnaligned(fromByteOffset: $0 * 4, as: UInt32.self) }
        }
        self.euid = values[1]
        self.pid = Int32(bitPattern: values[5])
        self.pidVersion = Int32(bitPattern: values[7])
    }
}
