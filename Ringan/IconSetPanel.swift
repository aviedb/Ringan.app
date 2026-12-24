import SwiftUI
import AppKit

// MARK: - Create icons

/// Loads the selected picture and shows its icons.
struct IconSetPanel: View {
    @EnvironmentObject private var workspace: Workspace
    @State private var artwork: IconArtwork?
    /// The picture `artwork` was made from. While they differ, the new one is still loading.
    @State private var loadedURL: URL?

    var body: some View {
        if let item = workspace.selectedItem, item.kind == .image {
            Group {
                if let artwork {
                    IconSetView(artwork: artwork, name: item.url.deletingPathExtension().lastPathComponent,
                                imageCount: workspace.imageCount, settings: $workspace.icons,
                                resultNote: resultNote(for: item),
                                locked: workspace.isRunning || workspace.hasPendingResults)
                } else if loadedURL == item.url {
                    EmptyStateView(symbol: "eye.slash", title: "No preview for this file",
                                   message: "It couldn't be opened, or it's completely transparent.")
                } else {
                    EmptyStateView(symbol: "photo", title: "Opening the picture…", spinner: true)
                }
            }
            .task(id: item.url) {
                let url = item.url
                let loaded = await Task.detached(priority: .userInitiated) { IconArtwork(url: url, maxPixel: 1024) }.value
                guard !Task.isCancelled else { return }
                artwork = loaded
                loadedURL = url
            }
        } else {
            EmptyStateView(symbol: "photo", title: "Select an image in the list to make icons from it")
        }
    }

    /// "39 files", while the selected picture's icons wait to be copied or saved.
    private func resultNote(for item: ImageItem) -> String? {
        guard workspace.isStaged(item.id), case .done(_, _, _, let note) = item.status else { return nil }
        return note
    }
}

/// The chosen platforms' icons in the middle, drawn by the same code that makes the files, and the settings
/// next to them.
struct IconSetView: View {
    let artwork: IconArtwork
    /// The picture's file name without its extension.
    let name: String
    var imageCount = 1
    @Binding var settings: IconSetSettings
    var resultNote: String? = nil
    /// True during a run and while results wait, so the settings always match them.
    var locked = false

    var body: some View {
        ActionLayout {
            if settings.platforms.isEmpty {
                EmptyStateView(symbol: "square.dashed", title: "Choose at least one platform")
            } else {
                IconSetPreview(artwork: artwork, name: name, settings: settings)
            }
        } inspector: {
            VStack(alignment: .leading, spacing: 20) {
                ImageActionHeader(action: .icons)
                IconSetOptionsView(artwork: artwork, settings: $settings)
                    .disabled(locked)
                notes
            }
        }
    }

    private var notes: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let resultNote {
                Label("\(resultNote) ready. Copy or save the folder below, or Discard it to change a setting.",
                      systemImage: "checkmark.circle.fill")
                    .font(.callout)
                    .foregroundStyle(.green)
                    .fixedSize(horizontal: false, vertical: true)
            } else if !settings.files.isEmpty {
                InspectorNote(imageCount > 1
                              ? "Makes a folder of \(settings.files.count) files for each of the \(imageCount) images."
                              : "Makes \(settings.files.count) files in a folder named “\(name)\(ImageAction.icons.suffix)”.")
            }
            let size = artwork.contentSize
            let needed = settings.neededPixels(for: artwork)
            // A few pixels short can't be seen.
            if max(size.width, size.height) < CGFloat(needed) * 0.95 {
                InspectorNote("The artwork is \(Int(size.width)) × \(Int(size.height)) px\(artwork.isTrimmed ? " without its empty border" : ""), so the largest icons will look soft. Use \(needed) px or more.",
                              symbol: "exclamationmark.triangle")
            }
            if !artwork.isSquare {
                InspectorNote("This picture isn't square, so it's fitted inside the icon without cropping.",
                              symbol: "info.circle")
            }
        }
    }
}

// MARK: - Options

struct IconSetOptionsView: View {
    let artwork: IconArtwork
    @Binding var settings: IconSetSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            InspectorSection(title: "Platforms") {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(IconPlatform.allCases) { platform in
                        Toggle(platform.title, isOn: includes(platform))
                    }
                }
            }

            InspectorSection(title: "Background", trailing: settings.background == nil ? "Automatic" : "Custom") {
                ColorPicker("Color", selection: backgroundColor, supportsOpacity: false)
                    .accessibilityLabel("Background color")
                InspectorNote("Used where an icon can't be transparent. The browser tab icon stays transparent.")
            }

            LabeledSlider(title: "Padding", value: padding, range: IconSetSettings.paddingRange,
                          display: "\(Int(settings.resolvedPadding(for: artwork)))%", low: "Tight", high: "Wide")

            Button("Reset to defaults") {
                settings.background = nil
                settings.padding = nil
            }
            .disabled(settings.background == nil && settings.padding == nil)
        }
    }

    private func includes(_ platform: IconPlatform) -> Binding<Bool> {
        Binding {
            settings.platforms.contains(platform)
        } set: { isOn in
            if isOn { settings.platforms.insert(platform) } else { settings.platforms.remove(platform) }
        }
    }

    private var padding: Binding<Double> {
        Binding { settings.resolvedPadding(for: artwork) } set: { settings.padding = $0 }
    }

    private var backgroundColor: Binding<Color> {
        Binding {
            Color(cgColor: settings.resolvedBackground(for: artwork).cgColor)
        } set: { color in
            guard let c = NSColor(color).usingColorSpace(.sRGB) else { return }
            settings.background = IconColor(red: c.redComponent, green: c.greenComponent, blue: c.blueComponent)
        }
    }
}

// MARK: - The icons, as each platform shows them

private struct IconSetPreview: View {
    let artwork: IconArtwork
    let name: String
    let settings: IconSetSettings

    @Environment(\.displayScale) private var displayScale
    private let iconSize: CGFloat = 88

    var body: some View {
        VStack(spacing: 40) {
            if settings.platforms.contains(.web) {
                tile("Browser tab, actual size") { browserTab }
            }
            HStack(alignment: .top, spacing: 24) {
                // A website saved to the Home Screen looks just like an iPhone app, so one icon stands for both.
                if settings.platforms.contains(.iOS) || settings.platforms.contains(.web) {
                    tile(settings.platforms.contains(.iOS) ? IconPlatform.iOS.title : "Home Screen") {
                        icon(.square, size: iconSize)
                            .clipShape(RoundedRectangle(cornerRadius: iconSize * 0.225, style: .continuous))
                    }
                }
                if settings.platforms.contains(.mac) {
                    tile(IconPlatform.mac.title) { icon(.mac, size: iconSize) }
                }
                if settings.platforms.contains(.android) {
                    tile(IconPlatform.android.title) {
                        // The phone shows the middle 72 of 108 units, here cut to a circle.
                        icon(.adaptive, size: iconSize * 1.5)
                            .frame(width: iconSize, height: iconSize)
                            .clipShape(Circle())
                    }
                }
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func tile<Icon: View>(_ caption: String, @ViewBuilder icon: () -> Icon) -> some View {
        VStack(spacing: 10) {
            icon()
                .shadow(color: .black.opacity(0.18), radius: 4, x: 0, y: 1)
            Text(caption)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(caption) icon preview")
    }

    @ViewBuilder
    private func icon(_ layout: IconLayout, size: CGFloat) -> some View {
        if let image = IconRenderer.render(artwork, layout: layout, pixels: Int((size * displayScale).rounded()),
                                           settings: settings) {
            Image(decorative: image, scale: displayScale)
                .resizable()
                .frame(width: size, height: size)
        }
    }

    private var browserTab: some View {
        HStack(spacing: 8) {
            icon(.favicon, size: 16)
            Text(name)
                .font(.caption)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 8)
            Image(systemName: "xmark")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 12)
        .frame(width: 220, height: 34)
        .cardSurface(radius: 9)
    }
}

// MARK: - Previews

#if DEBUG
/// Stand-in pictures, drawn here so the previews need no files.
enum IconSetSamples {
    /// A logo on a transparent background.
    static let logo = make(width: 1024, height: 1024) { context in
        context.setFillColor(CGColor(srgbRed: 0.10, green: 0.48, blue: 0.42, alpha: 1))
        context.fillEllipse(in: CGRect(x: 112, y: 112, width: 800, height: 800))
        context.setBlendMode(.clear)
        context.fillEllipse(in: CGRect(x: 420, y: 330, width: 560, height: 560))
    }

    /// The same logo in white.
    static let whiteLogo = make(width: 1024, height: 1024) { context in
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fillEllipse(in: CGRect(x: 112, y: 112, width: 800, height: 800))
        context.setBlendMode(.clear)
        context.fillEllipse(in: CGRect(x: 420, y: 330, width: 560, height: 560))
    }

    /// A finished square icon with no transparency.
    static let square = make(width: 1024, height: 1024) { context in
        context.setFillColor(CGColor(srgbRed: 0.16, green: 0.20, blue: 0.36, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 1024, height: 1024))
        context.setFillColor(CGColor(srgbRed: 0.98, green: 0.76, blue: 0.35, alpha: 1))
        context.fillEllipse(in: CGRect(x: 262, y: 262, width: 500, height: 500))
    }

    /// Small and wide, so both notes show.
    static let wide = make(width: 420, height: 180) { context in
        context.setFillColor(CGColor(srgbRed: 0.78, green: 0.25, blue: 0.22, alpha: 1))
        context.fillEllipse(in: CGRect(x: 0, y: 0, width: 180, height: 180))
        context.fill(CGRect(x: 210, y: 0, width: 60, height: 180))
        context.fill(CGRect(x: 300, y: 0, width: 120, height: 180))
    }

    private static func make(width: Int, height: Int, draw: (CGContext) -> Void) -> IconArtwork {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        draw(context)
        return IconArtwork(context.makeImage()!)!
    }
}

struct IconSetPreviewHost: View {
    let artwork: IconArtwork
    var name = "logo"
    @State var settings = IconSetSettings(platforms: Set(IconPlatform.allCases))

    var body: some View {
        IconSetView(artwork: artwork, name: name, settings: $settings)
    }
}

#Preview("All platforms", traits: .fixedLayout(width: 860, height: 600)) {
    IconSetPreviewHost(artwork: IconSetSamples.logo)
}
#Preview("All platforms · Dark", traits: .fixedLayout(width: 860, height: 600)) {
    IconSetPreviewHost(artwork: IconSetSamples.logo).preferredColorScheme(.dark)
}
#Preview("First use, web only", traits: .fixedLayout(width: 860, height: 600)) {
    IconSetPreviewHost(artwork: IconSetSamples.logo, settings: IconSetSettings())
}
#Preview("White logo", traits: .fixedLayout(width: 860, height: 600)) {
    IconSetPreviewHost(artwork: IconSetSamples.whiteLogo)
}
#Preview("Square picture", traits: .fixedLayout(width: 860, height: 600)) {
    IconSetPreviewHost(artwork: IconSetSamples.square, name: "app-icon")
}
#Preview("Small and wide", traits: .fixedLayout(width: 860, height: 600)) {
    IconSetPreviewHost(artwork: IconSetSamples.wide, name: "wordmark")
}
#Preview("No platform", traits: .fixedLayout(width: 860, height: 600)) {
    IconSetPreviewHost(artwork: IconSetSamples.logo, settings: IconSetSettings(platforms: []))
}
#Preview("Narrow window", traits: .fixedLayout(width: 520, height: 700)) {
    IconSetPreviewHost(artwork: IconSetSamples.logo)
}
#endif
