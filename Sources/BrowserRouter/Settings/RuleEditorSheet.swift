import SettingsSupport
import SwiftUI

/// Add/Edit Rule sheet. From: Any app, or App: from the scanned list, Choose… or a typed bundle ID.
/// Links to: Any website, or a site. Open it in: a discovered browser or Other….
struct RuleEditorSheet: View {
    @ObservedObject var editor: RuleEditorModel
    let dismiss: () -> Void

    /// Picker tags: "Other…" and the empty placeholder; never stored.
    private static let otherTag = "\u{0}other"
    private static let noneTag = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(editor.title).font(.headline)

            Picker("From:", selection: $editor.isAnyApp) {
                Text("Any app").tag(true)
                Text("App:").tag(false)
            }
            .pickerStyle(.radioGroup)

            // The app choices, like the site field, only count with App: chosen.
            VStack(alignment: .leading, spacing: 10) {
                TextField("Search apps", text: $editor.searchText)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel("Search applications")

                List(editor.filteredApps, selection: $editor.selectedSource) { app in
                    HStack(spacing: 6) {
                        AppIconView(url: app.url)
                        Text(app.name)
                        Spacer()
                        if app.isRunning {
                            Text("running").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .help(app.bundleIdentifier)
                    .accessibilityElement(children: .combine)
                    .tag(app.id)
                }
                .frame(height: 200)
                .overlay {
                    if editor.isScanning {
                        ProgressView("Looking for apps…")
                    }
                }
                .accessibilityLabel("Applications")

                if !editor.isAnyApp, !editor.sourceBundleIdentifier.isEmpty, editor.selectedSource == nil {
                    Text("Selected: \(editor.sourceDisplayName)")
                        .font(.caption)
                }

                HStack {
                    Button("Choose App…") {
                        if let url = ApplicationChooser.chooseApplication(prompt: "Choose") {
                            editor.chooseSource(applicationAt: url)
                        }
                    }
                    Button("Enter Bundle ID…") { editor.isEnteringBundleID = true }
                }

                if editor.isEnteringBundleID {
                    HStack {
                        TextField("Bundle ID, e.g. com.hnc.Discord", text: $editor.manualBundleID)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit { editor.applyManualBundleID() }
                            .accessibilityLabel("Source bundle identifier")
                        Button("Use") { editor.applyManualBundleID() }
                    }
                }
            }
            .disabled(editor.isAnyApp)

            Picker("Links to:", selection: $editor.isAnyWebsite) {
                Text("Any website").tag(true)
                Text("Site:").tag(false)
            }
            .pickerStyle(.radioGroup)
            TextField("example.com", text: $editor.site)
                .textFieldStyle(.roundedBorder)
                .disabled(editor.isAnyWebsite)
                .accessibilityLabel("Site")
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
        .task { await editor.loadApplications() }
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
