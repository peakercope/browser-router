import AppKit
import RouterCore

/// What a bundle on disk says about itself.
public struct ApplicationBundleInfo: Hashable, Sendable {
    public let bundleIdentifier: String?
    public let name: String

    public init(bundleIdentifier: String?, name: String) {
        self.bundleIdentifier = bundleIdentifier
        self.name = name
    }
}

/// All LaunchServices / bundle access goes through this, so the registry is testable with a fake.
public protocol ApplicationCatalog: Sendable {
    func applicationURLs(toOpen url: URL) -> [URL]
    /// LaunchServices' preferred copy of an app, or `nil` if none is installed.
    func preferredApplicationURL(forBundleIdentifier bundleIdentifier: String) -> URL?
    func bundleInfo(at applicationURL: URL) -> ApplicationBundleInfo?
}

/// Live catalog over `NSWorkspace` and `Bundle`.
public struct LiveApplicationCatalog: ApplicationCatalog {
    public init() {}

    public func applicationURLs(toOpen url: URL) -> [URL] {
        NSWorkspace.shared.urlsForApplications(toOpen: url)
    }

    public func preferredApplicationURL(forBundleIdentifier bundleIdentifier: String) -> URL? {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier) else { return nil }
        // LaunchServices can remember apps that were deleted since; trust the file system.
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    public func bundleInfo(at applicationURL: URL) -> ApplicationBundleInfo? {
        let plistURL = applicationURL.appendingPathComponent("Contents/Info.plist")
        // Read Info.plist directly: `Bundle` caches instances by path, which hides updates.
        guard let data = try? Data(contentsOf: plistURL),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { return nil }
        func nonEmpty(_ key: String) -> String? {
            (plist[key] as? String).flatMap { $0.isEmpty ? nil : $0 }
        }
        let name = nonEmpty("CFBundleDisplayName") ?? nonEmpty("CFBundleName")
            ?? applicationURL.deletingPathExtension().lastPathComponent
        return ApplicationBundleInfo(bundleIdentifier: nonEmpty("CFBundleIdentifier"), name: name)
    }
}

/// Discovers installed browsers and answers live availability questions.
///
/// Discovery runs only at launch and on *Refresh Browsers*; availability is always checked live,
/// so a stale browser list can never cause a wrong routing decision.
public struct BrowserRegistry: BrowserAvailability {
    public let catalog: any ApplicationCatalog
    public let ownBundleIdentifier: String

    public init(catalog: any ApplicationCatalog = LiveApplicationCatalog(), ownBundleIdentifier: String) {
        self.catalog = catalog
        self.ownBundleIdentifier = ownBundleIdentifier
    }

    /// Union of http and https handlers, deduped by bundle ID (LaunchServices' preferred copy
    /// wins), excluding this app and bundles without an ID, sorted by name.
    public func discoverBrowsers() -> [Browser] {
        let probes = ["https://example.invalid", "http://example.invalid"].compactMap(URL.init(string:))
        var seen: [String: Browser] = [:]
        var order: [String] = []

        for appURL in probes.flatMap(catalog.applicationURLs(toOpen:)) {
            guard let info = catalog.bundleInfo(at: appURL), let id = info.bundleIdentifier,
                  id.caseInsensitiveCompare(ownBundleIdentifier) != .orderedSame else { continue }
            let browser = Browser(name: info.name, bundleIdentifier: id, applicationURL: appURL)
            if let existing = seen[id] {
                let preferred = catalog.preferredApplicationURL(forBundleIdentifier: id)?.standardizedFileURL
                if existing.applicationURL.standardizedFileURL != preferred,
                   appURL.standardizedFileURL == preferred {
                    seen[id] = browser
                }
            } else {
                seen[id] = browser
                order.append(id)
            }
        }
        return order.compactMap { seen[$0] }.sorted {
            $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    /// Any installed application counts, not only discovered browsers.
    public func isInstalled(bundleIdentifier: String) -> Bool {
        guard Self.isPlausibleIdentifier(bundleIdentifier) else { return false }
        return catalog.preferredApplicationURL(forBundleIdentifier: bundleIdentifier) != nil
    }

    /// Human-readable name for an installed app, or `nil` if it isn't installed.
    public func displayName(forBundleIdentifier bundleIdentifier: String) -> String? {
        guard Self.isPlausibleIdentifier(bundleIdentifier),
              let url = catalog.preferredApplicationURL(forBundleIdentifier: bundleIdentifier) else { return nil }
        return catalog.bundleInfo(at: url)?.name ?? url.deletingPathExtension().lastPathComponent
    }

    static func isPlausibleIdentifier(_ identifier: String) -> Bool {
        !identifier.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}
