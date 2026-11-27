import Foundation

/// A `Sendable` snapshot of a GURL or odoc Apple Event.
///
/// `NSAppleEventDescriptor` is not `Sendable` and must never leave the handler, so the
/// handler copies out exactly what routing needs. URLs are kept raw and validated later.
public struct IncomingURLEvent: Sendable, Hashable {
    public enum Kind: String, Sendable {
        /// `kInternetEventClass`/`kAEGetURL`: http/https links.
        case getURL
        /// `kCoreEventClass`/`kAEOpenDocuments`: local HTML files.
        case openDocuments
    }

    public let kind: Kind
    /// Exactly as received (file URLs as `file://` strings); validated later.
    public let rawURLs: [String]
    /// `keySenderPIDAttr` ('spid') — the only detection signal.
    public let senderPID: Int32?
    /// `keySenderAuditTokenAttr` ('tokn'), kept for diagnostics.
    public let senderAuditToken: AuditToken?
    public let receivedAt: Date

    public init(kind: Kind, rawURLs: [String], senderPID: Int32?, senderAuditToken: AuditToken?, receivedAt: Date) {
        self.kind = kind
        self.rawURLs = rawURLs
        self.senderPID = senderPID
        self.senderAuditToken = senderAuditToken
        self.receivedAt = receivedAt
    }

    /// Returns `nil` for events other than GURL and odoc.
    public init?(appleEvent event: NSAppleEventDescriptor, receivedAt: Date) {
        self.init(appleEvent: event, senderMetadata: AppleEventMetadata.extract(from: event), receivedAt: receivedAt)
    }

    /// Separate seam because macOS refuses to set the sender attributes ('spid', 'tokn') on an
    /// event that was never sent, so tests supply them as metadata instead.
    init?(appleEvent event: NSAppleEventDescriptor, senderMetadata metadata: AppleEventMetadata, receivedAt: Date) {
        let kind: Kind
        switch (event.eventClass, event.eventID) {
        case (Self.getURLClass, Self.getURLID): kind = .getURL
        case (Self.openDocumentsClass, Self.openDocumentsID): kind = .openDocuments
        default: return nil
        }

        var urls: [String] = []
        if let directObject = event.paramDescriptor(forKeyword: keyDirectObject) {
            let items: [NSAppleEventDescriptor] = directObject.descriptorType == typeAEList
                ? (directObject.numberOfItems > 0 ? (1...directObject.numberOfItems).compactMap(directObject.atIndex) : [])
                : [directObject]
            urls = items.compactMap { Self.urlString(from: $0, kind: kind) }
        }

        self.init(kind: kind, rawURLs: urls, senderPID: metadata.senderPID,
                  senderAuditToken: metadata.senderAuditToken, receivedAt: receivedAt)
    }

    /// `kInternetEventClass`/`kAEGetURL` ('GURL'/'GURL') — spelled out to avoid importing Carbon.
    public static let getURLClass: AEEventClass = FourCC.code("GURL")
    public static let getURLID: AEEventID = FourCC.code("GURL")
    /// `kCoreEventClass`/`kAEOpenDocuments` ('aevt'/'odoc').
    public static let openDocumentsClass: AEEventClass = FourCC.code("aevt")
    public static let openDocumentsID: AEEventID = FourCC.code("odoc")

    private static func urlString(from descriptor: NSAppleEventDescriptor, kind: Kind) -> String? {
        switch kind {
        case .getURL:
            return descriptor.stringValue
        case .openDocuments:
            // Files arrive as typeFileURL ('furl') or aliases; fileURLValue coerces both.
            return descriptor.fileURLValue?.absoluteString ?? descriptor.stringValue
        }
    }
}
