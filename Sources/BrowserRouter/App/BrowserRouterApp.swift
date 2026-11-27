import SwiftUI

@main
struct BrowserRouterApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra {
            MenuBarView(state: appDelegate.state, settings: appDelegate.settingsModel)
        } label: {
            Image(nsImage: MenuBarIcon.image)
                .accessibilityLabel("Browser Router")
        }
        .menuBarExtraStyle(.menu)

        Settings {
            SettingsView(
                model: appDelegate.settingsModel,
                diagnostics: appDelegate.diagnosticsModel,
                openConfigurationFile: { appDelegate.state.openConfigurationFile() },
                reloadConfiguration: { appDelegate.state.reloadConfiguration() })
        }
        // Fixed width; the Rules tab's min/max height lets the window grow vertically.
        .windowResizability(.contentSize)
    }
}
