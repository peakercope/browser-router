import RouterCore
import SettingsSupport
import SwiftUI

/// Rules tab: one table in check order, with the fallback row last. Enable, change the browser
/// inline, delete. The app and the site change only through the Add/Edit sheet, so the table can't
/// create duplicates.
struct RulesView: View {
    @ObservedObject var model: SettingsModel

    /// Picker tag for "Other…"; never stored.
    private static let otherTag = "\u{0}other"

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Rules are checked from the top. The list is sorted for you: more specific rules come first.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(8)

            ScrollViewReader { proxy in
                table
                    // After Add or Save, and from the menu, the selected rule is scrolled into view.
                    .onChange(of: model.selectedRuleIDs) { _, ids in
                        if ids.count == 1, let id = ids.first { proxy.scrollTo(id) }
                    }
            }
            toolbar

            if let error = model.lastError {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .padding([.horizontal, .bottom], 8)
            }
        }
        .frame(minHeight: 520, idealHeight: 580, maxHeight: .infinity)
        .sheet(item: $model.ruleEditor) { editor in
            RuleEditorSheet(editor: editor, dismiss: { model.dismissRuleEditor() })
        }
    }

    private var table: some View {
        Table(of: RuleRow.self, selection: $model.selectedRuleIDs) {
            TableColumn("On") { row in
                if !row.isFallback {
                    Toggle("", isOn: Binding(get: { row.isEnabled }, set: { model.setRuleEnabled(row.id, $0) }))
                        .labelsHidden()
                        .disabled(!model.isEditable)
                        .accessibilityLabel("Enable rule for \(description(of: row))")
                }
            }
            .width(30)

            TableColumn("From") { row in
                HStack(spacing: 6) {
                    if let name = row.sourceName {
                        AppIconView(url: row.sourceApplicationURL)
                        Text(name)
                            .lineLimit(1)
                            .help(row.sourceBundleIdentifier ?? "")
                    } else {
                        Text("Any app").foregroundStyle(.secondary)
                    }
                }
                .accessibilityElement(children: .combine)
            }

            TableColumn("Links to") { row in
                if let site = row.site {
                    Text(site.isEmpty ? "(no domain)" : site)
                        .lineLimit(1)
                        .help(site)
                } else {
                    Text("Any website").foregroundStyle(.secondary)
                }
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
                .accessibilityLabel("Browser for \(description(of: row))")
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
        } rows: {
            ForEach(model.rows) { row in
                TableRow(row)
            }
            TableRow(model.fallbackRow)
        }
        .onDeleteCommand { deleteSelection() }
        // Double-click or Return edits.
        .contextMenu(forSelectionType: Rule.ID.self) { _ in
        } primaryAction: { ids in
            if model.isEditable, ids.count == 1, let id = ids.first { model.editRule(id) }
        }
        .frame(minHeight: 240)
    }

    private var toolbar: some View {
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
    }

    /// "Slack · github.com", for accessibility labels.
    private func description(of row: RuleRow) -> String {
        "\(row.sourceName ?? "Any app") · \(row.site ?? "Any website")"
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
