import Foundation

/// Everything that can be read from an incoming Apple Event that might
/// identify who sent it. Captured verbatim so detection decisions are evidence-based.
public struct AppleEventMetadata: Sendable, Hashable, Codable {
    public var eventClass: String
    public var eventID: String
    /// Raw direct-object string (the URL for a GURL event). Never persisted unredacted.
    public var directObject: String?
    /// 'spid' keySenderPIDAttr.
    public var senderPID: Int32?
    /// 'tokn' keySenderAuditTokenAttr.
    public var senderAuditToken: AuditToken?
    /// 'acat' keyActualSenderAuditToken — "actual (possibly over-ridden)" sender.
    public var actualSenderAuditToken: AuditToken?
    /// 'uids' keySenderUIDAttr.
    public var senderUID: Int32?
    /// 'sssb' keySenderApplicationSandboxed.
    public var senderSandboxed: Bool?
    /// 'aiea' keySenderApplicationIdentifierEntitlementAttr.
    public var senderApplicationIdentifier: String?
    /// 'esrc' keyEventSourceAttr (0 unknown, 1 direct call, 2 same process, 3 local process, 4 remote).
    public var eventSource: Int32?
    /// 'addr' keyAddressAttr — rendered as "type:value".
    public var address: String?
    /// 'from' keyOriginalAddressAttr — rendered as "type:value".
    public var originalAddress: String?
    /// 'attr' keyAppleEventAttributesAttr — every attribute keyword present on the event.
    public var attributeKeywords: [String]

    public init(
        eventClass: String = "????", eventID: String = "????", directObject: String? = nil,
        senderPID: Int32? = nil, senderAuditToken: AuditToken? = nil,
        actualSenderAuditToken: AuditToken? = nil, senderUID: Int32? = nil,
        senderSandboxed: Bool? = nil, senderApplicationIdentifier: String? = nil,
        eventSource: Int32? = nil, address: String? = nil, originalAddress: String? = nil,
        attributeKeywords: [String] = []
    ) {
        self.eventClass = eventClass
        self.eventID = eventID
        self.directObject = directObject
        self.senderPID = senderPID
        self.senderAuditToken = senderAuditToken
        self.actualSenderAuditToken = actualSenderAuditToken
        self.senderUID = senderUID
        self.senderSandboxed = senderSandboxed
        self.senderApplicationIdentifier = senderApplicationIdentifier
        self.eventSource = eventSource
        self.address = address
        self.originalAddress = originalAddress
        self.attributeKeywords = attributeKeywords
    }

    /// True when the overridable sender ('spid') and the actual sender ('acat') differ,
    /// i.e. some intermediary (e.g. LaunchServices) sent the event on someone's behalf.
    public var senderWasOverridden: Bool {
        guard let spid = senderPID, let actual = actualSenderAuditToken else { return false }
        return spid != actual.pid
    }

    /// Reads all sender-related attributes from an Apple Event.
    public static func extract(from event: NSAppleEventDescriptor) -> AppleEventMetadata {
        func attribute(_ key: String) -> NSAppleEventDescriptor? {
            event.attributeDescriptor(forKeyword: FourCC.code(key))
        }

        var metadata = AppleEventMetadata(
            eventClass: FourCC.string(event.eventClass),
            eventID: FourCC.string(event.eventID)
        )
        metadata.directObject = event.paramDescriptor(forKeyword: FourCC.code("----"))?.stringValue
        metadata.senderPID = attribute("spid").map { $0.int32Value }
        metadata.senderAuditToken = attribute("tokn").flatMap { AuditToken(data: $0.data) }
        metadata.actualSenderAuditToken = attribute("acat").flatMap { AuditToken(data: $0.data) }
        metadata.senderUID = attribute("uids").map { $0.int32Value }
        metadata.senderSandboxed = attribute("sssb").map { $0.booleanValue }
        metadata.senderApplicationIdentifier = attribute("aiea")?.stringValue
        metadata.eventSource = attribute("esrc").map { $0.int32Value }
        metadata.address = attribute("addr").map(describeAddress)
        metadata.originalAddress = attribute("from").map(describeAddress)

        if let list = attribute("attr"), list.numberOfItems > 0 {
            metadata.attributeKeywords = (1...list.numberOfItems).compactMap { index in
                guard let item = list.atIndex(index) else { return nil }
                return FourCC.string(item.typeCodeValue != 0 ? item.typeCodeValue : item.enumCodeValue)
            }
        }
        return metadata
    }

    static func describeAddress(_ descriptor: NSAppleEventDescriptor) -> String {
        let type = FourCC.string(descriptor.descriptorType)
        switch type {
        case "kpid":
            return "kpid:\(descriptor.int32Value)"
        case "bund", "utf8", "utxt", "TEXT":
            return "\(type):\(descriptor.stringValue ?? "?")"
        default:
            return "\(type):\(descriptor.data.map { String(format: "%02x", $0) }.joined())"
        }
    }
}
