import Foundation
import RouterCore

/// One row in a target or fallback browser picker.
public struct BrowserChoice: Identifiable, Hashable, Sendable {
    public var id: String { bundleIdentifier.lowercased() }
    public let bundleIdentifier: String
    public let title: String
    /// Set when the row only exists so the saved value isn't lost (not installed, or the router itself).
    public let warning: String?

    public init(bundleIdentifier: String, title: String, warning: String? = nil) {
        self.bundleIdentifier = bundleIdentifier
        self.title = title
        self.warning = warning
    }
}

public enum BrowserChoices {
    /// Discovered browsers (never the router), plus a row for `current` if it isn't one of
    /// them: its name if it is another installed app (chosen with Other…), otherwise
    /// "⚠ ‹bundle ID› (not installed)" so the value stays visible.
    public static func options(
        browsers: [Browser], current: String, catalog: any ApplicationCatalog, routerBundleIdentifier: String
    ) -> [BrowserChoice] {
        func same(_ a: String, _ b: String) -> Bool { a.caseInsensitiveCompare(b) == .orderedSame }

        var options = browsers
            .filter { !same($0.bundleIdentifier, routerBundleIdentifier) }
            .map { BrowserChoice(bundleIdentifier: $0.bundleIdentifier, title: $0.name) }

        let current = current.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !current.isEmpty, !options.contains(where: { same($0.bundleIdentifier, current) }) else { return options }

        if same(current, routerBundleIdentifier) {
            options.append(BrowserChoice(
                bundleIdentifier: current, title: "⚠ \(current) (Browser Router itself)",
                warning: "Browser Router itself (would loop)"))
        } else if let url = catalog.preferredApplicationURL(forBundleIdentifier: current) {
            let name = catalog.bundleInfo(at: url)?.name ?? url.deletingPathExtension().lastPathComponent
            options.append(BrowserChoice(bundleIdentifier: current, title: name))
        } else {
            options.append(BrowserChoice(
                bundleIdentifier: current, title: "⚠ \(current) (not installed)", warning: "Not installed"))
        }
        return options
    }
}
