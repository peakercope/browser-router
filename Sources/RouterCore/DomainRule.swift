import Foundation

/// "Links to `domain` and its subdomains go to `targetBrowserIdentifier`", from any app.
///
/// `domain` is stored as the user entered it; comparisons use its `DomainName` canonical form.
/// There is deliberately no priority field: the longest matching domain wins, and if several
/// enabled rules have the same canonical domain, the first in file order wins and the
/// configuration reports a warning.
public struct DomainRule: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var domain: String
    public var targetBrowserIdentifier: String
    public var isEnabled: Bool

    public init(
        id: UUID = UUID(),
        domain: String,
        targetBrowserIdentifier: String,
        isEnabled: Bool = true
    ) {
        self.id = id
        self.domain = domain
        self.targetBrowserIdentifier = targetBrowserIdentifier
        self.isEnabled = isEnabled
    }

    private enum CodingKeys: String, CodingKey {
        case id, domain, targetBrowserIdentifier, isEnabled
    }

    /// Lenient, like `RoutingRule`: a missing `id` gets a fresh UUID (persisted on the next save),
    /// a missing `isEnabled` means enabled, and a missing `domain` or target decodes as empty.
    /// Hand-edited files stay loadable.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        domain = try container.decodeIfPresent(String.self, forKey: .domain) ?? ""
        targetBrowserIdentifier = try container.decodeIfPresent(String.self, forKey: .targetBrowserIdentifier) ?? ""
        isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
    }
}
