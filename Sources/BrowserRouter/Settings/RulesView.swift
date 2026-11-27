import RouterCore
import SettingsSupport
import SwiftUI

/// Rules tab: enable, change target inline, delete. The source app changes only
/// through the Add/Edit sheet, so the table can't create duplicates.
struct RulesView: View {
    @ObservedObject var model: SettingsModel

    /// Picker tag for "Other…"; never stored.
    private static let otherTag = "\u{0}other"

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Table(model.rows, selection: $model.selectedRuleIDs) {
                TableColumn("On") { row in
                    Toggle("", isOn: Binding(get: { row.isEnabled }, set: { model.setRuleEnabled(row.id, $0) }))
                        .labelsHidden()
                        .disabled(!model.isEditable)
                        .accessibilityLabel("Enable rule for \(row.sourceName)")
                }
                .width(30)

                TableColumn("Application") { row in
                    HStack(spacing: 6) {
                        AppIconView(url: row.sourceApplicationURL)
                        Text(row.sourceName)
                            .lineLimit(1)
                            .help(row.sourceBundleIdentifier)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("Source application \(row.sourceName)")
                }

                TableColumn("Opens in") { row in
                    Picker("", selection: Binding(
                        get: { row.targetBundleIdentifier.lowercased() },
                        set: { chooseTarget($0, for: row) })) {
                        ForEach(row.targetOptions) { option in
                            Text(option.title).tag(option.id)
                        }
                        Divider()
                        Text("Other…").tag(Self.otherTag)
                    }
                    .labelsHidden()
                    .disabled(!model.isEditable)
                    .accessibilityLabel("Browser for links from \(row.sourceName)")
                }
                .width(min: 160, ideal: 200)

                TableColumn("") { row in
                    if let warning = row.warning {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.yellow)
                            .help(warning)
                            .accessibilityLabel("Warning: \(warning)")
                    }
                }
                .width(20)
            }
            .onDeleteCommand { deleteSelection() }
            // Double-click or Return edits.
            .contextMenu(forSelectionType: RoutingRule.ID.self) { _ in
            } primaryAction: { ids in
                if model.isEditable, ids.count == 1, let id = ids.first { model.editRule(id) }
            }

            HStack(spacing: 8) {
                Button { model.addRule() } label: { Image(systemName: "plus") }
                    .keyboardShortcut("n")
                    .disabled(!model.isEditable)
                    .accessibilityLabel("Add Rule")
                Button { deleteSelection() } label: { Image(systemName: "minus") }
                    .disabled(!model.isEditable || model.selectedRuleIDs.isEmpty)
                    .accessibilityLabel("Delete Selected Rules")
                Button("Edit…") {
                    if let id = model.selectedRuleIDs.first { model.editRule(id) }
                }
                .disabled(!model.isEditable || model.selectedRuleIDs.count != 1)
                Spacer()
                Button { model.refreshBrowsers() } label: { Label("Refresh", systemImage: "arrow.clockwise") }
                    .help("Rediscover browsers and installed apps")
            }
            .padding(8)

            VStack(alignment: .leading, spacing: 4) {
                Text("Apps without a rule open in \(model.fallbackName).")
                    .foregroundStyle(.secondary)
                if let error = model.lastError {
                    Text(error).foregroundStyle(.red)
                }
            }
            .font(.caption)
            .padding([.horizontal, .bottom], 8)
        }
        .frame(minHeight: 300, idealHeight: 360, maxHeight: .infinity)
        .sheet(item: $model.ruleEditor) { editor in
            RuleEditorSheet(editor: editor, dismiss: { model.dismissRuleEditor() })
        }
    }

    /// No confirmation and no undo.
    private func deleteSelection() {
        guard model.isEditable, !model.selectedRuleIDs.isEmpty else { return }
        model.deleteRules(model.selectedRuleIDs)
    }

    private func chooseTarget(_ tag: String, for row: RuleRow) {
        guard tag == Self.otherTag else {
            if let option = row.targetOptions.first(where: { $0.id == tag }) {
                model.setRuleTarget(row.id, option.bundleIdentifier)
            }
            return
        }
        // Run the panel after the picker's update finishes; the picker snaps back to the saved value.
        Task { @MainActor in
            if let url = ApplicationChooser.chooseApplication(prompt: "Open Links In") {
                model.setRuleTarget(row.id, applicationAt: url)
            }
        }
    }
}
