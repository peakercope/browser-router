import BrowserSupport
import SettingsSupport
import SwiftUI

/// Test Rules sheet: an app (or Unknown sender) and a URL in, the browser and the reason out.
/// The URL stays in `RuleTesterModel` and is cleared when the sheet closes.
struct RuleTesterSheet: View {
    @ObservedObject var tester: RuleTesterModel
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Test Rules").font(.headline)

            Picker("App:", selection: $tester.selectedApplication) {
                Text("Unknown sender").tag(InstalledApplication.ID?.none)
                if !tester.apps.isEmpty {
                    Divider()
                }
                ForEach(tester.apps) { app in
                    Text(app.name).tag(InstalledApplication.ID?.some(app.id))
                }
            }
            .disabled(tester.isScanning)
            if tester.isScanning {
                ProgressView("Looking for apps…").controlSize(.small)
            }

            TextField("URL:", text: $tester.urlText, prompt: Text("https://example.com/page"))
                .textFieldStyle(.roundedBorder)
                .accessibilityLabel("URL to test")

            result
                .frame(maxWidth: .infinity, minHeight: 70, alignment: .topLeading)

            Text("Source detection isn't tested here: the app is treated as if it sent the link itself. To check how a real link is detected, use Test Source Detection in this tab.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                Spacer()
                Button("Done", action: close)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 460)
        .task { await tester.loadApplications() }
    }

    @ViewBuilder
    private var result: some View {
        switch tester.result {
        case nil:
            Text("Enter a URL to see which browser would open it, and why.")
                .foregroundStyle(.secondary)
        case let .invalidURL(message)?:
            HStack(alignment: .firstTextBaseline) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.yellow)
                    .accessibilityHidden(true)
                Text(message)
            }
        case let .decided(browser, reason, note)?:
            VStack(alignment: .leading, spacing: 4) {
                LabeledContent("Opens in:") { Text(browser).multilineTextAlignment(.trailing) }
                LabeledContent("Why:") { Text(reason).multilineTextAlignment(.trailing) }
                if let note {
                    Text(note)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .textSelection(.enabled)
        }
    }
}
