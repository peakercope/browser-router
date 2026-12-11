import RouterCore
import SettingsSupport
import SwiftUI

/// General tab: routing, fallback, system default, Launch at Login, ancestor matching.
struct GeneralSettingsView: View {
    @ObservedObject var model: SettingsModel

    /// Picker tag for "Other…"; never stored.
    private static let otherTag = "\u{0}other"

    var body: some View {
        Form {
            Section {
                Toggle("Route links using rules", isOn: Binding(
                    get: { model.configuration.routingEnabled },
                    set: { model.setRoutingEnabled($0) }))
                    .disabled(!model.isEditable)
                Text("When off, every link opens in the fallback browser.")
                    .font(.caption).foregroundStyle(.secondary)
            } header: { Text("Routing") }

            Section {
                Picker("Fallback browser", selection: Binding(
                    get: { model.configuration.fallbackBrowserIdentifier.lowercased() },
                    set: { chooseFallback($0) })) {
                    ForEach(model.fallbackOptions) { option in
                        Text(option.title).tag(option.id)
                    }
                    Divider()
                    Text("Other…").tag(Self.otherTag)
                }
                .disabled(!model.isEditable)
                Text("Used for links that match no domain rule and come from an unknown app or an app with no rule.")
                    .font(.caption).foregroundStyle(.secondary)
            } header: { Text("Fallback browser") }

            Section {
                if model.isRouterDefault {
                    LabeledContent("Default browser", value: "Browser Router ✓")
                } else {
                    LabeledContent("Default browser") {
                        HStack {
                            Text("\(model.currentDefaultName) — links aren't routed")
                            Button("Make Default…") { model.makeDefault() }
                        }
                    }
                }
            } header: { Text("Default browser") }

            Section {
                Toggle("Launch at Login", isOn: Binding(
                    get: { model.isLaunchAtLoginOn },
                    set: { model.setLaunchAtLogin($0) }))
                    .disabled(!model.canChangeLaunchAtLogin)
                if let note = model.loginItemNote {
                    Text(note).font(.caption).foregroundStyle(.secondary)
                }
                if model.loginItem == .requiresApproval {
                    Button("Open Login Items…") { model.openLoginItemsSettings() }
                }
                if let error = model.loginItemError {
                    Text(error).font(.caption).foregroundStyle(.red)
                }
            } header: { Text("Startup") }

            Section {
                Toggle("Show notifications on routing errors", isOn: Binding(
                    get: { model.configuration.showNotificationsOnRoutingErrors },
                    set: { model.setShowNotificationsOnRoutingErrors($0) }))
                    .disabled(!model.isEditable)
                if let permission = model.notificationPermissionText {
                    LabeledContent("Permission") {
                        HStack {
                            Text(permission)
                            switch model.notificationPermission {
                            case .notDetermined:
                                Button("Allow Notifications…") { Task { await model.allowNotifications() } }
                            case .denied:
                                Button("Open Notification Settings…") { model.openNotificationSettings() }
                            default:
                                EmptyView()
                            }
                        }
                    }
                }
                Text("When off or not allowed, an alert asks what to do instead.")
                    .font(.caption).foregroundStyle(.secondary)
            } header: { Text("Notifications") }

            Section {
                Toggle("Also match apps started from a rule's app (less reliable)", isOn: Binding(
                    get: { model.configuration.matchAncestorApplications },
                    set: { model.setMatchAncestors($0) }))
                    .disabled(!model.isEditable)
                Text("For example, `open` run in VS Code's terminal.")
                    .font(.caption).foregroundStyle(.secondary)
            } header: { Text("Advanced") }

            if let error = model.lastError {
                Section {
                    Text(error).foregroundStyle(.red)
                }
            }
        }
        .formStyle(.grouped)
    }

    private func chooseFallback(_ tag: String) {
        guard tag == Self.otherTag else {
            if let option = model.fallbackOptions.first(where: { $0.id == tag }) {
                model.setFallback(option.bundleIdentifier)
            }
            return
        }
        // Run the panel after the picker's update finishes; the picker snaps back to the saved value.
        Task { @MainActor in
            if let url = ApplicationChooser.chooseApplication(prompt: "Use as Fallback") {
                model.setFallback(applicationAt: url)
            }
        }
    }
}
