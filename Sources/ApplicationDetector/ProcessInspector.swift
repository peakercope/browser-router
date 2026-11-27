import AppKit
import Darwin

/// Point-in-time facts about a process.
public struct ProcessSnapshot: Sendable, Hashable {
    public let pid: Int32
    public let parentPID: Int32?
    public let executablePath: String?
    /// Present only when LaunchServices knows the process as an application.
    public let runningApplicationBundleID: String?
    /// When the process started (`proc_bsdinfo.pbi_start_tvsec/usec`). Used by the PID-reuse guard.
    public let startTime: Date?

    public init(
        pid: Int32, parentPID: Int32?, executablePath: String?, runningApplicationBundleID: String?,
        startTime: Date? = nil
    ) {
        self.pid = pid
        self.parentPID = parentPID
        self.executablePath = executablePath
        self.runningApplicationBundleID = runningApplicationBundleID
        self.startTime = startTime
    }
}

public struct BundleInfo: Sendable, Hashable {
    public let bundleIdentifier: String
    public let name: String

    public init(bundleIdentifier: String, name: String) {
        self.bundleIdentifier = bundleIdentifier
        self.name = name
    }
}

/// Abstraction over OS process inspection so resolution logic is unit-testable.
public protocol ProcessInspecting: Sendable {
    func snapshot(of pid: Int32) -> ProcessSnapshot?
    func bundleInfo(atPath path: String) -> BundleInfo?
}

/// Live implementation using public Darwin and AppKit APIs only:
/// `proc_pidpath`, `proc_pidinfo(PROC_PIDTBSDINFO)`, `NSRunningApplication`, `Bundle`.
public struct LiveProcessInspector: ProcessInspecting {
    public init() {}

    public func snapshot(of pid: Int32) -> ProcessSnapshot? {
        guard pid > 0 else { return nil }

        var pathBuffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let pathLength = proc_pidpath(pid, &pathBuffer, UInt32(pathBuffer.count))
        let path: String? = pathLength > 0
            ? String(decoding: pathBuffer.prefix(Int(pathLength)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
            : nil

        var info = proc_bsdinfo()
        let infoSize = Int32(MemoryLayout<proc_bsdinfo>.size)
        let read = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, infoSize)
        let hasInfo = read == infoSize
        let parent: Int32? = hasInfo ? Int32(bitPattern: info.pbi_ppid) : nil
        let startTime: Date? = hasInfo && info.pbi_start_tvsec > 0
            ? Date(timeIntervalSince1970: TimeInterval(info.pbi_start_tvsec) + TimeInterval(info.pbi_start_tvusec) / 1_000_000)
            : nil

        let app = NSRunningApplication(processIdentifier: pid)
        // A PID we can learn nothing about has exited (or is not visible to us).
        if path == nil, parent == nil, app == nil { return nil }
        return ProcessSnapshot(
            pid: pid,
            parentPID: parent,
            executablePath: path ?? app?.executableURL?.path,
            runningApplicationBundleID: app?.bundleIdentifier,
            startTime: startTime
        )
    }

    public func bundleInfo(atPath path: String) -> BundleInfo? {
        guard let bundle = Bundle(path: path), let id = bundle.bundleIdentifier else { return nil }
        let name = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
        return BundleInfo(bundleIdentifier: id, name: name)
    }
}
