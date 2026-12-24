import SwiftUI
import AppKit

// MARK: - Main panel: "what do you want to do?" then that action's options

struct MainPanel: View {
    @EnvironmentObject private var workspace: Workspace

    var body: some View {
        switch workspace.activeKind {
        case .video: VideoMainPanel()
        case .pdf: PDFMainPanel()
        case .image: ImageMainPanel()
        }
    }
}

struct ImageMainPanel: View {
    @EnvironmentObject private var workspace: Workspace

    var body: some View {
        if let action = workspace.action {
            panel(for: action)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            ActionStartView<ImageAction>(heading: startHeading) { workspace.choose($0) }
        }
    }

    private var startHeading: String {
        let count = workspace.imageCount
        return count == 1 ? "What would you like to do with this image?" : "What would you like to do with \(count) images?"
    }

    @ViewBuilder
    private func panel(for action: ImageAction) -> some View {
        switch action {
        case .optimize: OptimizePanel()
        case .compress: CompressPanel()
        case .convert: ConvertPanel()
        case .crop: CropPanel()
        case .resize: ResizePanel()
        case .rotate: RotatePanel()
        case .metadata: MetadataPanel()
        case .removeBackground: RemoveBackgroundPanel()
        case .beautify: BeautifyPanel()
        case .icons: IconSetPanel()
        }
    }
}

/// The inspector header for an image action.
struct ImageActionHeader: View {
    let action: ImageAction

    var body: some View {
        InspectorHeader(symbol: action.symbol, title: action.title, subtitle: action.subtitle, tint: action.tint)
    }
}

private let integerFormat = FloatingPointFormatStyle<Double>.number.grouping(.never)

// MARK: - Compress to size

struct CompressPanel: View {
    @EnvironmentObject private var workspace: Workspace

    private let presets: [(String, Double, SizeUnit)] = [
        ("50 KB", 50, .kb), ("100 KB", 100, .kb), ("200 KB", 200, .kb),
        ("500 KB", 500, .kb), ("1 MB", 1, .mb), ("2 MB", 2, .mb)
    ]

    var body: some View {
        ActionLayout {
            ImageCanvas()
        } inspector: {
            VStack(alignment: .leading, spacing: 20) {
                ImageActionHeader(action: .compress)

                InspectorSection(title: "Make each image under") {
                    HStack(spacing: 8) {
                        TextField("Size", value: $workspace.compress.amount, format: integerFormat)
                            .multilineTextAlignment(.trailing)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 90)
                        Picker("Unit", selection: $workspace.compress.unit) {
                            ForEach(SizeUnit.allCases) { Text($0.rawValue).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: 100)
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 72), spacing: 6)], spacing: 6) {
                        ForEach(presets, id: \.0) { preset in
                            ChipButton(label: preset.0,
                                       selected: workspace.compress.amount == preset.1 && workspace.compress.unit == preset.2) {
                                workspace.compress.amount = preset.1
                                workspace.compress.unit = preset.2
                            }
                        }
                    }
                }

                InspectorSection(title: "Save as") {
                    Picker("Save as", selection: $workspace.compress.format) {
                        ForEach(CompressFormat.allCases.filter { $0 != .webp || workspace.canWriteWebP }) {
                            Text($0.rawValue).tag($0)
                        }
                    }
                    .pickerStyle(.radioGroup)
                    .labelsHidden()
                    InspectorNote("HEIC, TIFF and BMP can't keep their format here, so they're saved as JPG.")
                }

                Toggle("Remove metadata (saves a few KB)", isOn: $workspace.compress.stripMetadata)

                InspectorDetails {
                    Text("Quality goes down first. The dimensions shrink only if that isn't enough, and only as much as needed.")
                    Text("PNGs get fewer colors first, then smaller dimensions. Images already under the size are left alone.")
                    Text("1 KB is 1,000 bytes, so the result also fits where 1 KB means 1,024.")
                }
            }
        }
    }
}

// MARK: - Convert

struct ConvertPanel: View {
    @EnvironmentObject private var workspace: Workspace

    var body: some View {
        ActionLayout {
            ImageCanvas()
        } inspector: {
            VStack(alignment: .leading, spacing: 20) {
                ImageActionHeader(action: .convert)
                FormatMenu(settings: $workspace.convert, choices: workspace.convertChoices)
            }
        }
    }
}

// MARK: - Resize

struct ResizePanel: View {
    @EnvironmentObject private var workspace: Workspace

    var body: some View {
        ActionLayout {
            ImageCanvas()
        } inspector: {
            VStack(alignment: .leading, spacing: 20) {
                ImageActionHeader(action: .resize)

                Picker("Mode", selection: $workspace.resize.mode) {
                    ForEach(ResizeMode.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                if workspace.resize.mode == .pixels {
                    InspectorSection(title: "Size") {
                        HStack(alignment: .bottom, spacing: 8) {
                            labeledField("Width", value: $workspace.resize.width)
                            Text("×").foregroundStyle(.secondary).padding(.bottom, 4)
                            labeledField("Height", value: $workspace.resize.height)
                            Text("px").foregroundStyle(.secondary).padding(.bottom, 4)
                        }
                        InspectorNote("Leave one side at 0 to size by the other side.")
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Toggle("Keep aspect ratio", isOn: $workspace.resize.keepAspect)
                        if workspace.resize.keepAspect || workspace.resize.width == 0 || workspace.resize.height == 0 {
                            Toggle("Only shrink larger images", isOn: $workspace.resize.shrinkOnly)
                        }
                    }
                } else {
                    LabeledSlider(title: "Scale", value: $workspace.resize.percent, range: 1...200,
                                  display: "\(Int(workspace.resize.percent))%")
                    HStack(spacing: 6) {
                        ForEach([25.0, 50, 75, 150], id: \.self) { value in
                            ChipButton(label: "\(Int(value))%", selected: workspace.resize.percent == value) {
                                workspace.resize.percent = value
                            }
                        }
                    }
                }

                if let size = workspace.selectedItem?.pixelSize, let result = workspace.resize.resultSize(for: size) {
                    InspectorNote("Selected image: \("\(Int(size.width)) × \(Int(size.height))".unbroken) → \("\(Int(result.width)) × \(Int(result.height)) px".unbroken)",
                                  symbol: "arrow.up.left.and.arrow.down.right")
                }
                InspectorNote("HEIC files are saved as JPG.")
            }
        }
    }

    private func labeledField(_ label: String, value: Binding<Double>) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            TextField(label, value: value, format: integerFormat)
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.trailing)
                .frame(width: 84)
        }
    }
}

// MARK: - Remove metadata

struct MetadataPanel: View {
    @EnvironmentObject private var workspace: Workspace

    var body: some View {
        ActionLayout {
            ImageCanvas(compares: false)
        } inspector: {
            VStack(alignment: .leading, spacing: 20) {
                ImageActionHeader(action: .metadata)
                if let item = workspace.selectedItem, item.kind == .image, let metadata = item.metadata {
                    let isDone = resultURL(of: item) != nil
                    MetadataList(metadata: metadata, left: isDone ? item.metadataLeft : nil, isDone: isDone)
                    if metadata.hasWideProfile {
                        InspectorNote(isDone ? "The color profile is gone too, so check that the colors still look right."
                                             : "The color profile is removed too, so colors can shift slightly.",
                                      symbol: "exclamationmark.triangle")
                    }
                }
                InspectorDetails(title: "Good to know") {
                    Text("The photo is turned upright first, so it doesn't end up sideways.")
                    Text("JPEGs lose a little quality, because they're saved again. HEIC files are saved as JPG.")
                }
            }
        }
    }
}

/// What is inside the photo. After a run it's the same list, under a heading that says it's gone.
private struct MetadataList: View {
    let metadata: PhotoMetadata
    /// What was found when the new file was read again.
    let left: PhotoMetadata?
    let isDone: Bool

    var body: some View {
        if metadata.count == 0 {
            InspectorSection(title: isDone ? "Removed from this photo" : "Found in this photo") {
                Text(metadata.isEmpty ? "No metadata. This photo is left alone."
                                      : "Nothing that Ringan can list. The photo is still cleaned, in case there is more.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } else {
            InspectorSection(title: isDone ? "Removed from this photo" : "Found in this photo",
                             trailing: metadata.count == 1 ? "1 detail" : "\(metadata.count) details") {
                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 7) {
                    ForEach(metadata.facts) { row($0.label, $0.value) }
                    if metadata.other > 0 {
                        row(metadata.facts.isEmpty ? "Technical" : "Other",
                            "\(metadata.other) \(metadata.facts.isEmpty ? "" : "technical ")\(metadata.other == 1 ? "detail" : "details")")
                    }
                }
                .font(.callout)
                if let left { check(left).padding(.top, 2) }
            }
        }
    }

    private func row(_ label: String, _ value: String) -> some View {
        GridRow {
            Text(label).foregroundStyle(.secondary)
            Text(value)
                .monospacedDigit()
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func check(_ left: PhotoMetadata) -> some View {
        if left.count == 0 {
            InspectorNote("Checked: none of this is in the new file.", symbol: "checkmark.circle")
        } else {
            let names = left.facts.map(\.label) + (left.other > 0 ? ["\(left.other) technical"] : [])
            InspectorNote("Still in the new file: \(names.joined(separator: ", ")).", symbol: "exclamationmark.triangle")
        }
    }
}

// MARK: - Smart optimize

/// Strength, metadata and conversion options. Shared by the main window and the watched-folder settings.
struct OptimizeOptionsView: View {
    @Binding var settings: OptimizeSettings

    private var customFactor: Binding<Double> {
        Binding(get: { Double(settings.customFactor) },
                set: { settings.customFactor = Int($0) })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            InspectorSection(title: "Strength") {
                Picker("Strength", selection: $settings.level) {
                    ForEach(OptimizeLevel.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 340, alignment: .leading)

                if settings.level == .custom {
                    HStack {
                        WholeNumberSlider(value: customFactor, range: 5...100)
                            .accessibilityLabel("Custom strength")
                        Text("\(settings.factor)")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .frame(width: 30, alignment: .trailing)
                    }
                    .frame(maxWidth: 340)
                    InspectorNote("5 keeps the most quality, 100 makes the smallest files. Balanced is 30 and Aggressive is 64.")
                }
                InspectorNote(settings.summary)
            }

            VStack(alignment: .leading, spacing: 6) {
                Toggle("Remove metadata (keeps the photo upright and its color profile)", isOn: $settings.stripMetadata)
                Toggle("Convert HEIC, TIFF and BMP to JPG", isOn: $settings.convertIncompatible)
            }
        }
    }
}

struct OptimizePanel: View {
    @EnvironmentObject private var workspace: Workspace

    var body: some View {
        ActionLayout {
            ImageCanvas()
        } inspector: {
            VStack(alignment: .leading, spacing: 20) {
                ImageActionHeader(action: .optimize)
                OptimizeOptionsView(settings: $workspace.optimize)

                if ExternalTool.jpegoptim == nil || ExternalTool.pngquant == nil {
                    CalloutBanner(symbol: "exclamationmark.triangle.fill",
                                  title: "Install jpegoptim and pngquant once",
                                  message: "Smart optimize uses these free tools. Run this in Terminal:",
                                  command: "brew install jpegoptim pngquant")
                }

                InspectorDetails(title: "Good to know") {
                    Text("WebP files are left alone, because they're already small.")
                    Text("To get under an exact size, use Compress to size. It may shrink the dimensions too.")
                }
            }
        }
    }
}
