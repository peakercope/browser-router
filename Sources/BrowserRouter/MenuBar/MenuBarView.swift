import RouterCore
import SettingsSupport
import SwiftUI

/// The menu. Rules are edited in Settings; the menu links there.
/// Uses `ObservableObject` + `@ObservedObject` because CLT-only installs lack the SwiftUI macros.
struct MenuBarView: View {
    @ObservedObject var state: AppState
    let settings: SettingsModel
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        Text("Browser Router")

        Toggle("Routing Enabled", isOn: Binding(
            get: { state.configuration.routingEnabled },
            set: { state.setRoutingEnabled($0) }))
            .disabled(!state.isConfigurationWritable)

        if state.defaultBrowser.isRouter {
            Text("Default browser: Browser Router ✓")
        } else {
            Text("Default browser: \(state.defaultBrowser.name) — links won't be routed")
            Button("Make Browser Router the Default Browser…") { state.makeDefaultBrowser() }
        }

        Text("Fallback: \(fallbackLabel)")

        rulesMenu
        recentMenu

        ForEach(problemMessages, id: \.self) { message in
            Text("⚠ \(message)")
        }

        Divider()
        Button("Settings…") { showSettings() }
            .keyboardShortcut(",")
        Button("Open Configuration File") { state.openConfigurationFile() }
        Button("Reload Configuration") { state.reloadConfiguration() }
            .keyboardShortcut("r")
        Button("Refresh Browsers") { state.refreshBrowsers() }
        Divider()
        Button("Quit Browser Router") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }

    /// Activate first so the `LSUIElement` app's window comes to the front.
    /// `prepare` sets the tab/selection before the window opens (deep link).
    private func showSettings(_ prepare: () -> Void = {}) {
        prepare()
        NSApp.activate()
        openSettings()
    }

    private var fallbackLabel: String {
        let id = state.configuration.fallbackBrowserIdentifier
        return state.isInstalled(id) ? state.name(forBundleIdentifier: id) : "⚠ \(id) (not installed)"
    }

    private var problemMessages: [String] {
        var messages: [String] = []
        if let message = state.storeMessage { messages.append(message) }
        messages += state.warnings.map { "Configuration warning: \($0.message)" }
        if let error = state.actionError { messages.append(error) }
        return messages
    }

    /// The rules in the Rules table's order. Each item opens the Rules tab with that rule selected.
    private var rulesMenu: some View {
        Menu("Rules") {
            let rules = RuleOrder.sorted(state.configuration.routingRules) { state.displayName(forBundleIdentifier: $0) }
            if rules.isEmpty {
                Button("No rules — Add Rule…") { showSettings { settings.showAddRule() } }
            }
            ForEach(rules) { rule in
                Button(ruleLabel(rule)) { showSettings { settings.showRule(rule.id) } }
            }
            Divider()
            Button("Edit Rules…") { showSettings { settings.showRules() } }
        }
    }

    /// `✓ Slack · github.com → Google Chrome`, `✓ gist.github.com → Brave`, `✓ Slack → Firefox`: the
    /// app's name and the site as stored, whichever the rule has.
    private func ruleLabel(_ rule: Rule) -> String {
        let mark = !state.isInstalled(rule.targetBrowserIdentifier) ? "⚠" : (rule.isEnabled ? "✓" : "–")
        let source = rule.sourceBundleIdentifier.map { $0.isEmpty ? "(no source)" : state.name(forBundleIdentifier: $0) }
        let site = rule.domain.map { $0.isEmpty ? "(no domain)" : $0 }
        let from = [source, site].compactMap { $0 }.joined(separator: " · ")
        let target = rule.targetBrowserIdentifier.isEmpty ? "(no target)" : state.name(forBundleIdentifier: rule.targetBrowserIdentifier)
        let disabled = rule.isEnabled ? "" : "  (disabled)"
        return "\(mark) \(from.isEmpty ? "Any app · Any website" : from) → \(target)\(disabled)"
    }

    private var recentMenu: some View {
        Menu("Recent") {
            if state.eventLog.events.isEmpty {
                Text("No links routed yet")
            }
            // The log keeps 50 events for Diagnostics; the menu shows the newest 20, as before.
            ForEach(state.eventLog.events.prefix(20)) { event in
                recentEntry(event)
            }
        }
    }

    /// An entry with New/Edit Rule items is a submenu under the same label; any other stays a text line.
    @ViewBuilder
    private func recentEntry(_ event: RoutingEvent) -> some View {
        let shortcuts = RecentRuleShortcuts.items(
            for: event, configuration: state.configuration, routerBundleIdentifier: AppIdentity.bundleIdentifier)
        if shortcuts.isEmpty {
            Text(Self.label(for: event))
        } else {
            Menu(Self.label(for: event)) {
                ForEach(shortcuts) { shortcut in
                    Button(shortcut.title) { showSettings { settings.openRecentShortcut(shortcut.action) } }
                }
            }
        }
    }

    static func label(for event: RoutingEvent) -> String {
        let time = event.date.formatted(date: .omitted, time: .shortened)
        let source = event.sourceName ?? "unknown"
        let hosts = event.hosts.joined(separator: ", ")
        switch event.outcome {
        case .opened:
            return "\(time)  \(source) → \(event.browserName ?? "?")  (\(event.reason))  \(hosts)"
        case .rejected:
            return "\(time)  \(event.outcome.summary)"
        default:
            return "\(time)  \(source) → \(event.browserName ?? "?")  [\(event.outcome.summary)]  \(hosts)"
        }
    }
}
