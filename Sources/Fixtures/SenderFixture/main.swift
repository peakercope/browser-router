// Test sender for the end-to-end matrix. Built as a bare CLI and
// wrapped in .app bundles (top-level app, and a helper nested inside another app) by scripts/build.sh.
//
// Usage: SenderFixture explicit|default <url> [<url>...] [--target <bundle-id>] [--no-wait] [--linger <seconds>]
//                      [--repeat <count>]
//   explicit  NSWorkspace.open(urls, withApplicationAt: <target>)  (same LaunchServices path as Electron apps)
//   default   NSWorkspace.open(url) for each URL  (goes to whatever the default browser is)
//   --target  bundle ID for explicit mode (default: com.peakercope.BrowserRouter)
//   --no-wait exit immediately after handing the request to LaunchServices
//   --linger  stay alive N seconds after completion (simulates a long-running app like Slack)
//   --repeat  send the URLs <count> times, one after another (each send waits for the previous one's
//             completion unless --no-wait). `{n}` in a URL is replaced by the 1-based send number, so
//             repeated URLs can be distinct (perf.sh and the e2e soak).
import AppKit

var args = Array(CommandLine.arguments.dropFirst())
@MainActor func option(_ name: String) -> String? {
    guard let index = args.firstIndex(of: name), args.indices.contains(index + 1) else { return nil }
    let value = args[index + 1]
    args.removeSubrange(index...(index + 1))
    return value
}
@MainActor func flag(_ name: String) -> Bool {
    guard let index = args.firstIndex(of: name) else { return false }
    args.remove(at: index)
    return true
}

let target = option("--target") ?? "com.peakercope.BrowserRouter"
let linger = option("--linger").flatMap(TimeInterval.init) ?? 0
let noWait = flag("--no-wait")
let repeatCount = max(1, option("--repeat").flatMap(Int.init) ?? 1)
guard args.count >= 2 else {
    FileHandle.standardError.write(Data(
        "usage: SenderFixture explicit|default <url>... [--target id] [--no-wait] [--linger N] [--repeat N]\n".utf8))
    exit(64)
}
let mode = args[0]
let rawURLs = Array(args.dropFirst())
/// The URLs of the `send`-th send (1-based); `{n}` becomes the send number.
@Sendable func urls(send: Int) -> [URL] {
    rawURLs.compactMap { template -> URL? in
        let raw = template.replacingOccurrences(of: "{n}", with: String(send))
        return raw.hasPrefix("/") ? URL(fileURLWithPath: raw) : URL(string: raw)
    }
}
let firstURLs = urls(send: 1)

@Sendable func finish(_ code: Int32) -> Never {
    if linger > 0 { Thread.sleep(forTimeInterval: linger) }
    exit(code)
}
print("sender pid=\(ProcessInfo.processInfo.processIdentifier) ppid=\(getppid()) bundle=\(Bundle.main.bundleIdentifier ?? "-") mode=\(mode) urls=\(firstURLs.count) repeat=\(repeatCount)")

/// Explicit mode: one `open` per send; the next send starts after the previous completion.
@Sendable func sendExplicit(_ send: Int, to app: URL) {
    let configuration = NSWorkspace.OpenConfiguration()
    configuration.activates = false
    NSWorkspace.shared.open(urls(send: send), withApplicationAt: app, configuration: configuration) { opened, error in
        print("completion \(send): pid=\(opened?.processIdentifier ?? -1) error=\(error?.localizedDescription ?? "none")")
        if noWait { return }
        if error != nil || send >= repeatCount { finish(error == nil ? 0 : 1) }
        sendExplicit(send + 1, to: app)
    }
}

switch mode {
case "default":
    let ok = (1...repeatCount).allSatisfy { send in urls(send: send).allSatisfy { NSWorkspace.shared.open($0) } }
    finish(ok ? 0 : 1)
case "explicit":
    guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: target) else {
        print("\(target) is not registered with LaunchServices")
        exit(2)
    }
    if noWait {
        for send in 1...repeatCount { sendExplicit(send, to: app) }
        exit(0)
    }
    sendExplicit(1, to: app)
    RunLoop.main.run(until: Date().addingTimeInterval(15 * Double(repeatCount)))
    print("timeout")
    exit(3)
default:
    print("unknown mode \(mode)")
    exit(64)
}
