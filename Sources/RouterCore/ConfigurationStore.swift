import Foundation

public enum ConfigurationStoreError: Error, Equatable, Sendable {
    /// The file is malformed or from a newer version; writing would destroy the user's data.
    case readOnly
    case writeFailed(String)
}

/// Why `ConfigurationStore.update(_:)` did not save: the store refused or failed, or the mutation threw.
public enum ConfigurationUpdateError<MutationError: Error>: Error {
    case store(ConfigurationStoreError)
    case mutation(MutationError)
}

extension ConfigurationUpdateError: Equatable where MutationError: Equatable {}

/// Loads and atomically saves `config.json`. Foundation only.
///
/// Data-safety rules: a file that can't be parsed is never overwritten; a file from a newer
/// version is read-only. A file without `schemaVersion` is a baseline file if it has a `rules`
/// key, and is decoded leniently as the current version otherwise. A file at or below the
/// baseline (v1) is a baseline file. A file below the current
/// version is upgraded by the migrator, after its original bytes are backed up as
/// `config.v<N>.backup.json` (a file below the baseline is backed up as a baseline file).
/// Not thread-safe: the app uses it from the main actor only.
public final class ConfigurationStore {
    public enum Status: Equatable, Sendable {
        case notLoaded
        case loaded
        case createdDefaults
        /// Upgraded from an older schema; the original was backed up first. Writable.
        case migrated(from: Int)
        /// Read-only: decoded what we could from a newer schema.
        case newerVersion(Int)
        /// Read-only: the last good configuration (or defaults) stays in effect.
        case malformed(String)
        /// The file could not be read or written (permissions, disk). Read-only.
        case ioError(String)

        /// Menu text for states the user should know about; `nil` when everything is fine.
        public var message: String? {
            switch self {
            case .notLoaded, .loaded, .createdDefaults: nil
            case let .migrated(from):
                "Configuration upgraded from v\(from). The old file was saved as config.v\(from).backup.json."
            case let .newerVersion(version): "Config is from a newer version (v\(version)). Read-only."
            case let .malformed(detail): "Configuration file is invalid: \(detail)"
            case let .ioError(detail): "Configuration file error: \(detail)"
            }
        }
    }

    public let fileURL: URL
    public private(set) var configuration: AppConfiguration = .defaults
    public private(set) var status: Status = .notLoaded
    /// The JSON object from the last successful load or save, so saves keep unknown keys.
    /// `nil` for in-memory defaults.
    public private(set) var rawObject: [String: Any]?
    public var isWritable: Bool {
        switch status {
        case .loaded, .createdDefaults, .migrated: true
        case .notLoaded, .newerVersion, .malformed, .ioError: false
        }
    }

    private let fileManager: FileManager
    private let migrator: ConfigurationMigrator
    /// Bytes most recently read or written, used to ignore our own writes in `reloadIfChanged`.
    private var lastSeenData: Data?

    public init(fileURL: URL, fileManager: FileManager = .default, migrator: ConfigurationMigrator = .production) {
        self.fileURL = fileURL
        self.fileManager = fileManager
        self.migrator = migrator
    }

    /// `~/Library/Application Support/BrowserRouter/config.json`.
    public static func defaultFileURL(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        home.appendingPathComponent("Library/Application Support/BrowserRouter/config.json")
    }

    private var directoryURL: URL { fileURL.deletingLastPathComponent() }

    /// Loads (or reloads) the file. On failure the current configuration — the last good one,
    /// or the defaults if nothing was ever loaded — stays in effect.
    @discardableResult
    public func load() -> Status {
        let data: Data
        do {
            data = try Data(contentsOf: fileURL)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return recreateMissingFile()
        } catch {
            lastSeenData = nil
            return setStatus(.ioError(error.localizedDescription))
        }
        lastSeenData = data
        return apply(data)
    }

    /// Reloads only if the bytes on disk differ from what we last read or wrote.
    /// Returns `true` if a reload happened. Used by the file watcher.
    @discardableResult
    public func reloadIfChanged() -> Bool {
        let current = try? Data(contentsOf: fileURL)
        guard current != lastSeenData || current == nil else { return false }
        load()
        return true
    }

    /// Merges into the last raw object (keeping unknown keys) and writes atomically.
    /// Refused while the store is read-only.
    public func save(_ newConfiguration: AppConfiguration) throws(ConfigurationStoreError) {
        guard isWritable else { throw .readOnly }
        do {
            let merged = ConfigurationMerger.merge(newConfiguration, into: rawObject)
            let data = try ConfigurationMerger.serialize(merged)
            try ensureDirectory()
            try data.write(to: fileURL, options: .atomic)
            lastSeenData = data
            configuration = newConfiguration
            rawObject = merged
        } catch {
            throw .writeFailed(error.localizedDescription)
        }
    }

    /// Applies `mutation` to the latest file contents and saves: hand edits the
    /// watcher hasn't delivered yet are picked up first, so a UI change never undoes them.
    /// Nothing is written if the store is read-only or the mutation throws.
    public func update<E: Error>(
        _ mutation: (inout AppConfiguration) throws(E) -> Void
    ) throws(ConfigurationUpdateError<E>) {
        reloadIfChanged()
        guard isWritable else { throw .store(.readOnly) }
        var updated = configuration
        do {
            try mutation(&updated)
        } catch {
            throw .mutation(error)
        }
        do {
            try save(updated)
        } catch {
            throw .store(error)
        }
    }

    // MARK: - Loading

    private func apply(_ data: Data) -> Status {
        var object: [String: Any]
        do {
            guard let parsed = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                return setStatus(.malformed("The top level must be a JSON object"))
            }
            object = parsed
        } catch {
            return setStatus(.malformed(Self.describe(parseError: error)))
        }

        guard let version = schemaVersion(of: object) else {
            return setStatus(.malformed("schemaVersion must be an integer"))
        }

        // A file at or below the baseline is a baseline (v1) file.
        let fromVersion = max(version, ConfigurationMigrator.baselineVersion)
        let needsMigration = fromVersion < migrator.currentVersion
        if needsMigration {
            do {
                object = try migrator.migrate(object, from: fromVersion)
            } catch {
                switch error {
                case .noStep: return setStatus(.malformed("No upgrade path from v\(fromVersion)"))
                case let .stepFailed(_, reason): return setStatus(.malformed("Upgrade from v\(fromVersion) failed: \(reason)"))
                }
            }
        }

        guard var decoded = decode(object) else { return status }
        if version > migrator.currentVersion {
            configuration = decoded
            rawObject = Self.withRuleIdentifiers(object, from: decoded)
            return setStatus(.newerVersion(version))
        }

        // Missing, current, or migrated: use it as the current version.
        decoded.schemaVersion = migrator.currentVersion
        configuration = decoded
        rawObject = Self.withRuleIdentifiers(object, from: decoded)
        guard needsMigration else { return setStatus(.loaded) }
        return saveMigrated(originalData: data, from: fromVersion)
    }

    /// The original bytes are backed up first (never overwriting a backup), then the
    /// migrated configuration is saved atomically. If either write fails the file is untouched
    /// and the migrated configuration is used in memory, read-only.
    private func saveMigrated(originalData: Data, from version: Int) -> Status {
        do {
            try writeBackup(originalData, version: version)
        } catch {
            return setStatus(.ioError("Couldn't back up the configuration before upgrading: \(error.localizedDescription)"))
        }
        do {
            let merged = ConfigurationMerger.merge(configuration, into: rawObject)
            let data = try ConfigurationMerger.serialize(merged)
            try data.write(to: fileURL, options: .atomic)
            lastSeenData = data
            rawObject = merged
        } catch {
            return setStatus(.ioError(error.localizedDescription))
        }
        return setStatus(.migrated(from: version))
    }

    /// `config.v<N>.backup.json`, or `config.v<N>.backup-2.json`, `-3`, … if that exists.
    private func writeBackup(_ data: Data, version: Int) throws {
        for suffix in 1... {
            let name = suffix == 1 ? "config.v\(version).backup.json" : "config.v\(version).backup-\(suffix).json"
            do {
                try createWithoutOverwriting(data, at: directoryURL.appendingPathComponent(name))
                return
            } catch let error as CocoaError where error.code == .fileWriteFileExists {
                continue
            }
        }
    }

    /// `nil` when `schemaVersion` is present but not an integer. A missing key counts as the baseline
    /// (v1) when the file has a `rules` key, the list of 1.0.0, and as current otherwise.
    private func schemaVersion(of object: [String: Any]) -> Int? {
        guard let value = object["schemaVersion"] else {
            return object["rules"] != nil ? ConfigurationMigrator.baselineVersion : migrator.currentVersion
        }
        guard let number = value as? NSNumber, CFGetTypeID(number) == CFNumberGetTypeID(),
              let version = Int(exactly: number.doubleValue) else { return nil }
        return version
    }

    /// Raw rules without an `id` got a fresh UUID when decoded. Writing that UUID into the raw
    /// object at the same position lets the merger match it, so its extra keys survive.
    static func withRuleIdentifiers(_ object: [String: Any], from decoded: AppConfiguration) -> [String: Any] {
        var result = object
        result["routingRules"] = withIdentifiers(object["routingRules"], decoded.routingRules.map(\.id))
        return result
    }

    /// `list` with `ids` written into its objects that have no `id`, by position. Unchanged
    /// (`nil` stays `nil`) unless it is an array with one entry per decoded id.
    private static func withIdentifiers(_ list: Any?, _ ids: [UUID]) -> Any? {
        guard let rawList = list as? [Any], rawList.count == ids.count else { return list }
        return zip(rawList, ids).map { raw, id -> Any in
            guard var rawObject = raw as? [String: Any], rawObject["id"] == nil else { return raw }
            rawObject["id"] = id.uuidString
            return rawObject
        }
    }

    private func decode(_ object: [String: Any]) -> AppConfiguration? {
        do {
            let data = try JSONSerialization.data(withJSONObject: object)
            return try JSONDecoder().decode(AppConfiguration.self, from: data)
        } catch {
            setStatus(.malformed(Self.describe(decodingError: error)))
            return nil
        }
    }

    /// File missing: write the current configuration — the defaults on first run, or the
    /// last good configuration if the file disappeared later, so rules are never lost. Creation
    /// refuses to replace a file that appeared meanwhile (e.g. an editor's save).
    private func recreateMissingFile() -> Status {
        do {
            try ensureDirectory()
            let merged = ConfigurationMerger.merge(configuration, into: rawObject)
            let data = try ConfigurationMerger.serialize(merged)
            try createWithoutOverwriting(data, at: fileURL)
            lastSeenData = data
            rawObject = merged
            return setStatus(.createdDefaults)
        } catch {
            lastSeenData = nil
            return setStatus(.ioError(error.localizedDescription))
        }
    }

    @discardableResult
    private func setStatus(_ newStatus: Status) -> Status {
        status = newStatus
        return newStatus
    }

    // MARK: - Files

    private func ensureDirectory() throws {
        var isDirectory: ObjCBool = false
        if fileManager.fileExists(atPath: directoryURL.path, isDirectory: &isDirectory), isDirectory.boolValue {
            return
        }
        try fileManager.createDirectory(
            at: directoryURL, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }

    /// Writes to a temporary file, then hard-links it into place: atomic, and fails if the
    /// destination already exists.
    private func createWithoutOverwriting(_ data: Data, at destination: URL) throws {
        let temporary = destination.deletingLastPathComponent()
            .appendingPathComponent(".\(destination.lastPathComponent).\(UUID().uuidString).tmp")
        try data.write(to: temporary)
        defer { try? fileManager.removeItem(at: temporary) }
        try fileManager.linkItem(at: temporary, to: destination)
    }

    static func encode(_ configuration: AppConfiguration) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        var data = try encoder.encode(configuration)
        data.append(0x0A)  // trailing newline, friendlier for hand editing
        return data
    }

    // MARK: - Error text

    /// JSONSerialization reports e.g. "Unexpected character 'o' around line 3, column 7."
    private static func describe(parseError error: any Error) -> String {
        let nsError = error as NSError
        return (nsError.userInfo[NSDebugDescriptionErrorKey] as? String)
            ?? (nsError.userInfo[NSUnderlyingErrorKey] as? NSError)?.userInfo[NSDebugDescriptionErrorKey] as? String
            ?? "Not valid JSON"
    }

    private static func describe(decodingError error: any Error) -> String {
        guard let error = error as? DecodingError else { return error.localizedDescription }
        let context: DecodingError.Context
        switch error {
        case let .typeMismatch(_, ctx), let .valueNotFound(_, ctx), let .keyNotFound(_, ctx), let .dataCorrupted(ctx):
            context = ctx
        @unknown default:
            return error.localizedDescription
        }
        let path = context.codingPath.map { $0.intValue.map { "[\($0)]" } ?? $0.stringValue }.joined(separator: ".")
        return path.isEmpty ? context.debugDescription : "\(path): \(context.debugDescription)"
    }
}
