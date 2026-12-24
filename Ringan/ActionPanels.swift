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
                    Text("It tries high quality first. If the file is still too big, it shrinks the dimensions only as much as needed, then raises the quality back up.")
                    Text("PNG is lossless, so it reduces colors first, then dimensions. Files already under the target are left alone.")
                    Text("KB means 1,000 bytes, so the result also fits sites that count 1,024.")
                }
            }
        }
    }
}

// MARK: - Convert

struct ConvertPanel: View {
    @EnvironmentObject private var workspace: Workspace
    private let columns = [GridItem(.adaptive(minimum: 58), spacing: 6)]

    private var lossy: Bool {
        ImageFiles.lossyOutputs.contains(workspace.convert.resolvedExtension)
    }

    var body: some View {
        ActionLayout {
            ImageCanvas()
        } inspector: {
            VStack(alignment: .leading, spacing: 20) {
                ImageActionHeader(action: .convert)

                InspectorSection(title: "Format") {
                    LazyVGrid(columns: columns, spacing: 6) {
                        ForEach(workspace.convertChoices, id: \.self) { ext in
                            ChipButton(label: ext.uppercased(),
                                       selected: !workspace.convert.useOther && workspace.convert.target == ext) {
                                workspace.convert.target = ext
                                workspace.convert.useOther = false
                            }
                        }
                        ChipButton(label: "Other…", selected: workspace.convert.useOther) {
                            workspace.convert.useOther = true
                        }
                    }
                    if workspace.convert.useOther {
                        TextField("Extension, e.g. jp2", text: $workspace.convert.otherExtension)
                            .textFieldStyle(.roundedBorder)
                        InspectorNote("Any image format your ImageMagick can write. Documents (PDF, PS, HTML…) aren't allowed.")
                    }
                }

                if lossy {
                    LabeledSlider(title: "Quality", value: $workspace.convert.quality, range: 30...100,
                                  display: "\(Int(workspace.convert.quality))", low: "Smaller file", high: "Best quality")
                }

                if ImageFiles.noAlphaOutputs.contains(workspace.convert.resolvedExtension) {
                    InspectorNote("This format has no transparency, so transparent areas are filled with white.",
                                  symbol: "info.circle")
                }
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

                if let size = workspace.selectedItem?.pixelSize, let result = resultSize(for: size) {
                    InspectorNote("Selected image: \(Int(size.width)) × \(Int(size.height)) → about \(Int(result.width)) × \(Int(result.height)) px",
                                  symbol: "arrow.up.left.and.arrow.down.right")
                }
                InspectorNote("HEIC files are saved as JPG.")
            }
        }
    }

    /// The size the selected image will come out at, for the note under the settings.
    private func resultSize(for size: CGSize) -> CGSize? {
        let s = workspace.resize
        if s.mode == .percent {
            let factor = max(1, s.percent) / 100
            return CGSize(width: (size.width * factor).rounded(), height: (size.height * factor).rounded())
        }
        let w = max(0, s.width)
        let h = max(0, s.height)
        guard w > 0 || h > 0 else { return nil }
        var target: CGSize
        if w > 0 && h > 0 && !s.keepAspect {
            target = CGSize(width: w, height: h)
        } else {
            let scale: Double
            if w > 0 && h > 0 { scale = min(w / size.width, h / size.height) }
            else if w > 0 { scale = w / size.width }
            else { scale = h / size.height }
            target = CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
        }
        if s.shrinkOnly && (s.keepAspect || w == 0 || h == 0) && (target.width > size.width || target.height > size.height) {
            target = size
        }
        return target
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
    var body: some View {
        ActionLayout {
            ImageCanvas()
        } inspector: {
            VStack(alignment: .leading, spacing: 20) {
                ImageActionHeader(action: .metadata)
                InspectorSection(title: "What's removed") {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("Camera, lens and settings", systemImage: "camera")
                        Label("GPS location", systemImage: "location")
                        Label("Dates, comments and other embedded data", systemImage: "text.alignleft")
                    }
                    .font(.callout)
                }
                InspectorSection(title: "Good to know") {
                    VStack(alignment: .leading, spacing: 8) {
                        InspectorNote("The photo is turned upright first, so it doesn't end up sideways.",
                                      symbol: "checkmark.circle")
                        InspectorNote("The color profile is removed too, so colors on wide-gamut photos can shift slightly.",
                                      symbol: "exclamationmark.triangle")
                        InspectorNote("JPEGs are re-encoded, which is a small quality loss. HEIC files are saved as JPG.",
                                      symbol: "exclamationmark.triangle")
                    }
                }
            }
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

    private var summary: String {
        let factor = settings.factor
        return "JPEG quality is capped at \(OptimizeCurves.jpegMaxQuality(factor)) (files already below it are only optimized losslessly). "
            + "PNG colors are reduced with quality 0–\(OptimizeCurves.pngQualityMax(factor)). Dimensions never change."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            InspectorSection(title: "Strength") {
                Picker("Strength", selection: $settings.level) {
                    ForEach(OptimizeLevel.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 340)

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
                InspectorNote(summary)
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
                                  title: "Install the optimizers once",
                                  message: "Smart optimize uses the free tools jpegoptim and pngquant. Run this in Terminal:",
                                  command: "brew install jpegoptim pngquant")
                }

                InspectorDetails(title: "Good to know") {
                    Text("Uses the open-source tools jpegoptim and pngquant. WebP is left alone because it's already efficient.")
                    Text("Compare with Compress to size, which hits an exact KB target and may shrink the dimensions to do it.")
                }
            }
        }
    }
}
