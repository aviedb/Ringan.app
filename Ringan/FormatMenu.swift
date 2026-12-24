import SwiftUI

// MARK: - Choosing a file format

/// The formats an image can be saved as, in one menu, with a line on what the chosen one is good for. Used wherever
/// Ringan writes images in a format of your choice: Convert, Export frame and PDF to images.
struct FormatMenu: View {
    var title = "Format"
    @Binding var settings: ConvertSettings
    /// The formats this ImageMagick can write.
    let choices: [String]

    private static let common: Set<String> = ["jpg", "png", "webp", "heic", "avif"]
    private static let names = ["webp": "WebP", "jp2": "JPEG 2000", "jxl": "JPEG XL"]
    private static let notes = [
        "jpg": "Small photos that open everywhere. See-through areas turn white.",
        "png": "Lossless, and keeps transparency. Large for photos.",
        "webp": "Smaller than JPG, and keeps transparency. Good for websites.",
        "heic": "Smaller than JPG. Best on Apple devices.",
        "avif": "Very small photos. Some older apps can't open it.",
        "tiff": "For print and editing. Large files.",
        "gif": "At most 256 colors. Best for simple graphics.",
        "bmp": "For old Windows apps. Large files, and see-through areas turn white.",
        "ico": "A Windows icon.",
        "jp2": "Few apps open it.",
        "jxl": "Small files, but few apps open it yet."
    ]
    private static let other = "other"

    var body: some View {
        InspectorSection(title: title) {
            Picker(title, selection: selection) {
                ForEach(listed.filter(Self.common.contains), id: \.self) { Text(name($0)).tag($0) }
                Divider()
                ForEach(listed.filter { !Self.common.contains($0) }, id: \.self) { Text(name($0)).tag($0) }
                Divider()
                Text("Other…").tag(Self.other)
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .fixedSize()
            if settings.useOther {
                TextField("Extension, e.g. psd", text: $settings.otherExtension)
                    .textFieldStyle(.roundedBorder)
                InspectorNote("Any image format your ImageMagick can write.")
            } else if let note = Self.notes[settings.target] {
                InspectorNote(note)
            }
        }
        if ImageFiles.lossyOutputs.contains(settings.resolvedExtension) {
            LabeledSlider(title: "Quality", value: $settings.quality, range: 30...100,
                          display: "\(Int(settings.quality))", low: "Smaller file", high: "Best quality")
        }
    }

    /// The chosen format is always in the menu, so it never shows up empty. The bar says when it can't be written.
    private var listed: [String] {
        choices.contains(settings.target) ? choices : choices + [settings.target]
    }

    private var selection: Binding<String> {
        Binding(get: { settings.useOther ? Self.other : settings.target }, set: { new in
            settings.useOther = new == Self.other
            if new != Self.other { settings.target = new }
        })
    }

    private func name(_ ext: String) -> String { Self.names[ext] ?? ext.uppercased() }
}

/// The same menu for videos, with a heading for each group.
struct VideoFormatMenu: View {
    @Binding var format: VideoFormat
    /// The formats this ffmpeg can make.
    let choices: [VideoFormat]
    /// nil when the copy option under the menu explains what comes out.
    let note: String?

    var body: some View {
        InspectorSection(title: "Format") {
            Picker("Format", selection: $format) {
                ForEach([VideoFormat.Group.video, .animated, .audio], id: \.rawValue) { group in
                    let formats = listed.filter { $0.group == group }
                    if !formats.isEmpty {
                        Section(group.rawValue) {
                            ForEach(formats) { Text($0.title).tag($0) }
                        }
                    }
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .fixedSize()
            if let note { InspectorNote(note) }
        }
    }

    private var listed: [VideoFormat] {
        VideoFormat.allCases.filter { choices.contains($0) || $0 == format }
    }
}
