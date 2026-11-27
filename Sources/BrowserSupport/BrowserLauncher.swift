import AppKit

public enum BrowserLaunchError: Error, Equatable, Sendable, CustomStringConvertible {
    case browserNotInstalled(bundleIdentifier: String)
    case launchFailed(bundleIdentifier: String, message: String)
    /// The target is Browser Router itself; opening would send the URL straight back to us.
    case wouldLoop

    public var description: String {
        switch self {
        case let .browserNotInstalled(id): "Browser not installed: \(id)"
        case let .launchFailed(id, message): "Failed to open in \(id): \(message)"
        case .wouldLoop: "Refusing to open a link in Browser Router itself"
        }
    }
}

/// Opens URLs in one specific browser. Abstracted so the coordinator can be tested with a fake.
@MainActor
public protocol BrowserOpening {
    /// All URLs of one routing decision are opened in a single call.
    func open(_ urls: [URL], inBrowser bundleIdentifier: String) async throws(BrowserLaunchError)
}

/// Opens URLs in an explicitly chosen browser, bypassing the system default handler (which
/// would route the URL straight back to this app).
@MainActor
public struct BrowserLauncher: BrowserOpening {
    private let catalog: any ApplicationCatalog
    private let ownBundleIdentifier: String

    public init(catalog: any ApplicationCatalog = LiveApplicationCatalog(), ownBundleIdentifier: String) {
        self.catalog = catalog
        self.ownBundleIdentifier = ownBundleIdentifier
    }

    public func open(_ urls: [URL], inBrowser bundleIdentifier: String) async throws(BrowserLaunchError) {
        guard bundleIdentifier.caseInsensitiveCompare(ownBundleIdentifier) != .orderedSame else {
            throw .wouldLoop
        }
        guard let appURL = catalog.preferredApplicationURL(forBundleIdentifier: bundleIdentifier) else {
            throw .browserNotInstalled(bundleIdentifier: bundleIdentifier)
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        do {
            _ = try await NSWorkspace.shared.open(urls, withApplicationAt: appURL, configuration: configuration)
        } catch {
            throw .launchFailed(bundleIdentifier: bundleIdentifier, message: error.localizedDescription)
        }
    }
}
