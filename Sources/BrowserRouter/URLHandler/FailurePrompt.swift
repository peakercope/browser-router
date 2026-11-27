import AppKit
import URLRouting

/// The alert for when the configured browser is missing or failed to launch. The user chooses;
/// the link is never silently rerouted or lost. Shows the source app and hosts only.
@MainActor
final class FailurePrompt: FailurePrompting {
    func chooseAction(for failure: RoutingFailure) async -> FailurePromptChoice {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Couldn't open link in \(failure.intendedBrowserName)"
        alert.informativeText = Self.body(for: failure)

        var choices: [FailurePromptChoice] = []
        if let alternative = failure.alternativeBrowserName {
            alert.addButton(withTitle: "Open in \(alternative)")
            choices.append(.openAlternative)
        }
        alert.addButton(withTitle: "Copy Link")
        choices.append(.copyLink)
        let cancel = alert.addButton(withTitle: "Cancel")
        cancel.keyEquivalent = "\u{1b}"
        choices.append(.cancel)

        // An LSUIElement app must activate itself or the alert appears behind other windows.
        NSApp.activate(ignoringOtherApps: true)
        let response = alert.runModal()
        let index = response.rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
        return choices.indices.contains(index) ? choices[index] : .cancel
    }

    func showFinalError(for failure: RoutingFailure, message: String) async {
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = "Couldn't open link in \(failure.alternativeBrowserName ?? "the alternative browser")"
        alert.informativeText = "\(message)\n\nThe link was not opened. Use Copy Link next time to keep it."
        alert.addButton(withTitle: "OK")
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    static func body(for failure: RoutingFailure) -> String {
        let source = failure.sourceName ?? "an unknown app"
        let hosts = failure.hosts.isEmpty ? "a link" : failure.hosts.joined(separator: ", ")
        let reason = switch failure.kind {
        case .unavailable: "\(failure.intendedBrowserName) is not installed or can't be used."
        case let .launchFailed(message): message
        }
        return "Link from \(source) to \(hosts).\n\n\(reason)"
    }
}

/// Copies links to the general pasteboard, newline-separated.
@MainActor
struct SystemPasteboard: LinkCopying {
    func copy(_ urls: [URL]) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(urls.map(\.absoluteString).joined(separator: "\n"), forType: .string)
    }
}
