import SwiftUI
import AppKit

private let numberFormat = FloatingPointFormatStyle<Double>.number.grouping(.never)

// MARK: - Main PDF panel

struct PDFMainPanel: View {
    @EnvironmentObject private var workspace: Workspace

    var body: some View {
        if let action = workspace.pdfAction {
            VStack(spacing: 0) {
                PDFActionTabs(current: action)
                Divider()
                panel(for: action)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        } else {
            PDFActionGrid()
        }
    }

    @ViewBuilder
    private func panel(for action: PDFAction) -> some View {
        switch action {
        case .optimize: PDFOptimizePanel()
        case .compress: PDFCompressPanel()
        case .toImages: PDFToImagesPanel()
        case .merge: PDFMergePanel()
        }
    }
}

private struct PDFActionGrid: View {
    @EnvironmentObject private var workspace: Workspace
    private let columns = [GridItem(.adaptive(minimum: 250), spacing: 14)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("What do you want to do with the PDF?")
                    .font(.title.weight(.semibold))
                LazyVGrid(columns: columns, alignment: .leading, spacing: 14) {
                    ForEach(PDFAction.allCases) { action in
                        Button {
                            workspace.choosePDF(action)
                        } label: {
                            HStack(alignment: .top, spacing: 14) {
                                Image(systemName: action.symbol)
                                    .font(.title)
                                    .frame(width: 36)
                                    .foregroundStyle(Color.accentColor)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(action.title).font(.headline)
                                    Text(action.subtitle)
                                        .font(.callout)
                                        .foregroundStyle(.secondary)
                                        .multilineTextAlignment(.leading)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(16)
                            .frame(maxWidth: .infinity, minHeight: 100, alignment: .topLeading)
                            .background(Color(nsColor: .controlBackgroundColor))
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.primary.opacity(0.08)))
                            .contentShape(RoundedRectangle(cornerRadius: 14))
                        }
                        .buttonStyle(AppButtonStyle(.card))
                    }
                }
            }
            .padding(28)
        }
    }
}

private struct PDFActionTabs: View {
    let current: PDFAction
    @EnvironmentObject private var workspace: Workspace

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(PDFAction.allCases) { action in
                    ChipButton(label: action.title, symbol: action.symbol, selected: action == current) {
                        workspace.choosePDF(action)
                    }
                    .disabled(workspace.isRunning || workspace.hasPendingResults)
                }
            }
            .padding(12)
        }
    }
}

// MARK: - Smart optimize

struct PDFOptimizePanel: View {
    @EnvironmentObject private var workspace: Workspace

    var body: some View {
        PanelContainer(title: "Smart optimize",
                       subtitle: "Makes the PDF smaller without changing its pages, using qpdf for lossless cleanup and Ghostscript for image re-compression.") {
            VStack(alignment: .leading, spacing: 6) {
                Text("Strength").font(.headline)
                Picker("", selection: $workspace.pdfOptimize.level) {
                    Text("Balanced").tag(OptimizeLevel.balanced)
                    Text("Aggressive").tag(OptimizeLevel.aggressive)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 340)

                Text(levelDescription)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Toggle("Remove metadata", isOn: $workspace.pdfOptimize.stripMetadata)

            if ExternalTool.gs == nil || ExternalTool.qpdf == nil {
                Label("Install the PDF tools once in Terminal:  brew install ghostscript qpdf",
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.orange)
                    .textSelection(.enabled)
            }
        }
    }

    private var levelDescription: String {
        switch workspace.pdfOptimize.level {
        case .aggressive: return "Aggressive makes the smallest file, best for screen viewing."
        default: return "Balanced keeps text sharp and reduces image quality moderately."
        }
    }
}

// MARK: - Compress to size

struct PDFCompressPanel: View {
    @EnvironmentObject private var workspace: Workspace

    private let presets: [(String, Double, SizeUnit)] = [
        ("500 KB", 500, .kb), ("1 MB", 1, .mb), ("2 MB", 2, .mb),
        ("5 MB", 5, .mb), ("10 MB", 10, .mb), ("25 MB", 25, .mb)
    ]

    var body: some View {
        PanelContainer(title: "Compress to a target size",
                       subtitle: "Each PDF is re-compressed so it lands just under the size you choose.") {
            HStack(spacing: 10) {
                Text("Make each PDF under")
                TextField("", value: $workspace.pdfCompress.amount, format: numberFormat)
                    .frame(width: 90)
                    .multilineTextAlignment(.trailing)
                    .textFieldStyle(.roundedBorder)
                Picker("", selection: $workspace.pdfCompress.unit) {
                    ForEach(SizeUnit.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 110)
            }

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 76), spacing: 8)], alignment: .leading, spacing: 8) {
                ForEach(presets, id: \.0) { preset in
                    Button {
                        workspace.pdfCompress.amount = preset.1
                        workspace.pdfCompress.unit = preset.2
                    } label: {
                        Text(preset.0).frame(maxWidth: .infinity)
                    }
                    .buttonStyle(AppButtonStyle(.bordered))
                }
            }
            .frame(maxWidth: 420)

            Toggle("Remove metadata", isOn: $workspace.pdfCompress.stripMetadata)

            Text("It tries higher quality first and steps image resolution down only as far as needed. PDFs already under the target are left alone. MB means 1,000,000 bytes.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - PDF to images

struct PDFToImagesPanel: View {
    @EnvironmentObject private var workspace: Workspace
    private let columns = [GridItem(.adaptive(minimum: 84), spacing: 8)]

    var body: some View {
        PanelContainer(title: "PDF to images",
                       subtitle: "Every page is saved as its own image, in any image format you choose.") {
            VStack(alignment: .leading, spacing: 8) {
                Text("Image format").font(.headline)
                LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
                    ForEach(workspace.convertChoices, id: \.self) { ext in
                        ChipButton(label: ext.uppercased(),
                                   selected: !workspace.pdfToImages.format.useOther && workspace.pdfToImages.format.target == ext) {
                            workspace.pdfToImages.format.target = ext
                            workspace.pdfToImages.format.useOther = false
                        }
                    }
                    ChipButton(label: "Other…", selected: workspace.pdfToImages.format.useOther) {
                        workspace.pdfToImages.format.useOther = true
                    }
                }
                if workspace.pdfToImages.format.useOther {
                    TextField("Extension, e.g. jp2", text: $workspace.pdfToImages.format.otherExtension)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 220)
                }
                if ImageFiles.lossyOutputs.contains(workspace.pdfToImages.resolvedExtension) {
                    HStack {
                        Text("Quality")
                        WholeNumberSlider(value: $workspace.pdfToImages.format.quality, range: 30...100)
                            .frame(width: 220)
                        Text("\(Int(workspace.pdfToImages.format.quality))")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Resolution").font(.headline)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 90), spacing: 8)], alignment: .leading, spacing: 8) {
                    ForEach([72, 150, 200, 300], id: \.self) { dpi in
                        ChipButton(label: "\(dpi) dpi", selected: Int(workspace.pdfToImages.dpi) == dpi) {
                            workspace.pdfToImages.dpi = Double(dpi)
                        }
                    }
                }
                Text("Higher DPI gives larger, sharper images. 150 dpi is good for screens; 300 dpi for print.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Text("Pages are saved next to the original, named like `document_page-001.\(workspace.pdfToImages.resolvedExtension)`. PNG is lossless; other formats are made with ImageMagick.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Merge & organize

struct PDFMergePanel: View {
    @EnvironmentObject private var workspace: Workspace

    var body: some View {
        MergeContent(session: workspace.mergeSession)
    }
}

private struct MergeContent: View {
    @EnvironmentObject private var workspace: Workspace
    @ObservedObject var session: MergeSession

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Merge & organize PDFs")
                        .font(.title2.weight(.semibold))
                    Text("Drag a cover to move a whole file. Expand a file to rearrange its pages, or drag a page into another file. Each file keeps its own outline color.")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if workspace.pdfCount < 2 {
                    Label("Add at least two PDFs to merge them.", systemImage: "info.circle")
                        .foregroundStyle(.secondary)
                }

                if session.blocks.isEmpty {
                    Text("No PDFs loaded.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach($session.blocks) { $block in
                        MergeBlockView(block: $block, session: session)
                    }
                }

                if ExternalTool.qpdf == nil {
                    Label("Install qpdf once in Terminal:  brew install qpdf",
                          systemImage: "exclamationmark.triangle.fill")
                        .font(.callout)
                        .foregroundStyle(.orange)
                        .textSelection(.enabled)
                }
            }
            .padding(28)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct MergeBlockView: View {
    @Binding var block: MergeBlock
    @ObservedObject var session: MergeSession

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Button {
                    block.isExpanded.toggle()
                } label: {
                    Image(systemName: block.isExpanded ? "chevron.down" : "chevron.right")
                        .frame(width: 18)
                }
                .buttonStyle(.plain)
                .help(block.isExpanded ? "Hide pages" : "Show pages")

                cover

                VStack(alignment: .leading, spacing: 2) {
                    Text(block.url.lastPathComponent)
                        .font(.headline)
                        .lineLimit(1)
                    Text("\(block.pages.count) \(block.pages.count == 1 ? "page" : "pages")")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "line.3.horizontal")
                    .foregroundStyle(.tertiary)
                    .help("Drag to reorder this file")
            }
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: 12)
                    .fill(session.color(for: block.colorIndex).opacity(0.08))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(session.color(for: block.colorIndex), lineWidth: 2)
            )
            .contentShape(RoundedRectangle(cornerRadius: 12))
            .draggable(MergeSession.dragPayload(.block(block.id)))
            .dropDestination(for: String.self) { items, _ in
                session.handleDrop(items, on: .block(block.id))
            }

            if block.isExpanded {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 10)], alignment: .leading, spacing: 10) {
                    ForEach($block.pages) { $page in
                        MergePageView(page: $page,
                                      color: session.color(for: block.colorIndex),
                                      sourceColor: session.color(for: sourceColorIndex(for: page.source, in: session)),
                                      movedIn: page.source != block.url,
                                      session: session)
                    }
                }
                .padding(.leading, 30)
            }
        }
    }

    /// The color of the block a page originally came from, so a dragged-in page keeps its home color.
    private func sourceColorIndex(for source: URL, in session: MergeSession) -> Int {
        session.blocks.first(where: { $0.url == source })?.colorIndex ?? 0
    }

    private var cover: some View {
        Group {
            if let image = block.cover {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
            } else {
                RoundedRectangle(cornerRadius: 6)
                    .fill(Color.secondary.opacity(0.15))
                    .overlay(Image(systemName: "doc.pdf").foregroundStyle(.secondary))
            }
        }
        .frame(width: 48, height: 64)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6)
            .strokeBorder(session.color(for: block.colorIndex), lineWidth: 2))
    }
}

private struct MergePageView: View {
    @Binding var page: MergePage
    let color: Color
    let sourceColor: Color
    let movedIn: Bool
    @ObservedObject var session: MergeSession

    var body: some View {
        VStack(spacing: 4) {
            Group {
                if let image = page.thumbnail {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFit()
                } else {
                    RoundedRectangle(cornerRadius: 6)
                        .fill(Color.secondary.opacity(0.12))
                }
            }
            .frame(width: 120, height: 150)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(color, lineWidth: 2))
            .overlay(alignment: .topLeading) {
                if movedIn {
                    // A page dragged in from another file keeps a badge in its home file's color.
                    Image(systemName: "arrow.turn.down.right")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(3)
                        .background(sourceColor, in: Circle())
                        .padding(4)
                        .help("Moved here from \(page.source.lastPathComponent)")
                }
            }

            Text("Page \(page.pageIndex + 1)")
                .font(.caption2)
                .foregroundStyle(.secondary)
            if movedIn {
                Text(page.source.deletingPathExtension().lastPathComponent)
                    .font(.caption2)
                    .foregroundStyle(sourceColor)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: 120)
            }
        }
        .padding(6)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(color.opacity(0.5)))
        .contentShape(RoundedRectangle(cornerRadius: 10))
        .draggable(MergeSession.dragPayload(.page(page.id)))
        .dropDestination(for: String.self) { items, _ in
            session.handleDrop(items, on: .page(page.id))
        }
        .help("Drag to move this page, even into another file")
    }
}
