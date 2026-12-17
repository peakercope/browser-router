import RouterCore
import SettingsSupport
import SwiftUI

/// Diagnostics tab: status, Test Source Detection, Test Rules, recent events and
/// Copy Diagnostic Report. Same `Form` + `Table` as the other tabs; binds only to `DiagnosticsModel`.
struct DiagnosticsView: View {
    @ObservedObject var model: DiagnosticsModel

    var body: some View {
        Form {
            Section {
                ForEach(model.statusRows) { row in
                    LabeledContent(row.label) {
                        HStack {
                            Text(row.value)
                                .foregroundStyle(row.isWarning ? AnyShapeStyle(.orange) : AnyShapeStyle(.primary))
                                .multilineTextAlignment(.trailing)
                            switch row.action {
                            case .makeDefault?:
                                Button("Make Default…") { model.makeDefault() }
                            case .openNotificationSettings?:
                                Button("Open Settings…") { model.openNotificationSettings() }
                            case nil:
                                EmptyView()
                            }
                        }
                    }
                }
            } header: { Text("Status") }

            Section {
                HStack {
                    switch model.captureState {
                    case .armed:
                        Text("Waiting — click a link in any app.")
                        Spacer()
                        Button("Stop") { model.stopCapture() }
                    case .idle, .captured:
                        Text("Click Test, then click a link in any app. The link still opens normally.")
                            .font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button("Test…") { model.startCapture() }
                    }
                }
                if !model.captureFields.isEmpty {
                    ForEach(model.captureFields) { field in
                        LabeledContent(field.label) {
                            Text(field.value).textSelection(.enabled).multilineTextAlignment(.trailing)
                        }
                    }
                    DisclosureGroup("Process trace") {
                        ForEach(model.traceRows) { step in
                            VStack(alignment: .leading, spacing: 2) {
                                Text("pid \(step.pid) · \(step.bundleIdentifier)")
                                Text(step.executable).font(.caption).foregroundStyle(.secondary)
                                Text(step.note).font(.caption).foregroundStyle(.secondary)
                            }
                            .textSelection(.enabled)
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
            } header: { Text("Test Source Detection") }

            if model.ruleTester != nil {
                Section {
                    HStack {
                        Text("Pick an app and enter a URL to see which browser would open it, and why. The URL isn't kept.")
                            .font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button("Test Rules…") { model.showRuleTester() }
                    }
                } header: { Text("Test Rules") }
            }

            Section {
                if model.eventRows.isEmpty {
                    Text("No links routed in this session yet.")
                        .foregroundStyle(.secondary)
                } else {
                    Table(model.eventRows) {
                        TableColumn("Time", value: \.time)
                        TableColumn("Source", value: \.source)
                        TableColumn("Method · Confidence", value: \.methodConfidence)
                        TableColumn("Browser", value: \.browser)
                        TableColumn("Reason", value: \.reason)
                        TableColumn("Outcome", value: \.outcome)
                        TableColumn("Host", value: \.hosts)
                    }
                    .frame(minHeight: 160)
                }
            } header: { Text("Recent Routing Events (this session, newest first, max 50)") }

            Section {
                HStack {
                    Spacer()
                    Button("Copy Diagnostic Report") { model.copyReport() }
                }
                Text("Versions, settings, rules, browsers and recent decisions. No URLs and no hosts.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .sheet(isPresented: $model.isRuleTesterPresented, onDismiss: { model.closeRuleTester() }) {
            if let tester = model.ruleTester {
                RuleTesterSheet(tester: tester, close: { model.closeRuleTester() })
            }
        }
    }
}
