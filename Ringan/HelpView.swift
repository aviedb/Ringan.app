import SwiftUI
import AppKit
import Combine

// MARK: - Topics

enum HelpTopic: String, CaseIterable, Identifiable {
    case gettingStarted, images, videos, pdfs, results, shortcuts, automation, tools, troubleshooting, privacy

    var id: String { rawValue }

    var title: String {
        switch self {
        case .gettingStarted: return "Getting started"
        case .images: return "Image actions"
        case .videos: return "Video actions"
        case .pdfs: return "PDF actions"
        case .results: return "Results: copy and save"
        case .shortcuts: return "Keyboard shortcuts"
        case .automation: return "Automatic and quick actions"
        case .tools: return "Tools Ringan uses"
        case .troubleshooting: return "Troubleshooting"
        case .privacy: return "Privacy"
        }
    }

    var symbol: String {
        switch self {
        case .gettingStarted: return "sparkles"
        case .images: return "photo"
        case .videos: return "film"
        case .pdfs: return "doc.richtext"
        case .results: return "square.and.arrow.down"
        case .shortcuts: return "keyboard"
        case .automation: return "bolt"
        case .tools: return "wrench.and.screwdriver"
        case .troubleshooting: return "stethoscope"
        case .privacy: return "lock"
        }
    }

    /// Extra words the search box matches.
    var keywords: String {
        switch self {
        case .gettingStarted: return "start drop paste add files folder steps how"
        case .images: return (ImageAction.ordered.map { "\($0.title) \($0.subtitle)" }).joined(separator: " ") + " jpg png heic webp screenshot favicon ico icns website android iphone xcode"
        case .videos: return (VideoAction.ordered.map { "\($0.title) \($0.subtitle)" }).joined(separator: " ") + " mp4 mov gif"
        case .pdfs: return (PDFAction.ordered.map { "\($0.title) \($0.subtitle)" }).joined(separator: " ") + " merge pages"
        case .results: return "save copy clipboard discard folder downloads before after compare quick look continue"
        case .shortcuts: return "keyboard keys command shortcut hotkey"
        case .automation: return "watch watched folder menu bar finder services right click quick compress open with dock"
        case .tools: return "imagemagick magick brew homebrew ffmpeg ghostscript qpdf jpegoptim pngquant install model"
        case .troubleshooting: return "problem error greyed disabled missing skipped failed help"
        case .privacy: return "upload offline local temporary"
        }
    }
}

/// Which topic the Help window shows, so other parts of the app can open it at a topic.
@MainActor
final class HelpNavigator: ObservableObject {
    @Published var topic: HelpTopic = .gettingStarted
}

// MARK: - Window

struct HelpView: View {
    @EnvironmentObject private var navigator: HelpNavigator
    @State private var search = ""

    private var topics: [HelpTopic] {
        let query = search.trimmingCharacters(in: .whitespaces).lowercased()
        guard !query.isEmpty else { return HelpTopic.allCases }
        return HelpTopic.allCases.filter {
            $0.title.lowercased().contains(query) || $0.keywords.lowercased().contains(query)
        }
    }

    private var selection: Binding<HelpTopic?> {
        Binding(get: { navigator.topic }, set: { if let topic = $0 { navigator.topic = topic } })
    }

    var body: some View {
        NavigationSplitView {
            List(topics, selection: selection) { topic in
                Label(topic.title, systemImage: topic.symbol)
                    .tag(topic)
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 230, max: 300)
            .searchable(text: $search, placement: .sidebar, prompt: "Search help")
            .overlay {
                if topics.isEmpty {
                    EmptyStateView(symbol: "magnifyingglass", title: "No matches")
                }
            }
        } detail: {
            ScrollView {
                HelpPage(topic: navigator.topic)
                    .padding(.horizontal, 36)
                    .padding(.vertical, 28)
                    .frame(maxWidth: 760, alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .id(navigator.topic)
        }
    }
}

// MARK: - Pages

private struct HelpPage: View {
    let topic: HelpTopic

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack(spacing: 12) {
                ActionIcon(symbol: topic.symbol, tint: .accentColor, size: 40)
                Text(topic.title).font(.system(size: 26, weight: .bold))
            }
            content
        }
        .textSelection(.enabled)
    }

    @ViewBuilder
    private var content: some View {
        switch topic {
        case .gettingStarted: GettingStartedPage()
        case .images: ActionsPage<ImageAction>(intro: "Drop one image or many. Every action works on all of them at once, and the preview shows the one selected in the list.", details: imageDetail)
        case .videos: ActionsPage<VideoAction>(intro: "Video tools use ffmpeg. Edit joins every video in the list into one; Export frame works on the selected video; the others work on every video in the list.", details: videoDetail)
        case .pdfs: ActionsPage<PDFAction>(intro: "PDF tools use Ghostscript and qpdf. Organize can merge several PDFs into one.", details: pdfDetail)
        case .results: ResultsPage()
        case .shortcuts: ShortcutsPage()
        case .automation: AutomationPage()
        case .tools: ToolsPage()
        case .troubleshooting: TroubleshootingPage()
        case .privacy: PrivacyPage()
        }
    }

    private func imageDetail(_ action: ImageAction) -> String {
        switch action {
        case .optimize: return "Uses jpegoptim and pngquant to squeeze JPEG and PNG files without changing their size in pixels. Pick Balanced, Aggressive or your own strength. WebP is left alone because it's already efficient."
        case .compress: return "Type a size such as 200 KB. Ringan finds the best quality that fits, and only shrinks the dimensions if it has to. Files already under the size are skipped."
        case .resize: return "Set exact pixels, or scale by percent. Leave one side at 0 to keep the shape. “Only shrink” leaves smaller images alone."
        case .crop: return "Drag on the picture to draw a crop, then drag its edges or corners. Pick a ratio such as 16:9, swap portrait and landscape, and use “Apply to All” to crop every image the same way. “Trim to Content” cuts away a plain or transparent border, so the object reaches the edges."
        case .rotate: return "Turn and mirror the picture. The preview changes straight away; nothing is written until you run it."
        case .convert: return "Save as JPG, PNG, WebP, HEIC, AVIF and more, or type any format your ImageMagick can write. Lossy formats have a quality slider."
        case .removeBackground: return "Cuts out the subject with an AI model that runs on your Mac. Download the model once from the panel; after that it works offline. After a run, fine-tune the result live: soft or crisp edges, shrink or grow the edge, feather, remove stray bits, clean edge colors, high-detail edges, a white, colored or blurred background, and trim to the subject. Switch between Compare, Cutout and Mask under the picture, and zoom with ⌘+ and ⌘−. The model runs once per image, so changing a setting is instant. Results are PNGs."
        case .beautify: return "Puts a screenshot on a background with rounded corners, a shadow and a margin. Choose a solid color or a gradient, or keep it transparent. Sizes follow each picture, so a batch looks consistent."
        case .icons: return "Makes a folder of ready-to-use icons from a logo or a square picture, for a website, iPhone and iPad, Mac and Android. Tick the platforms you need, then adjust the background color and padding while the preview shows every icon. A logo with a transparent background works best, at 1024 px or more. Website: put the files at the root of your site and paste the lines from html-tags.txt. Apple: replace AppIcon.appiconset in your Xcode asset catalog. Android: delete the old ic_launcher files, then copy the res folder into your app module's src/main."
        case .metadata: return "Removes camera details, GPS location and dates before you share a photo. The photo is turned upright first so it doesn't end up sideways."
        }
    }

    private func videoDetail(_ action: VideoAction) -> String {
        switch action {
        case .optimize: return "Re-encodes with H.264 or HEVC for a much smaller file that looks about the same. The resolution never changes."
        case .compress: return "Type a size such as 25 MB. Ringan works out the bitrate and encodes in two passes, landing just under the target."
        case .downscale: return "Lower the resolution (for example 4K to 1080p) and cap the frame rate."
        case .edit: return "Every video in the list becomes a clip on a timeline. Drag the yellow handles to trim, split at the playhead (⌘B), reorder, copy or remove clips, then export them as one video with the size, frame rate and format you choose. Fast mode cuts one video without re-encoding."
        case .convert: return "Change the container or codec, make a GIF or animated WebP, or pull out just the audio. “Copy without re-encoding” is instant when the codecs fit."
        case .frame: return "Save one moment as an image, or several frames spaced evenly through the video, in any image format."
        }
    }

    private func pdfDetail(_ action: PDFAction) -> String {
        switch action {
        case .optimize: return "Makes PDFs smaller while keeping text sharp. The pictures inside are re-compressed."
        case .compress: return "Type a size such as 2 MB. Picture resolution drops only as far as needed to fit."
        case .organize: return "Drag pages and files into a new order, remove or duplicate pages, and merge several PDFs into one."
        case .toImages: return "Pick the pages you want, choose a format and a resolution, and save them as images."
        }
    }
}

// MARK: Getting started

private struct GettingStartedPage: View {
    var body: some View {
        HelpParagraph("Ringan edits images, videos and PDFs on your Mac. You add files first, then choose what to do with them.")

        HelpSteps(steps: [
            ("Add files", "Drag files or folders onto the window or the Dock icon, press ⌘V to paste, or click Choose Files (⌘O). Screenshots and pictures copied from a browser can be pasted straight in."),
            ("Pick an action", "The start screen groups the actions by what they do. Switch at any time from the button in the middle of the toolbar, or with ⌘1 to ⌘9."),
            ("Adjust and preview", "The picture is in the middle and the settings are on the right. Crop, Rotate and Beautify show your changes live."),
            ("Run", "Press Run (↩). The bottom bar shows the progress, and ⌘. cancels."),
            ("Check the result", "Drag across the picture to compare before and after, or press ⌘Y for Quick Look. Each file in the list shows how much smaller it got."),
            ("Copy or save", "Copy pastes the results into another app. Save puts them next to the originals, or in the folder chosen in “Save to”. Discard goes back so you can change a setting. Continue swaps the files for their results, so you can run another action on them.")
        ])

        HelpCallout(symbol: "lightbulb", title: "Chain actions",
                    text: "After saving, choose “Keep editing results” to run another action on the results, for example Convert, then Crop.")
        HelpCallout(symbol: "arrow.uturn.backward", title: "Cleared by accident?",
                    text: "Press ⌘Z, or click Undo in the message, to bring the files back.")
    }
}

// MARK: Actions

private struct ActionsPage<Action: WorkspaceAction>: View {
    let intro: String
    let details: (Action) -> String

    var body: some View {
        HelpParagraph(intro)
        ForEach(Action.groups, id: \.title) { group in
            VStack(alignment: .leading, spacing: 10) {
                Text(group.title.uppercased())
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .tracking(0.6)
                ForEach(group.actions) { action in
                    HStack(alignment: .top, spacing: 12) {
                        ActionIcon(symbol: action.symbol, tint: action.tint, size: 32)
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(action.title).font(.headline)
                                Spacer()
                                if let number = action.number { KeyCaps(keys: "⌘\(number)") }
                            }
                            Text(details(action))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(12)
                    .cardSurface(radius: 12)
                }
            }
        }
    }
}

// MARK: Results

private struct ResultsPage: View {
    var body: some View {
        HelpParagraph("Nothing is written next to your files until you say so. Results wait in a temporary folder until you copy, save or discard them.")

        HelpList(items: [
            ("doc.on.doc", "Copy (⇧⌘C)", "Puts the results on the clipboard. A single image pastes as a picture into chats and documents, and as a file into Finder."),
            ("square.and.arrow.down", "Save (⌘S)", "Moves the results next to the originals, or into the folder picked in “Save to” at the bottom left. Recent folders are remembered there. Pasted pictures are saved to Downloads."),
            ("trash", "Discard", "Throws the results away and goes back to the settings, for example to try another strength."),
            ("arrow.uturn.forward", "Continue (⇧⌘K)", "Replaces each file in the list with its result, so you can run another action on it, for example remove the background and then beautify. Save still puts the final file next to the original. Not available for icons, which are a folder of files."),
            ("doc.badge.plus", "Never overwritten", "Results get a suffix such as “_compressed”, and a number if that name is taken, so your originals are never replaced."),
            ("rectangle.split.2x1", "Before and after", "Drag across the picture to compare the original and the result. Double-click to center the divider."),
            ("eye", "Quick Look", "⌘Y, or Space in the file list, opens the selected file (or its result) in Quick Look."),
            ("exclamationmark.triangle", "Skipped or failed files", "The bottom bar shows how many. Click that badge to see why, and copy the details.")
        ])
    }
}

// MARK: Shortcuts

private struct ShortcutsPage: View {
    var body: some View {
        HelpParagraph("These work in the main window. Most are also in the menu bar while Ringan shows a Dock icon.")
        ForEach(ShortcutCatalog.groups) { group in
            VStack(alignment: .leading, spacing: 0) {
                Text(group.title.uppercased())
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .tracking(0.6)
                    .padding(.bottom, 8)
                VStack(spacing: 0) {
                    ForEach(Array(group.entries.enumerated()), id: \.element.id) { index, entry in
                        HStack(spacing: 16) {
                            KeyCaps(keys: entry.keys)
                                .frame(width: 130, alignment: .leading)
                            Text(entry.title)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        if index < group.entries.count - 1 { Divider().padding(.leading, 12) }
                    }
                }
                .cardSurface(radius: 12)
            }
        }
    }
}

// MARK: Automation

private struct AutomationPage: View {
    var body: some View {
        HelpSection(title: "Watched folders") {
            HelpParagraph("Ringan can process new files in a folder by itself, with no window open. Add folders in Settings ▸ Watched Folders, and pick what happens to images, videos or PDFs that land there, such as Smart optimize for your Screenshots folder.")
            HelpParagraph("You choose whether the original goes to the Trash or is overwritten, and whether to keep the original when the result isn't smaller. A small card in the corner of the screen shows the progress.")
            Button("Open Watched Folders…") { AppContext.shared.showSettings(pane: .folders) }
        }
        HelpSection(title: "The menu bar") {
            HelpParagraph("Click the Ringan icon in the menu bar to see what the watched folders did recently, pause them, or drop files on it: drop images on “Quick optimize” to shrink them in place, or on “Open in Ringan” to edit them in the window.")
        }
        HelpSection(title: "Finder") {
            HelpParagraph("Right-click files in Finder and open the Services menu:")
            HelpList(items: [
                ("arrow.up.forward.app", "Open in Ringan", "Opens the files in the window."),
                ("arrow.down.right.and.arrow.up.left", "Compress, Convert, Crop or Resize with Ringan", "Opens the window with that action already picked."),
                ("bolt", "Quick compress (Ringan)", "Runs Smart optimize right away and saves next to the original. The strength is set in Settings ▸ General."),
                ("location.slash", "Remove metadata (Ringan)", "Strips location and camera data right away.")
            ])
            HelpParagraph("If they don't show up, turn them on in System Settings ▸ Keyboard ▸ Keyboard Shortcuts ▸ Services ▸ Files and Folders. You can also drop files on the Dock icon, or use Open With ▸ Ringan.")
        }
    }
}

// MARK: Tools

private struct ToolsPage: View {
    @EnvironmentObject private var app: AppState

    var body: some View {
        HelpParagraph("Ringan uses free, open-source command-line tools. Install the ones you need once with Homebrew (brew.sh), then come back here to check.")
        VStack(spacing: 10) {
            ToolRow(name: "ImageMagick", purpose: "Every image action", installed: app.runner != nil, command: "brew install imagemagick")
            ToolRow(name: "jpegoptim and pngquant", purpose: "Smart optimize for images",
                    installed: ExternalTool.jpegoptim != nil && ExternalTool.pngquant != nil,
                    command: "brew install jpegoptim pngquant")
            ToolRow(name: "ffmpeg", purpose: "Every video action", installed: ExternalTool.ffmpeg != nil, command: "brew install ffmpeg")
            ToolRow(name: "Ghostscript and qpdf", purpose: "PDF actions",
                    installed: ExternalTool.gs != nil && ExternalTool.qpdf != nil, command: "brew install ghostscript qpdf")
        }
        HelpParagraph("Remove background uses an AI model instead. Download it once from the Remove background panel or Settings ▸ Models.")
        HelpParagraph("To install everything at once:")
        CopyableCommand(command: "brew install imagemagick jpegoptim pngquant ffmpeg ghostscript qpdf")
        Button("Set Up Tools…") { AppContext.shared.showToolSetup() }
            .help("Step-by-step setup, including Homebrew")
    }
}

private struct ToolRow: View {
    let name: String
    let purpose: String
    let installed: Bool
    let command: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: installed ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(installed ? Color.green : Color.orange)
                .font(.title3)
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(name).font(.headline)
                    Text(installed ? "Installed" : "Not installed")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text(purpose).foregroundStyle(.secondary)
                if !installed { CopyableCommand(command: command) }
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .cardSurface(radius: 12)
    }
}

// MARK: Troubleshooting

private struct TroubleshootingPage: View {
    var body: some View {
        HelpFAQ(question: "The Run button is greyed out", answer: "The reason is shown next to it, such as “Drag on the picture to draw a crop” or “Download the model first”. A missing tool shows a notice with the command to install it.")
        HelpFAQ(question: "“ImageMagick wasn't found”", answer: "Install it with “brew install imagemagick”, then click Check Again. If it's installed somewhere unusual, click Choose magick… and pick the magick file.")
        HelpFAQ(question: "A file was skipped", answer: "Usually there was nothing to do: the file was already under the target size, or optimizing wouldn't make it smaller. Click the skipped badge in the bottom bar to see the reason for each file.")
        HelpFAQ(question: "I can't switch to another action", answer: "Results are waiting. Save, Copy or Discard them first.")
        HelpFAQ(question: "My HEIC photo became a JPG", answer: "Most actions don't write HEIC, because support for it varies. Use Convert to choose the format yourself.")
        HelpFAQ(question: "Colors look slightly different after Remove metadata", answer: "The color profile is removed along with the other data, so wide-gamut photos can shift a little. Smart optimize keeps the profile if you only need smaller files.")
        HelpFAQ(question: "Where did my files go?", answer: "After saving, click “Show in Finder” in the bottom bar. Results are named after the original with a suffix such as “_optimized”.")
        HelpFAQ(question: "Finder's right-click items are missing", answer: "Turn them on in System Settings ▸ Keyboard ▸ Keyboard Shortcuts ▸ Services ▸ Files and Folders.")
        HelpFAQ(question: "I cleared the list by accident", answer: "Press ⌘Z right away. Undo works until you add new files.")
    }
}

// MARK: Privacy

private struct PrivacyPage: View {
    var body: some View {
        HelpList(items: [
            ("desktopcomputer", "Everything runs on your Mac", "Images, videos and PDFs are never uploaded. Remove background runs its model locally too."),
            ("arrow.down.circle", "One download, only if you want it", "The Remove background model is downloaded once, when you ask for it. After that it works offline."),
            ("trash", "Temporary files are cleaned up", "An unsaved result is deleted as soon as you discard it, remove its file, clear the list or close the window. Pasted pictures go when they leave the list (after Clear, once Undo is no longer possible). Anything left over is deleted when you quit, or at the next launch if Ringan didn't quit cleanly."),
            ("location.slash", "Share safely", "Remove metadata strips location and camera data before you share a photo.")
        ])
    }
}

// MARK: - Building blocks

private struct HelpParagraph: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.body)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct HelpSection<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.title3.weight(.semibold))
            content
        }
    }
}

private struct HelpSteps: View {
    let steps: [(String, String)]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                HStack(alignment: .top, spacing: 12) {
                    Text("\(index + 1)")
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .frame(width: 24, height: 24)
                        .background(Color.accentColor, in: Circle())
                    VStack(alignment: .leading, spacing: 2) {
                        Text(step.0).font(.headline)
                        Text(step.1)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }
}

private struct HelpList: View {
    let items: [(String, String, String)]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: item.0)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Color.accentColor)
                        .frame(width: 22)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.1).font(.headline)
                        Text(item.2)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }
}

private struct HelpCallout: View {
    let symbol: String
    let title: String
    let text: String

    var body: some View {
        CalloutBanner(symbol: symbol, tint: .accentColor, title: title, message: text)
    }
}

private struct HelpFAQ: View {
    let question: String
    let answer: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(question).font(.headline)
            Text(answer)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface(radius: 12)
    }
}
