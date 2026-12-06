import SwiftUI
import AppKit

private let numberFormat = FloatingPointFormatStyle<Double>.number.grouping(.never)

struct PDFFolderRow: View {
    @Binding var rule: PDFWatchRule

    private var subtitle: String {
        if rule.task == .optimize { return "Smart optimize · \(rule.optimize.level.rawValue)" }
        return rule.task.shortTitle
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "doc.pdf.fill")
                .font(.system(size: 13))
                .foregroundStyle(.white)
                .frame(width: 28, height: 28)
                .background(rule.enabled ? Color.accentColor : Color.gray.opacity(0.55),
                            in: RoundedRectangle(cornerRadius: 7))
            VStack(alignment: .leading, spacing: 1) {
                Text(rule.folderName)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Toggle("", isOn: $rule.enabled)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
        }
        .padding(.vertical, 3)
    }
}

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
        HStack(spacing: 12) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: rule.path))
                .resizable()
                .frame(width: 44, height: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(rule.folderName)
                    .font(.title3.weight(.semibold))
                    .lineLimit(1)
                Text(rule.path)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 8)
            Toggle("Watching", isOn: $rule.enabled)
                .toggleStyle(.switch)
            Button {
                NSWorkspace.shared.activateFileViewerSelecting([rule.folderURL])
            } label: {
                Image(systemName: "magnifyingglass")
            }
            .help("Show in Finder")
        }
        .padding(16)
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
