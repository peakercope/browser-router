import AppKit
import RouterCore

/// An app the user can pick as a rule's source.
public struct InstalledApplication: Identifiable, Hashable, Sendable {
    public var id: String { bundleIdentifier.lowercased() }
    public let bundleIdentifier: String
    public let name: String
    public let url: URL
    public var isRunning: Bool

    public init(bundleIdentifier: String, name: String, url: URL, isRunning: Bool) {
        self.bundleIdentifier = bundleIdentifier
        self.name = name
        self.url = url
        self.isRunning = isRunning
    }
}

public protocol ApplicationScanning: Sendable {
    func scan() async -> [InstalledApplication]
}

/// Lists installed apps for the source picker. Everything is injected, so tests
/// never touch the disk. The result stays in memory only.
public struct ApplicationScanner: ApplicationScanning {
    public typealias FileLister = @Sendable (URL) -> [URL]
    public typealias RunningApplications = @Sendable () -> [InstalledApplication]

    private let catalog: any ApplicationCatalog
    private let directories: [URL]
    private let fileLister: FileLister
    private let runningApplications: RunningApplications
    private let ownBundleIdentifier: String

    public init(
        catalog: any ApplicationCatalog = LiveApplicationCatalog(),
        directories: [URL] = ApplicationScanner.defaultDirectories(),
        fileLister: @escaping FileLister = ApplicationScanner.liveFileLister,
        runningApplications: @escaping RunningApplications = ApplicationScanner.liveRunningApplications,
        ownBundleIdentifier: String
    ) {
        self.catalog = catalog
        self.directories = directories
        self.fileLister = fileLister
        self.runningApplications = runningApplications
        self.ownBundleIdentifier = ownBundleIdentifier
    }

    /// The application directories, in priority order (the first copy of a bundle ID wins).
    public static func defaultDirectories(
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> [URL] {
        [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            URL(fileURLWithPath: "/Applications/Utilities", isDirectory: true),
            home.appendingPathComponent("Applications", isDirectory: true),
            URL(fileURLWithPath: "/System/Applications", isDirectory: true),
            URL(fileURLWithPath: "/System/Applications/Utilities", isDirectory: true),
        ]
    }

    /// Entries one level deep; a missing directory lists nothing.
    public static let liveFileLister: FileLister = { directory in
        (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
    }

    /// Running apps with the `.regular` activation policy.
    public static let liveRunningApplications: RunningApplications = {
        NSWorkspace.shared.runningApplications.compactMap { app in
            guard app.activationPolicy == .regular, let id = app.bundleIdentifier, let url = app.bundleURL else {
                return nil
            }
            return InstalledApplication(
                bundleIdentifier: id, name: app.localizedName ?? url.deletingPathExtension().lastPathComponent,
                url: url, isRunning: true)
        }
    }

    /// Runs off the main actor.
    public func scan() async -> [InstalledApplication] {
        let scanner = self
        return await Task.detached(priority: .userInitiated) { scanner.scanSynchronously() }.value
    }

    func scanSynchronously() -> [InstalledApplication] {
        var byID: [String: InstalledApplication] = [:]

        for directory in directories {
            for url in fileLister(directory) where url.pathExtension.caseInsensitiveCompare("app") == .orderedSame {
                guard let info = catalog.bundleInfo(at: url), let id = info.bundleIdentifier,
                      !isRouter(id), byID[id.lowercased()] == nil else { continue }
                byID[id.lowercased()] = InstalledApplication(bundleIdentifier: id, name: info.name, url: url, isRunning: false)
            }
        }

        for app in runningApplications() where !isRouter(app.bundleIdentifier) {
            if byID[app.id] != nil {
                byID[app.id]?.isRunning = true
            } else {
                var running = app
                running.isRunning = true
                byID[app.id] = running
            }
        }

        return byID.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private func isRouter(_ id: String) -> Bool {
        id.caseInsensitiveCompare(ownBundleIdentifier) == .orderedSame
    }
}
