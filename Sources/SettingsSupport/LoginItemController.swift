import Foundation
import ServiceManagement

public enum LoginItemError: LocalizedError, Equatable {
    case unavailable(String)

    public var errorDescription: String? {
        switch self {
        case let .unavailable(reason): reason
        }
    }
}

/// Wraps `SMAppService.mainApp`. Nothing is stored in `config.json`.
public struct LoginItemController: LoginItemControlling {
    static let notInstalledMessage = "Install with scripts/install.sh to enable"

    private let bundleURL: URL
    private let home: URL

    public init(bundleURL: URL = Bundle.main.bundleURL, home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.bundleURL = bundleURL
        self.home = home
    }

    public func status() -> LoginItemStatus {
        guard Self.isInstalledLocation(bundleURL, home: home) else { return .unavailable(Self.notInstalledMessage) }
        return Self.map(SMAppService.mainApp.status)
    }

    public func setEnabled(_ enabled: Bool) throws {
        if case let .unavailable(reason) = status() { throw LoginItemError.unavailable(reason) }
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }

    public func openSystemSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }

    /// Only the installed copy (`~/Applications` or `/Applications`) may register.
    static func isInstalledLocation(_ bundleURL: URL, home: URL) -> Bool {
        let path = bundleURL.standardizedFileURL.path
        let roots = [home.appendingPathComponent("Applications").standardizedFileURL.path, "/Applications"]
        return roots.contains { path.hasPrefix($0 + "/") }
    }

    /// `.notFound` is what macOS reports for an app it has never registered, so it is off, not
    /// unavailable: `register()` works from that state, and reports its own errors if it doesn't.
    static func map(_ status: SMAppService.Status) -> LoginItemStatus {
        switch status {
        case .enabled: .enabled
        case .notRegistered, .notFound: .disabled
        case .requiresApproval: .requiresApproval
        @unknown default: .unavailable("Unknown login item status")
        }
    }
}
