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
        case .results: return "Saving and copying"
        case .shortcuts: return "Keyboard shortcuts"
        case .automation: return "Watched folders and Finder"
        case .tools: return "Tools"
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
        case .images: return (ImageAction.ordered.map { "\($0.title) \($0.subtitle)" }).joined(separator: " ") + " jpg png heic webp screenshot favicon ico icns website android iphone xcode exif gps strip mirror flip turn"
        case .videos: return (VideoAction.ordered.map { "\($0.title) \($0.subtitle)" }).joined(separator: " ") + " mp4 mov mkv webm gif audio sound trim cut join merge h.264 hevc"
        case .pdfs: return (PDFAction.ordered.map { "\($0.title) \($0.subtitle)" }).joined(separator: " ") + " merge pages split password"
        case .results: return "save copy clipboard discard update revert folder downloads before after compare quick look continue space saved total history"
        case .shortcuts: return "keyboard keys command shortcut hotkey"
        case .automation: return "automatic watch watched folder menu bar finder services right click quick compress open with dock"
        case .tools: return "imagemagick magick brew homebrew ffmpeg ghostscript qpdf jpegoptim pngquant install model"
        case .troubleshooting: return "problem error greyed disabled missing skipped failed help"
        case .privacy: return "upload offline local temporary internet online update"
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
            .searchable(text: $search, placement: .sidebar, prompt: "Search help")
            .overlay {
                if topics.isEmpty {
                    EmptyStateView(symbol: "magnifyingglass", title: "No matches")
                }
            }
            // Outermost: under the search field, macOS ignores it and the topics are cut off.
            .navigationSplitViewColumnWidth(min: 230, ideal: 250, max: 320)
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
        case .images: ActionsPage<ImageAction>(intro: "Every action works on all the images in the list at once. The picture shows the one you selected.", details: imageDetail)
        case .videos: ActionsPage<VideoAction>(intro: "Edit joins all the videos in the list into one. The other actions work on each video.", details: videoDetail)
        case .pdfs: ActionsPage<PDFAction>(intro: "Organize merges all the PDFs in the list into one. The other actions work on each PDF. A PDF that needs a password can't be used, so add a copy without one.", details: pdfDetail)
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
        case .optimize: return "Makes JPEG and PNG files smaller and keeps their size in pixels. Balanced suits most images, Aggressive makes smaller files, and Custom lets you set the strength. HEIC, TIFF and BMP are saved as JPG, unless you turn that off. WebP files are left alone, because they're already small."
        case .compress: return "Type a size, such as 200 KB. Ringan keeps the best quality that fits, and shrinks the dimensions only if it has to. Images already under the size are left alone."
        case .resize: return "Type a width, a height or both, or scale by percent. Leave one side at 0 to size by the other. With “Only shrink larger images” on, smaller ones are left alone."
        case .crop: return "Drag on the picture to draw a crop, then drag its edges or corners. Pick a ratio such as 16:9 to keep the shape. “Trim to Content” cuts away a plain or transparent border. “Apply to All Images” gives every image the same crop and ratio. Images without a crop are left out."
        case .rotate: return "Turn or mirror this image, or all of them at once. Every image keeps its own turn, and images you don't turn are left out."
        case .convert: return "Saves images as JPG, PNG, WebP, HEIC and more. Choose “Other…” to type another format. JPG and other formats that lose some quality have a slider for it."
        case .removeBackground: return "Cuts out the subject. It uses a model that you download once from its settings, and that runs on your Mac. After a run you can adjust the edges, add a background or trim the empty space, and the picture changes right away. Compare, Cutout and Mask show the result in different ways. Results are PNG."
        case .beautify: return "Puts a screenshot on a background, with rounded corners, a shadow and a margin. Pick a color or a gradient, or keep the background transparent. Every image gets the same look, whatever its size."
        case .icons: return "Makes a folder of icons from one image, for websites, iPhone, iPad, Mac and Android. A square logo of 1024 px or more works best. For a website, put the files at the root of your site and paste the lines from html-tags.txt into your page. For Apple devices, replace AppIcon.appiconset in Xcode. For Android, delete the old ic_launcher files, then copy the res folder into your app's src/main."
        case .metadata: return "Shows what is stored in a photo, such as the location, the date and the camera, and removes it. Ringan then checks the new file to make sure it's gone. Photos without metadata are left alone. HEIC photos are saved as JPG."
        }
    }

    private func videoDetail(_ action: VideoAction) -> String {
        switch action {
        case .optimize: return "Makes videos much smaller while they look about the same. The resolution never changes. Pick HEVC for the smallest file, or H.264 if the video has to play everywhere."
        case .compress: return "Type a size, such as 25 MB. The result lands just under it. The longer the video, the more quality it loses at the same size."
        case .downscale: return "Lowers the resolution, such as 4K to 1080p, and can limit the frame rate."
        case .edit: return "Drag the yellow handles to trim a clip, split it at the playhead (⌘B), and put the clips in the order you want. Then export them as one video. Precise cuts exactly where you chose. Fast is instant and keeps the quality, but it works on one video only, and a clip may start a moment early."
        case .convert: return "Changes the format, makes a GIF or an animated WebP, or saves only the sound. “Copy without re-encoding” is instant and keeps the quality, but not every video fits every format."
        case .frame: return "Go to a moment and click Add Frame, or add several evenly spaced ones. The frames you add from all your videos are exported together. If you add none, the frame on screen is exported."
        }
    }

    private func pdfDetail(_ action: PDFAction) -> String {
        switch action {
        case .optimize: return "Makes PDFs smaller by compressing the pictures inside. Text stays sharp, and the pages don't change."
        case .compress: return "Type a size, such as 2 MB. Pictures lose only as much detail as needed to fit. PDFs already under the size are left alone."
        case .organize: return "Drag pages and files into the order you want, and remove or copy pages. The result is one new PDF. ⌘Z takes back the last change."
        case .toImages: return "Click the pages you want, then pick a format and a resolution. When you pick several pages, they're saved in a folder of their own."
        }
    }
}

// MARK: Getting started

private struct GettingStartedPage: View {
    var body: some View {
        HelpParagraph("Add files, choose what to do with them, then save or copy the results. Your originals stay as they are.")

        HelpSteps(steps: [
            ("Add files", "Drop files or folders on the window, press ⌘V to paste, or click Choose Files (⌘O). You can also paste screenshots and images copied from a browser. Ringan works on one kind at a time: images, videos or PDFs."),
            ("Choose an action", "Pick one from the list. To switch later, click the action's name in the toolbar, or press its shortcut, such as ⌘1."),
            ("Adjust the settings", "They're on the right of the picture, or below it in a narrow window. Crop, Rotate & flip, Beautify screenshot and Create icons show every change right away."),
            ("Run it", "The button at the bottom right says what will happen, such as Optimize 3 Images. Click it or press ↩. To stop, press ⌘ and the period key. Crop, Rotate & flip, Beautify screenshot and Create icons don't need this step, because the picture already shows the result. Next to Save you see how big the files will be. For more than 20 pictures, very large ones, or in Low Power Mode, you see it after saving."),
            ("Check the result", "Drag across the picture to compare before and after. The bar at the bottom shows the size before and after, and so does each file in the list."),
            ("Save or copy", "Save puts the results next to the originals. The arrow beside it picks another folder. Copy lets you paste the results into another app.")
        ])

        HelpCallout(symbol: "lightbulb", title: "Do more with the results",
                    text: "Continue (⇧⌘K) puts the results in the list, so you can crop an image and then convert it, for example.")
        HelpCallout(symbol: "arrow.uturn.backward", title: "Cleared the files by accident?",
                    text: "Press ⌘Z, or click Undo in the message, to bring them back.")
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
                                if let keys = action.shortcutKeys { KeyCaps(keys: keys) }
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
        HelpParagraph("Nothing is saved until you say so. Results wait until you save, copy or discard them, and the bar at the bottom tells you when they aren't saved yet.")

        HelpList(items: [
            ("square.and.arrow.down", "Save (⌘S)", "Puts the results next to the originals. The arrow beside the button picks another folder, and the button always names the place. Pasted images go to Downloads."),
            ("doc.on.doc", "Copy (⇧⌘C)", "Puts the results on the clipboard. A single image pastes as a picture into chats and documents, and as a file into Finder."),
            ("arrow.triangle.2.circlepath", "Update (⌘↩) and Revert", "They replace Save when you change something after a run, so you never save an old result. Update makes the results again. Revert goes back to the settings they were made with. Crop, Rotate & flip, Beautify screenshot and Create icons don't need this: Save, Copy and Continue always use what the picture shows."),
            ("arrow.uturn.forward", "Continue (⇧⌘K)", "Puts the results in the list in place of the files they were made from, so you can run another action on them. It isn't available for icons."),
            ("trash", "Discard", "Deletes results you haven't saved, so you can start again or choose another action. Your originals and settings stay as they are. Crop and the other actions that show the result right away have Reset instead."),
            ("doc.badge.plus", "Your originals stay", "Results get an ending such as “_compressed”, and a number if that name is taken."),
            ("doc.on.doc.fill", "Merged PDFs and joined videos", "The new file has its own row at the top of the list. Click a row to look at that file."),
            ("rectangle.split.2x1", "Before and after", "Drag across the picture to compare. Double-click to center the line. In PDFs, zoom in (⌘+) to see the difference."),
            ("eye", "Quick Look (⌘Y)", "Opens the selected file, or its result if there is one."),
            ("exclamationmark.triangle", "Skipped or failed files", "The bar at the bottom shows how many. Click that text to see why."),
            ("internaldrive", "Space saved", "The empty window shows how much space you've saved. A file counts once, when you save or copy a smaller version made with Smart optimize, Compress to size, Resize, Downscale or Convert format. Crops, trims and frames don't count, because part of the file is gone. To start again from zero, clear the history in Settings ▸ Actions.")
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
            HelpParagraph("Ringan can process new files in a folder by itself, even with no window open. Add folders in Settings ▸ Watched Folders, and pick an action for each one, such as Smart optimize for your screenshots.")
            HelpParagraph("The result takes the original's place. You choose whether the original goes to the Trash or is overwritten. Files that were already in the folder are left alone, unless you click Process Existing Images Now.")
            Button("Open Watched Folders…") { AppContext.shared.showSettings(pane: .folders) }
        }
        HelpSection(title: "The menu bar") {
            HelpParagraph("Click the Ringan icon in the menu bar to see what the watched folders did, or to pause them. Drop images on the icon to get smaller copies next to them. Hold ⌥ while you drop to open them in the window instead. Videos and PDFs always open in the window.")
        }
        HelpSection(title: "Finder") {
            HelpParagraph("Right-click files in Finder and open the Services menu:")
            HelpList(items: [
                ("arrow.up.forward.app", "Open in Ringan", "Opens the files in the window."),
                ("arrow.down.right.and.arrow.up.left", "Compress, Convert, Crop or Resize with Ringan…", "Opens the images with that action already chosen."),
                ("bolt", "Quick compress (Ringan)", "Runs Smart optimize on images right away and saves copies next to them. Set the strength in Settings ▸ Actions."),
                ("location.slash", "Remove metadata (Ringan)", "Saves copies of images without the location, date and camera details, right away.")
            ])
            HelpParagraph("If they don't show up, turn them on in System Settings ▸ Keyboard ▸ Keyboard Shortcuts ▸ Services ▸ Files and Folders. You can also drop files on the Dock icon, or use Open With ▸ Ringan.")
        }
    }
}

// MARK: Tools

private struct ToolsPage: View {
    @EnvironmentObject private var app: AppState

    var body: some View {
        HelpParagraph("Ringan uses free tools that you install once with Homebrew (brew.sh). You only need the ones for the files you work with.")
        VStack(spacing: 10) {
            ToolRow(name: "ImageMagick", purpose: "Every image action", installed: app.runner != nil, command: "brew install imagemagick")
            ToolRow(name: "jpegoptim and pngquant", purpose: "Smart optimize for images",
                    installed: ExternalTool.jpegoptim != nil && ExternalTool.pngquant != nil,
                    command: "brew install jpegoptim pngquant")
            ToolRow(name: "ffmpeg", purpose: "Every video action", installed: ExternalTool.ffmpeg != nil, command: "brew install ffmpeg")
            ToolRow(name: "Ghostscript and qpdf", purpose: "PDF actions",
                    installed: ExternalTool.gs != nil && ExternalTool.qpdf != nil, command: "brew install ghostscript qpdf")
        }
        HelpParagraph("Remove background needs its own model. Download it once from its panel, or in Settings ▸ Tools.")
        HelpParagraph("To install every tool at once:")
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
        HelpFAQ(question: "I can't click the button at the bottom right", answer: "The bar at the bottom says why, such as “Drag on the picture to draw a crop”. If a tool is missing, the window shows how to install it.")
        HelpFAQ(question: "“ImageMagick wasn't found”", answer: "Open Help ▸ Set Up Tools… and follow the steps. If ImageMagick is installed somewhere else, click Choose magick… and pick the file.")
        HelpFAQ(question: "A file was skipped", answer: "There was nothing to do, because it was already small enough or already optimized. The reason is under its name in the list.")
        HelpFAQ(question: "I can't switch to another action", answer: "Some results aren't saved yet. In the bar at the bottom, click Continue to run the next action on them, or Save or Discard to finish with them.")
        HelpFAQ(question: "My HEIC photo became a JPG", answer: "Most actions save HEIC as JPG, because it opens everywhere. To choose the format yourself, use Convert format.")
        HelpFAQ(question: "Colors look slightly different after Remove metadata", answer: "The color profile is removed too, so vivid colors can shift a little. If you only need smaller files, use Smart optimize. It keeps the profile.")
        HelpFAQ(question: "Where did my files go?", answer: "After you save, click Show in Finder in the bar at the bottom. Results are named after the original, with an ending such as “_optimized”.")
        HelpFAQ(question: "A file isn't counted as space saved", answer: "Only smaller files that you saved or copied count, and each file counts once. Watched folders and Finder quick actions aren't included.")
        HelpFAQ(question: "Ringan is missing from Finder's right-click menu", answer: "Turn it on in System Settings ▸ Keyboard ▸ Keyboard Shortcuts ▸ Services ▸ Files and Folders.")
        HelpFAQ(question: "I cleared the list by accident", answer: "Press ⌘Z. Results you hadn't saved come back too. It works until you add new files.")
    }
}

// MARK: Privacy

private struct PrivacyPage: View {
    var body: some View {
        HelpList(items: [
            ("desktopcomputer", "Your files stay on your Mac", "Images, videos and PDFs are never uploaded. Remove background runs on your Mac too."),
            ("network", "When Ringan goes online", "To check for updates once a day and install them, and to download the Remove background model if you ask for it. The check sends only Ringan's version number. You can turn it off in Settings ▸ General."),
            ("clock", "What Ringan remembers", "Your settings, the folders you chose, and the names and sizes of your recent runs. Clear or turn off the history in Settings ▸ Actions."),
            ("trash", "Temporary files are deleted", "Results you don't save are deleted when you discard them, close the window or quit. Ringan asks first if they'd be lost."),
            ("location.slash", "Before you share a photo", "Remove metadata takes out the location, the date and the camera details.")
        ])
    }
}

// MARK: - Building blocks

private extension String {
    /// Keeps the arrow of "Settings ▸ Tools" on the line of the word before it.
    var withUnbrokenPaths: String { replacingOccurrences(of: " ▸", with: "\u{00A0}▸") }
}

private struct HelpParagraph: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text.withUnbrokenPaths)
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
                        Text(step.1.withUnbrokenPaths)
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
                        Text(item.2.withUnbrokenPaths)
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
            Text(answer.withUnbrokenPaths)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface(radius: 12)
    }
}
