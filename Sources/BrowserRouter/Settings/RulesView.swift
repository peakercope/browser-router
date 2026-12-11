import RouterCore
import SettingsSupport
import SwiftUI

/// Rules tab: Domains above Applications. Enable, change target inline, delete. The domain
/// and the source app change only through the Add/Edit sheets, so the tables can't create duplicates.
struct RulesView: View {
    @ObservedObject var model: SettingsModel

    /// Picker tag for "Other…"; never stored.
    private static let otherTag = "\u{0}other"

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Domain rules are checked first, for links from any app. Other links use the app rules, then the fallback browser.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(8)

            sectionTitle("Domains")
            domainsTable
            domainsToolbar

            Divider()

            sectionTitle("Applications")
            applicationsTable
            applicationsToolbar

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
        .frame(minHeight: 520, idealHeight: 580, maxHeight: .infinity)
        .sheet(item: $model.ruleEditor) { editor in
            RuleEditorSheet(editor: editor, dismiss: { model.dismissRuleEditor() })
        }
        .sheet(item: $model.domainRuleEditor) { editor in
            DomainRuleEditorSheet(editor: editor, dismiss: { model.dismissDomainRuleEditor() })
        }
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.headline)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .accessibilityAddTraits(.isHeader)
    }

    // MARK: - Domains

    private var domainsTable: some View {
        Table(model.domainRows, selection: $model.selectedDomainRuleIDs) {
            TableColumn("On") { row in
                Toggle("", isOn: Binding(get: { row.isEnabled }, set: { model.setDomainRuleEnabled(row.id, $0) }))
                    .labelsHidden()
                    .disabled(!model.isEditable)
                    .accessibilityLabel("Enable rule for \(row.domain)")
            }
            .width(30)

            TableColumn("Domain") { row in
                Text(row.domain.isEmpty ? "(no domain)" : row.domain)
                    .lineLimit(1)
                    .help(row.domain)
                    .accessibilityLabel("Domain \(row.domain)")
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
                .accessibilityLabel("Browser for links to \(row.domain)")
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
        .onDeleteCommand { deleteDomainSelection() }
        // Double-click or Return edits.
        .contextMenu(forSelectionType: DomainRule.ID.self) { _ in
        } primaryAction: { ids in
            if model.isEditable, ids.count == 1, let id = ids.first { model.editDomainRule(id) }
        }
        .frame(minHeight: 120)
    }

    private var domainsToolbar: some View {
        HStack(spacing: 8) {
            Button { model.addDomainRule() } label: { Image(systemName: "plus") }
                .disabled(!model.isEditable)
                .accessibilityLabel("Add Domain Rule")
            Button { deleteDomainSelection() } label: { Image(systemName: "minus") }
                .disabled(!model.isEditable || model.selectedDomainRuleIDs.isEmpty)
                .accessibilityLabel("Delete Selected Domain Rules")
            Button("Edit…") {
                if let id = model.selectedDomainRuleIDs.first { model.editDomainRule(id) }
            }
            .disabled(!model.isEditable || model.selectedDomainRuleIDs.count != 1)
            .accessibilityLabel("Edit Domain Rule")
            Spacer()
        }
        .padding(8)
    }

    /// No confirmation and no undo.
    private func deleteDomainSelection() {
        guard model.isEditable, !model.selectedDomainRuleIDs.isEmpty else { return }
        model.deleteDomainRules(model.selectedDomainRuleIDs)
    }

    private func chooseTarget(_ tag: String, for row: DomainRuleRow) {
        guard tag == Self.otherTag else {
            if let option = row.targetOptions.first(where: { $0.id == tag }) {
                model.setDomainRuleTarget(row.id, option.bundleIdentifier)
            }
            return
        }
        // Run the panel after the picker's update finishes; the picker snaps back to the saved value.
        Task { @MainActor in
            if let url = ApplicationChooser.chooseApplication(prompt: "Open Links In") {
                model.setDomainRuleTarget(row.id, applicationAt: url)
            }
        }
    }

    // MARK: - Applications

    private var applicationsTable: some View {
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
        .frame(minHeight: 120)
    }

    private var applicationsToolbar: some View {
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
