import Foundation

/// An installed application that can open http/https URLs.
public struct Browser: Identifiable, Codable, Hashable, Sendable {
    /// Same as `bundleIdentifier`; browsers are deduplicated by bundle ID.
    public var id: String { bundleIdentifier }
    public let name: String
    public let bundleIdentifier: String
    public let applicationURL: URL

    public init(name: String, bundleIdentifier: String, applicationURL: URL) {
        self.name = name
        self.bundleIdentifier = bundleIdentifier
        self.applicationURL = applicationURL
    }
}
