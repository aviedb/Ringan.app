import SwiftUI
import AppKit

// MARK: - Beautify screenshot

/// Laid out like Rotate & flip: a live preview of the selected image, and the controls next to it (or below it,
/// in a narrow window). Every change redraws the preview with the same code that makes the final file.
struct BeautifyPanel: View {
    @EnvironmentObject private var workspace: Workspace

    /// The finished picture of the selected image, while its result waits to be copied or saved.
    private var resultURL: URL? {
        guard let item = workspace.selectedItem, item.kind == .image,
              workspace.isStaged(item.id),
              case .done(let output, _, _, _) = item.status else { return nil }
        return output
    }

    var body: some View {
        if let item = workspace.selectedItem, item.kind == .image {
            GeometryReader { geometry in
                if geometry.size.width >= 740 {
                    HStack(spacing: 0) {
                        preview(for: item)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        Divider()
                        ScrollView {
                            controls(for: item)
                        }
                        .frame(width: 290)
                    }
                } else {
                    ScrollView {
                        VStack(spacing: 0) {
                            preview(for: item)
                                .frame(height: max(240, min(geometry.size.height * 0.6, 460)))
                            Divider()
                            controls(for: item)
                        }
                    }
                }
            }
        } else {
            Text("Select an image in the list to beautify it.")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: Preview

    private func preview(for item: ImageItem) -> some View {
        let result = resultURL
        return BeautifyPreview(url: result ?? item.url,
                               settings: result == nil ? workspace.beautify : nil)
            .id("\(result == nil ? "original" : "result")-\(item.id.uuidString)")
    }

    // MARK: Controls

    private func controls(for item: ImageItem) -> some View {
        let locked = workspace.isRunning || workspace.hasPendingResults

        return VStack(alignment: .leading, spacing: 18) {
            Text(item.name)
                .font(.headline)
                .lineLimit(1)
                .truncationMode(.middle)

            BeautifyOptionsView(settings: $workspace.beautify)
                .disabled(locked)

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                Text("Result").font(.subheadline.weight(.semibold))
                if resultURL != nil {
                    Label("Applied. Copy or save the result below, or Discard it to start over.",
                          systemImage: "checkmark.circle.fill")
                        .font(.callout)
                        .foregroundStyle(.green)
                } else {
                    Text(summary(for: item))
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Text(note)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
    }

    private func summary(for item: ImageItem) -> String {
        guard let size = item.pixelSize else { return "Saved as PNG." }
        let g = workspace.beautify.geometry(for: size)
        return "\(Int(size.width)) × \(Int(size.height)) → \(Int(g.canvasSize.width)) × \(Int(g.canvasSize.height)) px, PNG"
    }

    private var note: String {
        let base = "Sizes follow each picture, so every screenshot gets the same look. Results are PNG, so the corners stay see-through."
        if workspace.imageCount > 1 {
            return "Beautify applies these settings to all \(workspace.imageCount) images. The preview shows the selected one. " + base
        }
        return base
    }
}

// MARK: - Options

struct BeautifyOptionsView: View {
    @Binding var settings: BeautifySettings

    private let swatchColumns = [GridItem(.adaptive(minimum: 38, maximum: 44), spacing: 8)]

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Background").font(.subheadline.weight(.semibold))
                    Spacer()
                    Text(settings.background.title)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                LazyVGrid(columns: swatchColumns, alignment: .leading, spacing: 8) {
                    ForEach(BeautifyBackground.allCases) { background in
                        swatch(background)
                    }
                }
            }

            slider("Corner radius", value: $settings.cornerRadius, range: BeautifySettings.cornerRange,
                   display: "\(Int(settings.cornerRadius))%", low: "Square", high: "Round")
            slider("Shadow", value: $settings.shadow, range: BeautifySettings.shadowRange,
                   display: settings.shadow == 0 ? "None" : "\(Int(settings.shadow))", low: "Soft", high: "Strong")
            slider("Margin", value: $settings.margin, range: BeautifySettings.marginRange,
                   display: "\(Int(settings.margin))%", low: "Tight", high: "Wide")

            Button("Reset to defaults") {
                withAnimation(.smooth(duration: 0.2)) { settings = BeautifySettings() }
            }
            .disabled(settings == BeautifySettings())
        }
    }

    private func swatch(_ background: BeautifyBackground) -> some View {
        let selected = settings.background == background
        return Button {
            settings.background = background
        } label: {
            BackgroundSwatchFill(background: background)
                .frame(width: 36, height: 36)
                .clipShape(RoundedRectangle(cornerRadius: 9))
                .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Color.primary.opacity(0.15)))
                .padding(3)
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .strokeBorder(selected ? Color.accentColor : .clear, lineWidth: 2)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(background.title)
        .accessibilityLabel(background.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func slider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>,
                        display: String, low: String, high: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).font(.subheadline.weight(.semibold))
                Spacer()
                Text(display)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            WholeNumberSlider(value: value, range: range)
            HStack {
                Text(low)
                Spacer()
                Text(high)
            }
            .font(.caption2)
            .foregroundStyle(.tertiary)
        }
    }
}

/// A small sample of a background: a checkerboard for transparent, otherwise the fill or gradient itself.
struct BackgroundSwatchFill: View {
    let background: BeautifyBackground

    var body: some View {
        let colors = background.components.map { Color(.sRGB, red: $0.0, green: $0.1, blue: $0.2) }
        if colors.isEmpty {
            TransparencyGrid(cell: 6)
        } else if colors.count == 1 {
            colors[0]
        } else {
            LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }
}

// MARK: - The preview picture

/// Draws a small copy of the picture with `settings` (or the finished file as it is, when `settings` is nil),
/// on a checkerboard so see-through parts show. Press and hold the picture to see the original.
private struct BeautifyPreview: View {
    let url: URL
    let settings: BeautifySettings?

    @State private var source: CGImage?
    @State private var rendered: CGImage?
    @State private var failed = false
    @State private var comparing = false

    private struct RenderKey: Equatable {
        let source: ObjectIdentifier?
        let settings: BeautifySettings?
    }

    var body: some View {
        VStack(spacing: 8) {
            GeometryReader { geometry in
                ZStack {
                    if let shown = comparing ? source : (rendered ?? (settings == nil ? source : nil)) {
                        picture(shown, in: geometry.size)
                    } else if failed {
                        Text("A preview isn't available for this file, but Beautify will still work.")
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding()
                    } else {
                        ProgressView()
                    }
                }
                .frame(width: geometry.size.width, height: geometry.size.height)
                .contentShape(Rectangle())
                .onLongPressGesture(minimumDuration: .infinity, pressing: { comparing = $0 }, perform: {})
            }

            if settings != nil, source != nil {
                Text(comparing ? "Showing the original" : "Press and hold the picture to compare with the original")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .task(id: url) {
            let box = await Task.detached(priority: .userInitiated) {
                SendableBox(value: ImagePreview.cgImage(url: url, maxPixel: 1400))
            }.value
            if let loaded = box.value {
                source = loaded
                failed = false
            } else if source == nil {
                failed = true
            }
        }
        // Redraws whenever a setting changes. A newer change cancels an older redraw that hasn't finished.
        .task(id: RenderKey(source: source.map(ObjectIdentifier.init), settings: settings)) {
            guard let source, let settings else { rendered = nil; return }
            let box = await Task.detached(priority: .userInitiated) {
                SendableBox(value: BeautifyRenderer.render(source, settings: settings))
            }.value
            guard !Task.isCancelled else { return }
            rendered = box.value
        }
    }

    private func picture(_ image: CGImage, in size: CGSize) -> some View {
        let width = CGFloat(image.width)
        let height = CGFloat(image.height)
        let scale = min(max(size.width, 1) / width, max(size.height, 1) / height, 1)
        return ZStack {
            TransparencyGrid()
            Image(decorative: image, scale: 1)
                .resizable()
                .interpolation(.high)
        }
        .frame(width: width * scale, height: height * scale)
        .overlay(Rectangle().strokeBorder(Color.primary.opacity(0.25), lineWidth: 1))
        .animation(nil, value: image.width)
    }
}
