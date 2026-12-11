import SettingsSupport
import SwiftUI

/// Add/Edit Domain Rule sheet: type the domain; pick the target from discovered browsers or Other….
struct DomainRuleEditorSheet: View {
    @ObservedObject var editor: DomainRuleEditorModel
    let dismiss: () -> Void

    /// Picker tags: "Other…" and the empty placeholder; never stored.
    private static let otherTag = "\u{0}other"
    private static let noneTag = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(editor.title).font(.headline)

            Text("Domain:")
            TextField("example.com", text: $editor.domain)
                .textFieldStyle(.roundedBorder)
                .accessibilityLabel("Domain")
            Text("Includes subdomains, such as meet.example.com")
                .font(.caption)
                .foregroundStyle(.secondary)

            Picker("Open it in:", selection: Binding(
                get: { editor.target.lowercased() },
                set: { chooseTarget($0) })) {
                if editor.target.isEmpty {
                    Text("Choose a browser").tag(Self.noneTag)
                }
                ForEach(editor.targetOptions) { option in
                    Text(option.title).tag(option.id)
                }
                Divider()
                Text("Other…").tag(Self.otherTag)
            }

            if let message = editor.validationMessage {
                HStack {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.yellow)
                        .accessibilityHidden(true)
                    Text(message)
                        .fixedSize(horizontal: false, vertical: true)
                    if editor.duplicateRuleID != nil {
                        Button("Edit Existing") { editor.editExisting() }
                    }
                }
                .font(.callout)
            }

            HStack {
                Spacer()
                Button("Cancel", role: .cancel, action: dismiss)
                    .keyboardShortcut(.cancelAction)
                Button(editor.saveButtonTitle) {
                    if editor.save() { dismiss() }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!editor.canSave)
            }
        }
        .padding(20)
        .frame(width: 460)
    }

    private func chooseTarget(_ tag: String) {
        switch tag {
        case Self.noneTag:
            return
        case Self.otherTag:
            // Run the panel after the picker's update finishes.
            Task { @MainActor in
                if let url = ApplicationChooser.chooseApplication(prompt: "Open Links In") {
                    editor.chooseTarget(applicationAt: url)
                }
            }
        default:
            if let option = editor.targetOptions.first(where: { $0.id == tag }) {
                editor.target = option.bundleIdentifier
            }
        }
    }
}
