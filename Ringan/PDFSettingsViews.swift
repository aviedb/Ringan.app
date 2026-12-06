import SwiftUI
import AppKit

private let numberFormat = FloatingPointFormatStyle<Double>.number.grouping(.never)

// MARK: - One PDF folder's settings

struct PDFRuleDetail: View {
    @Binding var rule: PDFWatchRule
    @EnvironmentObject private var watcher: PDFWatchManager

    private var shrinksFiles: Bool {
        rule.task == .optimize || rule.task == .compress
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            Form {
                if ExternalTool.gs == nil || ExternalTool.qpdf == nil {
                    Section {
                        Label("Install the PDF tools once in Terminal:  brew install ghostscript qpdf",
                              systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                            .textSelection(.enabled)
                    }
                }

                Section {
                    Picker("Action", selection: $rule.task) {
                        ForEach(PDFWatchTask.allCases) { Text($0.title).tag($0) }
                    }
                    taskOptions
                } header: {
                    Text("When a new PDF appears")
                }

                Section {
                    Picker("Original file", selection: $rule.originalHandling) {
                        ForEach(OriginalHandling.allCases) { Text($0.rawValue).tag($0) }
                    }
                    if rule.originalHandling == .overwrite {
                        Text("Overwriting can't be undone. The original still goes to the Trash.")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                    if shrinksFiles {
                        Toggle("Only replace the file if the result is smaller", isOn: $rule.onlyIfSmaller)
                    }
                } header: {
                    Text("Result")
                }

                Section {
                    Button("Process existing PDFs now") { watcher.processExisting(in: rule) }
                } footer: {
                    Text("PDFs already in the folder are ignored unless you click this. PDFs are processed one at a time.")
                }
            }
            .formStyle(.grouped)
        }
    }

    // MARK: Header

    private var header: some View {
        WatchedFolderHeader(path: rule.path, name: rule.folderName, enabled: $rule.enabled)
    }

    // MARK: Options per action

    @ViewBuilder
    private var taskOptions: some View {
        switch rule.task {
        case .optimize:
            Picker("Strength", selection: $rule.optimize.level) {
                Text("Balanced").tag(OptimizeLevel.balanced)
                Text("Aggressive").tag(OptimizeLevel.aggressive)
            }
            .pickerStyle(.segmented)
            Toggle("Remove metadata", isOn: $rule.optimize.stripMetadata)
            Text("Pages are not resized. qpdf cleans the file structure, then Ghostscript re-compresses embedded images.")
                .font(.caption)
                .foregroundStyle(.secondary)

        case .compress:
            LabeledContent("Make each PDF under") {
                HStack(spacing: 8) {
                    TextField("", value: $rule.compress.amount, format: numberFormat)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 70)
                    Picker("", selection: $rule.compress.unit) {
                        ForEach(SizeUnit.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 90)
                }
            }
            Toggle("Remove metadata", isOn: $rule.compress.stripMetadata)
            Text("It tries higher quality first and steps image resolution down only as far as needed. PDFs already under the target are left alone.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}
