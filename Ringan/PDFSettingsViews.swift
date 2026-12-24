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
                        Text("Overwriting can't be undone.")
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
                    Button("Process Existing PDFs Now") { watcher.processExisting(in: rule) }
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
            Text("Text stays sharp, and the pictures inside are compressed again.")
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
            Text("Pictures lose only as much detail as needed. PDFs already under the size are left alone.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}
