// A fake "browser" for the end-to-end matrix. It never renders anything: every http/https URL
// (GURL) and every opened file (odoc) is appended, one per line, to the file named by the
// `RecorderLogPath` key in its Info.plist. scripts/build.sh builds two copies with different
// bundle IDs (A and B), registered at LSHandlerRank None so they never become a default.
import AppKit

@MainActor
final class RecorderDelegate: NSObject, NSApplicationDelegate {
    private let logURL: URL? = (Bundle.main.object(forInfoDictionaryKey: "RecorderLogPath") as? String)
        .map { URL(fileURLWithPath: $0) }

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSAppleEventManager.shared().setEventHandler(
            self, andSelector: #selector(handleGetURL(_:withReplyEvent:)),
            forEventClass: AEEventClass(0x4755_524C), andEventID: AEEventID(0x4755_524C))  // 'GURL'/'GURL'
    }

    @objc func handleGetURL(_ event: NSAppleEventDescriptor, withReplyEvent reply: NSAppleEventDescriptor) {
        guard let direct = event.paramDescriptor(forKeyword: keyDirectObject) else { return }
        if direct.descriptorType == typeAEList, direct.numberOfItems > 0 {
            for index in 1...direct.numberOfItems {
                if let value = direct.atIndex(index)?.stringValue { append(value) }
            }
        } else if let value = direct.stringValue {
            append(value)
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        urls.forEach { append($0.absoluteString) }
    }

    private func append(_ line: String) {
        guard let logURL else { return }
        let data = Data((line + "\n").utf8)
        if let handle = try? FileHandle(forWritingTo: logURL) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        } else {
            try? data.write(to: logURL)
        }
    }
}

let delegate = RecorderDelegate()
NSApplication.shared.delegate = delegate
NSApplication.shared.setActivationPolicy(.accessory)
NSApplication.shared.run()
