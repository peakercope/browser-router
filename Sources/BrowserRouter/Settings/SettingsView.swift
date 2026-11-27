import AppKit
import SettingsSupport
import SwiftUI
import UniformTypeIdentifiers

/// The Settings window: General and Rules tabs, with a banner while the file is read-only.
/// Views only bind to `SettingsModel` and call its intents.
struct SettingsView: View {
    @ObservedObject var model: SettingsModel
    let diagnostics: DiagnosticsModel
    let openConfigurationFile: () -> Void
    let reloadConfiguration: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            if let banner = model.banner {
                ReadOnlyBanner(message: banner, openFile: openConfigurationFile, reload: reloadConfiguration)
            }
            TabView(selection: $model.selectedTab) {
                GeneralSettingsView(model: model)
                    .tabItem { Label("General", systemImage: "gearshape") }
                    .tag(SettingsTab.general)
                RulesView(model: model)
                    .tabItem { Label("Rules", systemImage: "list.bullet") }
                    .tag(SettingsTab.rules)
                DiagnosticsView(model: diagnostics)
                    .tabItem { Label("Diagnostics", systemImage: "stethoscope") }
                    .tag(SettingsTab.diagnostics)
            }
        }
        .frame(width: 560)
        .onAppear {
            model.refreshOnAppear()
            diagnostics.refreshOnAppear()
        }
        // The user can change login items or the default browser in System Settings.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.refreshOnAppear()
            diagnostics.refreshOnAppear()
        }
    }
}

private struct ReadOnlyBanner: View {
    let message: String
    let openFile: () -> Void
    let reload: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.yellow)
                .accessibilityHidden(true)
            Text(message)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button("Open File", action: openFile)
            Button("Reload", action: reload)
        }
        .padding(10)
        .background(.yellow.opacity(0.15))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Settings are read-only: \(message)")
    }
}

/// `NSOpenPanel` for any `.app` (Choose… and Other…).
@MainActor
enum ApplicationChooser {
    static func chooseApplication(prompt: String) -> URL? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.prompt = prompt
        return panel.runModal() == .OK ? panel.url : nil
    }
}
