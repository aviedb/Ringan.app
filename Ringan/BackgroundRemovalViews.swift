import SwiftUI
import AppKit

// MARK: - Remove background: options panel

/// Shown when "Remove background" is chosen. The model is an optional download, so this is where it is offered,
/// installed and (once ready) confirmed. After a run, every setting here updates the picture live: the model ran
/// once, and the settings only change what is done with its result.
struct RemoveBackgroundPanel: View {
    @EnvironmentObject private var model: BackgroundModelStore
    @EnvironmentObject private var workspace: Workspace

    var body: some View {
        ActionLayout {
            CutoutCanvas(hint: model.isInstalled
                         ? "Run the action to see the cutout, then fine-tune it on the right."
                         : "Download the model in the panel on the right to get started.")
        } inspector: {
            VStack(alignment: .leading, spacing: 20) {
                ImageActionHeader(action: .removeBackground)
                BackgroundModelCard()

                if model.isInstalled {
                    if workspace.hasPendingResults {
                        InspectorNote("Changes show on the picture right away. The files are updated when you copy or save them.",
                                      symbol: "wand.and.stars")
                    }
                    CutoutOptionsView(settings: $workspace.backgroundRemoval)
                        .disabled(workspace.isRunning)
                }

                InspectorSection(title: "Good to know") {
                    VStack(alignment: .leading, spacing: 8) {
                        InspectorNote("Runs on your Mac, so your images are never uploaded.", symbol: "lock")
                        InspectorNote("Results are PNG, so see-through areas stay see-through.", symbol: "photo")
                        InspectorNote("The model runs once per image. Changing a setting afterwards is instant.",
                                      symbol: "bolt")
                        InspectorNote("Pasting a result into another app keeps the transparency.", symbol: "doc.on.clipboard")
                    }
                }

                Text("Built with DINOv3. Uses the withoutBG Open Weights model.")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
        .onAppear {
            model.refresh()
            if model.isInstalled { BackgroundRemovalEngine.shared.preload() }
        }
    }
}

// MARK: - Options

struct CutoutOptionsView: View {
    @Binding var settings: BackgroundRemovalSettings

    private let threeColumns = [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6),
                                GridItem(.flexible(), spacing: 6)]
    private let fourColumns = [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6),
                               GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)]

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            InspectorSection(title: "Edges", trailing: settings.edgeStyle.title) {
                LazyVGrid(columns: threeColumns, spacing: 6) {
                    ForEach(CutoutEdgeStyle.allCases) { style in
                        ChipButton(label: style.title, selected: settings.edgeStyle == style) {
                            settings.edgeStyle = style
                        }
                        .help(style.help)
                    }
                }
                Text(settings.edgeStyle.help)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            LabeledSlider(title: "Shrink / grow edge", value: $settings.edgeShift,
                          range: BackgroundRemovalSettings.shiftRange,
                          display: shiftText, low: "Shrink", high: "Grow")
            LabeledSlider(title: "Feather", value: $settings.feather,
                          range: BackgroundRemovalSettings.featherRange,
                          display: settings.feather == 0 ? "None" : "\(Int(settings.feather))",
                          low: "Sharp", high: "Soft")

            VStack(alignment: .leading, spacing: 10) {
                option("Remove stray bits", isOn: $settings.removeStrayBits,
                       note: "Clears small specks left in the background.")
                option("Clean edge colors", isOn: $settings.cleanEdgeColors,
                       note: "Takes the old background's color out of the edge, such as a green fringe.")
                option("High-detail edges", isOn: $settings.highDetailEdges,
                       note: "Follows hair and fur more closely on large photos. A little slower.")
            }

            InspectorSection(title: "Background", trailing: settings.background.title) {
                LazyVGrid(columns: fourColumns, spacing: 6) {
                    ForEach(CutoutBackground.allCases) { background in
                        ChipButton(label: background.title, selected: settings.background == background) {
                            settings.background = background
                        }
                    }
                }
                if settings.background == .color {
                    ColorPicker("Background color", selection: colorBinding, supportsOpacity: false)
                }
                if settings.background == .blur {
                    Text("A blurred copy of the original background, for a portrait look.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            InspectorSection(title: "Size") {
                option("Trim to subject", isOn: $settings.trimToSubject,
                       note: "Crops away the empty space around the subject.")
                if settings.trimToSubject {
                    LabeledSlider(title: "Padding", value: $settings.trimPadding,
                                  range: BackgroundRemovalSettings.paddingRange,
                                  display: settings.trimPadding == 0 ? "None" : "\(Int(settings.trimPadding))%",
                                  low: "Tight", high: "Roomy")
                }
            }

            Button("Reset to defaults") {
                withAnimation(.smooth(duration: 0.2)) { settings = BackgroundRemovalSettings() }
            }
            .disabled(settings == BackgroundRemovalSettings())
        }
    }

    private var shiftText: String {
        let value = Int(settings.edgeShift)
        if value == 0 { return "None" }
        return value > 0 ? "+\(value)" : "−\(-value)"
    }

    private func option(_ title: String, isOn: Binding<Bool>, note: String) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(note)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .toggleStyle(.checkbox)
    }

    private var colorBinding: Binding<Color> {
        Binding(
            get: {
                Color(.sRGB, red: settings.color.red, green: settings.color.green, blue: settings.color.blue)
            },
            set: { color in
                guard let rgb = NSColor(color).usingColorSpace(.sRGB) else { return }
                settings.color = CutoutColor(red: Double(rgb.redComponent), green: Double(rgb.greenComponent),
                                             blue: Double(rgb.blueComponent))
            })
    }
}

// MARK: - Canvas

/// How the cutout is shown. Only changes the view, never the file.
enum CutoutViewMode: String, CaseIterable, Identifiable {
    case compare, cutout, mask
    var id: String { rawValue }
    var title: String {
        switch self {
        case .compare: return "Compare"
        case .cutout: return "Cutout"
        case .mask: return "Mask"
        }
    }
}

/// What shows through the see-through parts while looking at the cutout. A halo hides on a checkerboard but
/// stands out on black, so it helps to switch. Only changes the view, never the file.
enum CutoutBackdrop: String, CaseIterable, Identifiable {
    case checkerboard, white, black
    var id: String { rawValue }
    var title: String {
        switch self {
        case .checkerboard: return "Checkerboard"
        case .white: return "White"
        case .black: return "Black"
        }
    }
}

/// The selected image: the original until it has a waiting result, then the live cutout (made from the kept matte
/// with the current settings), with Compare / Cutout / Mask views, a backdrop and zoom.
struct CutoutCanvas: View {
    @EnvironmentObject private var workspace: Workspace
    let hint: String

    @State private var mode: CutoutViewMode = .compare
    @AppStorage("cutoutBackdrop") private var backdrop: CutoutBackdrop = .checkerboard
    @State private var zoom: CGFloat = 1

    static let zoomSteps: [CGFloat] = [1, 1.5, 2, 3, 4, 6, 8]

    var body: some View {
        if let item = workspace.selectedItem, item.kind == .image,
           workspace.isStaged(item.id), case .done = item.status {
            VStack(spacing: 12) {
                CutoutPreview(url: item.url,
                              pixelSize: item.pixelSize,
                              settings: workspace.backgroundRemoval,
                              mode: mode,
                              backdrop: backdrop,
                              zoom: $zoom)
                    .id(item.id)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                viewControls
                CanvasInfoBar(item: item, extra: [])
                Text(caption)
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            .padding(24)
            .background(zoomShortcuts)
        } else {
            ImageCanvas(hint: hint)
        }
    }

    private var caption: String {
        switch mode {
        case .compare: return "Drag across the picture to compare. Double-click to center the divider. ⌘+ and ⌘− zoom."
        case .cutout: return "The result as it will be saved. ⌘+ and ⌘− zoom in on the edges."
        case .mask: return "White is kept, black is removed, gray is partly see-through."
        }
    }

    private var viewControls: some View {
        HStack(spacing: 14) {
            Picker("View", selection: $mode) {
                ForEach(CutoutViewMode.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()

            if mode != .mask && workspace.backgroundRemoval.isTransparent {
                HStack(spacing: 6) {
                    ForEach(CutoutBackdrop.allCases) { option in
                        backdropButton(option)
                    }
                }
            }

            HStack(spacing: 4) {
                Button { stepZoom(-1) } label: { Image(systemName: "minus.magnifyingglass") }
                    .disabled(zoom <= 1)
                    .help("Zoom out (⌘−)")
                Button {
                    withAnimation(.smooth(duration: 0.2)) { zoom = 1 }
                } label: {
                    Text(zoom == 1 ? "Fit" : zoomText)
                        .monospacedDigit()
                        .frame(minWidth: 34)
                }
                .help("Fit the picture in the window")
                Button { stepZoom(1) } label: { Image(systemName: "plus.magnifyingglass") }
                    .disabled(zoom >= Self.zoomSteps.last!)
                    .help("Zoom in (⌘+)")
            }
            .buttonStyle(.borderless)
        }
        .font(.system(size: 12, weight: .medium))
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .floatingSurface(in: Capsule())
    }

    private var zoomText: String {
        zoom == zoom.rounded() ? "\(Int(zoom))×" : String(format: "%.1f×", Double(zoom))
    }

    private func backdropButton(_ option: CutoutBackdrop) -> some View {
        let selected = backdrop == option
        return Button {
            backdrop = option
        } label: {
            CutoutBackdropView(backdrop: option, cell: 4)
                .frame(width: 16, height: 16)
                .clipShape(Circle())
                .overlay(Circle().strokeBorder(Color.primary.opacity(0.25)))
                .padding(2)
                .overlay(Circle().strokeBorder(selected ? Color.accentColor : .clear, lineWidth: 2))
        }
        .buttonStyle(.plain)
        .help("Show on \(option.title.lowercased())")
        .accessibilityLabel("Backdrop: \(option.title)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func stepZoom(_ direction: Int) {
        let steps = Self.zoomSteps
        let next: CGFloat?
        if direction > 0 {
            next = steps.first { $0 > zoom + 0.01 }
        } else {
            next = steps.last { $0 < zoom - 0.01 }
        }
        if let next { withAnimation(.smooth(duration: 0.2)) { zoom = next } }
    }

    /// ⌘+ (also ⌘=) and ⌘−, only while this canvas is showing.
    private var zoomShortcuts: some View {
        ZStack {
            Button("") { stepZoom(1) }.keyboardShortcut("=", modifiers: .command)
            Button("") { stepZoom(1) }.keyboardShortcut("+", modifiers: .command)
            Button("") { stepZoom(-1) }.keyboardShortcut("-", modifiers: .command)
        }
        .frame(width: 0, height: 0)
        .opacity(0)
        .accessibilityHidden(true)
    }
}

struct CutoutBackdropView: View {
    let backdrop: CutoutBackdrop
    var cell: CGFloat = 12

    var body: some View {
        switch backdrop {
        case .checkerboard: TransparencyGrid(cell: cell)
        case .white: Color.white
        case .black: Color.black
        }
    }
}

/// Draws the live cutout. The original and the kept matte are loaded once; every settings change redraws
/// with `MatteRefiner`, the same code that writes the file, at a size that suits the screen and the zoom.
private struct CutoutPreview: View {
    let url: URL
    let pixelSize: CGSize?
    let settings: BackgroundRemovalSettings
    let mode: CutoutViewMode
    let backdrop: CutoutBackdrop
    @Binding var zoom: CGFloat

    @State private var source: CGImage?
    @State private var matte: CGImage?
    @State private var refined: RefinedCutout?
    @State private var failed: String?
    @State private var split: CGFloat = 0.5
    @State private var pinchStart: CGFloat?

    private struct SourceKey: Equatable {
        let url: URL
        let maxPixel: Int
    }

    private struct RenderKey: Equatable {
        let source: ObjectIdentifier?
        let matte: ObjectIdentifier?
        let settings: BackgroundRemovalSettings
    }

    /// Bigger previews when zoomed in, so edges stay sharp, but never bigger than the picture.
    private var previewPixels: Int {
        let longSide = Int(max(pixelSize?.width ?? 1400, pixelSize?.height ?? 1400))
        let wanted = zoom <= 1 ? 1400 : min(4096, Int(1400 * zoom))
        return max(256, min(longSide, wanted))
    }

    var body: some View {
        GeometryReader { geometry in
            Group {
                if let refined, let source {
                    zoomable(refined: refined, source: source, in: geometry.size)
                } else if let failed {
                    EmptyStateView(symbol: "eye.slash", title: "No preview", message: failed)
                } else {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
        .task(id: SourceKey(url: url, maxPixel: previewPixels)) {
            let size = previewPixels
            let box = await Task.detached(priority: .userInitiated) {
                SendableBox(value: ImagePreview.cgImage(url: url, maxPixel: size))
            }.value
            guard !Task.isCancelled else { return }
            if let image = box.value { source = image } else if source == nil { failed = "This image couldn't be read." }
        }
        .task(id: url) {
            if let cached = BackgroundRemovalEngine.shared.cachedMatte(for: url) {
                matte = cached
                return
            }
            do {
                matte = try await BackgroundRemovalEngine.shared.matte(for: url)
            } catch {
                failed = error.localizedDescription
            }
        }
        // A newer change cancels an older redraw that hasn't finished.
        .task(id: RenderKey(source: source.map(ObjectIdentifier.init),
                            matte: matte.map(ObjectIdentifier.init),
                            settings: settings)) {
            guard let source, let matte else { return }
            let settings = settings
            let box = await Task.detached(priority: .userInitiated) {
                SendableBox(value: MatteRefiner.render(original: source, matte: matte, settings: settings))
            }.value
            guard !Task.isCancelled else { return }
            if let result = box.value { refined = result }
        }
    }

    // MARK: Layout and zoom

    private func zoomable(refined: RefinedCutout, source: CGImage, in bounds: CGSize) -> some View {
        let natural = pixelSize ?? CGSize(width: source.width, height: source.height)
        let fit = fittedSize(for: natural, in: bounds)
        let size = CGSize(width: fit.width * zoom, height: fit.height * zoom)

        return ScrollView([.horizontal, .vertical]) {
            picture(refined: refined, source: source, size: size)
                .frame(width: size.width, height: size.height)
                .frame(minWidth: bounds.width, minHeight: bounds.height)
        }
        .scrollIndicators(zoom > 1 ? .automatic : .hidden)
        .scrollDisabled(zoom <= 1)
        .gesture(
            MagnifyGesture()
                .onChanged { value in
                    let start = pinchStart ?? zoom
                    if pinchStart == nil { pinchStart = zoom }
                    zoom = min(CutoutCanvas.zoomSteps.last!, max(1, start * value.magnification))
                }
                .onEnded { _ in pinchStart = nil })
    }

    @ViewBuilder
    private func picture(refined: RefinedCutout, source: CGImage, size: CGSize) -> some View {
        let content = ZStack(alignment: .topLeading) {
            switch mode {
            case .compare:
                compare(refined: refined, source: source, size: size)
            case .cutout:
                if settings.isTransparent { CutoutBackdropView(backdrop: backdrop) }
                Image(decorative: refined.image, scale: 1).resizable().interpolation(.high)
            case .mask:
                Image(decorative: refined.mask, scale: 1).resizable().interpolation(.high)
            }
            trimOverlay(refined: refined, size: size)
        }
        .frame(width: size.width, height: size.height)
        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        .shadow(color: .black.opacity(0.18), radius: 10, x: 0, y: 3)

        if mode == .compare {
            content
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { drag in
                            split = min(max(drag.location.x / max(size.width, 1), 0), 1)
                        })
                .onTapGesture(count: 2) {
                    withAnimation(.smooth(duration: 0.25)) { split = 0.5 }
                }
                .pointerCursor()
                .accessibilityElement()
                .accessibilityLabel("Before and after comparison")
                .accessibilityValue("\(Int((1 - split) * 100)) percent of the result shown")
                .accessibilityAdjustableAction { direction in
                    switch direction {
                    case .increment: split = max(0, split - 0.1)
                    case .decrement: split = min(1, split + 0.1)
                    @unknown default: break
                    }
                }
        } else {
            content
                .accessibilityElement()
                .accessibilityLabel(mode == .mask ? "Cutout mask" : "Cutout")
        }
    }

    @ViewBuilder
    private func compare(refined: RefinedCutout, source: CGImage, size: CGSize) -> some View {
        let x = size.width * split
        if settings.isTransparent { CutoutBackdropView(backdrop: backdrop) }
        // Each side is masked to its own half, so the original never shows through the cutout's see-through parts.
        Image(decorative: source, scale: 1)
            .resizable()
            .interpolation(.high)
            .mask(alignment: .leading) { Color.black.frame(width: x) }
        Image(decorative: refined.image, scale: 1)
            .resizable()
            .interpolation(.high)
            .mask(alignment: .leading) {
                HStack(spacing: 0) {
                    Color.clear.frame(width: x)
                    Color.black
                }
            }
        Rectangle()
            .fill(Color.white)
            .frame(width: 2, height: size.height)
            .shadow(color: .black.opacity(0.4), radius: 2)
            .offset(x: x - 1)
        Image(systemName: "chevron.left.chevron.right")
            .font(.system(size: 11, weight: .bold))
            .foregroundStyle(.primary)
            .frame(width: 30, height: 30)
            .floatingSurface(in: Circle())
            .offset(x: x - 15, y: size.height / 2 - 15)
        HStack {
            label("Before")
            Spacer()
            label("After")
        }
        .padding(10)
        .frame(width: size.width)
    }

    /// With "Trim to subject" on, the part that will be cut off is dimmed and the kept part outlined, so the
    /// preview keeps lining up with the original.
    @ViewBuilder
    private func trimOverlay(refined: RefinedCutout, size: CGSize) -> some View {
        if let rect = refined.trimRect, refined.image.width > 0, refined.image.height > 0 {
            let sx = size.width / CGFloat(refined.image.width)
            let sy = size.height / CGFloat(refined.image.height)
            let kept = CGRect(x: rect.minX * sx, y: rect.minY * sy, width: rect.width * sx, height: rect.height * sy)
            ZStack(alignment: .topLeading) {
                Path { path in
                    path.addRect(CGRect(origin: .zero, size: size))
                    path.addRect(kept)
                }
                .fill(Color.black.opacity(0.45), style: FillStyle(eoFill: true))
                Rectangle()
                    .strokeBorder(Color.white.opacity(0.9), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                    .frame(width: kept.width, height: kept.height)
                    .offset(x: kept.minX, y: kept.minY)
            }
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .allowsHitTesting(false)
        }
    }

    private func label(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .floatingSurface(in: Capsule())
    }
}

// MARK: - The download card

/// Offers the model download, shows its progress, and confirms when it is ready.
struct BackgroundModelCard: View {
    @EnvironmentObject private var model: BackgroundModelStore

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let step = model.step {
                installing(step)
            } else if model.isInstalled {
                ready
            } else {
                needsDownload
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface()
    }

    private var needsDownload: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("One-time download needed", systemImage: "arrow.down.circle")
                .font(.headline)
            Text("Ringan stays small and fast until you need this tool. Download the model once (\(formatBytes(ModelManifest.builtIn.sizeBytes))) and it installs itself. After that, Remove background works offline.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let message = model.errorMessage {
                Text(message)
                    .font(.callout)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            Button {
                model.install()
            } label: {
                Label(model.errorMessage == nil ? "Download model" : "Try again",
                      systemImage: "arrow.down.to.line")
                    .frame(minWidth: 160)
            }
            .primaryButtonStyle()
            .controlSize(.large)
        }
    }

    private var ready: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.title2)
                    .foregroundStyle(.green)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Model ready").font(.headline)
                    Text(readySubtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            if let message = model.errorMessage {
                Text(message)
                    .font(.callout)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
        }
    }

    private var readySubtitle: String {
        if let record = model.record, record.diskBytes > 0 {
            return "Installed on this Mac · \(formatBytes(record.diskBytes))"
        }
        return "Installed on this Mac"
    }

    private func installing(_ step: InstallStep) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(step.phase.title).font(.headline)
            if let fraction = step.fraction {
                ProgressView(value: fraction)
                    .progressViewStyle(.linear)
                Text("\(Int((fraction * 100).rounded()))%")
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            } else {
                ProgressView()
                    .progressViewStyle(.linear)
            }
            if step.phase == .checking || step.phase == .downloading {
                Button("Cancel") { model.cancelInstall() }
            }
            Text("Keep Ringan open until this finishes.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: - Settings ▸ Models

struct BackgroundModelSettingsTab: View {
    @EnvironmentObject private var model: BackgroundModelStore
    @State private var confirmRemove = false

    private var statusText: String {
        if let step = model.step { return step.phase.title }
        return model.isInstalled ? "Installed" : "Not installed"
    }

    private var statusColor: Color {
        if model.step != nil { return .secondary }
        return model.isInstalled ? .green : .secondary
    }

    var body: some View {
        Form {
            Section {
                LabeledContent("Model") {
                    Text("withoutBG Open Weights")
                }
                LabeledContent("Status") {
                    Text(statusText).foregroundStyle(statusColor)
                }
                if model.isInstalled, let record = model.record {
                    LabeledContent("Version") { Text(record.version) }
                    if record.diskBytes > 0 {
                        LabeledContent("Disk space") { Text(formatBytes(record.diskBytes)) }
                    }
                }
                if model.isInstalled || model.cacheBytes > 0 {
                    LabeledContent("Cache") {
                        HStack(spacing: 10) {
                            Text(model.cacheBytes > 0 ? formatBytes(model.cacheBytes) : "Empty")
                                .foregroundStyle(.secondary)
                            Button("Clear cache") { model.clearCache() }
                                .disabled(model.cacheBytes == 0 || model.isBusy)
                        }
                    }
                }

                if let step = model.step {
                    if let fraction = step.fraction {
                        ProgressView(value: fraction)
                    } else {
                        ProgressView().progressViewStyle(.linear)
                    }
                    if step.phase == .checking || step.phase == .downloading {
                        Button("Cancel") { model.cancelInstall() }
                    }
                } else {
                    actions
                }

                if let message = model.errorMessage {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .textSelection(.enabled)
                }
            } header: {
                Text("Remove background")
            } footer: {
                Text("This tool is an optional download (\(formatBytes(ModelManifest.builtIn.sizeBytes))), so Ringan stays small until you need it. It is the only thing Ringan ever downloads. After that, background removal works offline. It is stored in ~/Library/Application Support/Ringan/Models. Using it also builds up a cache, because macOS keeps prepared copies of the model. Clearing the cache is safe: the model stays installed, and the next background removal is just slower while your Mac prepares the model again.")
            }

            Section {
                HStack(spacing: 14) {
                    Link("withoutBG Open Weights license",
                         destination: URL(string: "https://withoutbg.com/open-weights-model/license")!)
                    Link("DINOv3 license",
                         destination: URL(string: "https://ai.meta.com/resources/models-and-libraries/dinov3-license/")!)
                }
                if model.isInstalled {
                    Button("Open the license notices that came with the model") { model.openLicenses() }
                }
            } header: {
                Text("About the model")
            } footer: {
                Text("Built with DINOv3. The model was developed by withoutBG using components from Meta DINOv3, Depth Anything V2 and IS-Net. The full notices are included in the download.")
            }
        }
        .formStyle(.grouped)
        .onAppear { model.refresh() }
        .confirmationDialog("Remove the Remove background model?",
                            isPresented: $confirmRemove,
                            titleVisibility: .visible) {
            Button("Remove model", role: .destructive) { model.remove() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This frees its disk space. You can download it again whenever you need it.")
        }
    }

    @ViewBuilder
    private var actions: some View {
        if model.isInstalled {
            HStack(spacing: 10) {
                Button("Show in Finder") { model.revealInFinder() }
                Button("Download again") { model.install() }
                Button("Remove…", role: .destructive) { confirmRemove = true }
            }
        } else {
            Button {
                model.install()
            } label: {
                Label("Download model", systemImage: "arrow.down.to.line")
            }
            .primaryButtonStyle()
        }
    }
}
