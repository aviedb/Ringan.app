import SwiftUI
import AppKit

// MARK: - What is installed

/// Which Homebrew tools this Mac has. Cheap to check (a few file lookups), so the wizard re-checks it
/// every couple of seconds and flips each row to "Installed" while the user works in Terminal.
struct ToolSetupStatus: Equatable {
    var homebrew: Bool
    var magick: Bool
    var jpegoptim: Bool
    var pngquant: Bool
    var ffmpeg: Bool
    var ghostscript: Bool
    var qpdf: Bool

    static func detect() -> ToolSetupStatus {
        ToolSetupStatus(
            homebrew: ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"]
                .contains { FileManager.default.isExecutableFile(atPath: $0) },
            magick: MagickLocator.locate() != nil,
            jpegoptim: ExternalTool.jpegoptim != nil,
            pngquant: ExternalTool.pngquant != nil,
            ffmpeg: ExternalTool.ffmpeg != nil && ExternalTool.ffprobe != nil,
            ghostscript: ExternalTool.gs != nil,
            qpdf: ExternalTool.qpdf != nil)
    }

    /// Homebrew package names that are still missing, in a stable order.
    func missing(_ group: ToolGroup) -> [String] {
        group.packages.filter { !isInstalled($0) }
    }

    var missingEverything: [String] { ToolGroup.allCases.flatMap { missing($0) } }
    var isComplete: Bool { missingEverything.isEmpty }

    private func isInstalled(_ package: String) -> Bool {
        switch package {
        case "imagemagick": magick
        case "jpegoptim": jpegoptim
        case "pngquant": pngquant
        case "ffmpeg": ffmpeg
        case "ghostscript": ghostscript
        case "qpdf": qpdf
        default: false
        }
    }
}

enum ToolGroup: CaseIterable, Identifiable {
    case images, videos, pdfs

    var id: Self { self }

    var title: String {
        switch self {
        case .images: "Images"
        case .videos: "Videos"
        case .pdfs: "PDFs"
        }
    }

    var symbol: String {
        switch self {
        case .images: "photo"
        case .videos: "film"
        case .pdfs: "doc.richtext"
        }
    }

    /// Homebrew package names.
    var packages: [String] {
        switch self {
        case .images: ["imagemagick", "jpegoptim", "pngquant"]
        case .videos: ["ffmpeg"]
        case .pdfs: ["ghostscript", "qpdf"]
        }
    }

    /// The tools as people know them, in one line of plain text.
    var toolNames: String {
        switch self {
        case .images: "ImageMagick, jpegoptim and pngquant"
        case .videos: "ffmpeg"
        case .pdfs: "Ghostscript and qpdf"
        }
    }
}

// MARK: - The wizard

/// First-launch setup: what Ringan needs and how to install it.
/// Step 1 (only when Homebrew is missing) installs Homebrew; step 2 installs the tools per kind of file,
/// or everything at once. Two type sizes: .title3 for the step title, .body for everything else.
/// One primary button per step (Continue, then Done).
struct ToolSetupView: View {
    enum Step { case homebrew, tools }

    @State private var status: ToolSetupStatus
    @State private var step: Step
    let finish: () -> Void

    init(finish: @escaping () -> Void) {
        let status = ToolSetupStatus.detect()
        _status = State(initialValue: status)
        _step = State(initialValue: status.homebrew ? .tools : .homebrew)
        self.finish = finish
    }

    /// Whether this run of the wizard has the Homebrew step at all (decided once, when it opens).
    @State private var showsHomebrewStep: Bool? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            switch step {
            case .homebrew: homebrewStep
            case .tools: toolsStep
            }
            Spacer(minLength: 0)
            footer
        }
        .padding(24)
        .frame(width: 540)
        .frame(minHeight: 470)
        .onAppear { if showsHomebrewStep == nil { showsHomebrewStep = step == .homebrew } }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                let fresh = ToolSetupStatus.detect()
                if fresh != status { status = fresh }
            }
        }
    }

    // MARK: Step 1: Homebrew

    private static let homebrewCommand =
        #"/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)""#

    private var homebrewStep: some View {
        VStack(alignment: .leading, spacing: 16) {
            header(title: "Install Homebrew")
            Text("Ringan works with free, open-source tools that are installed with Homebrew, the usual way to add command-line tools to a Mac. Paste this in Terminal:")
                .fixedSize(horizontal: false, vertical: true)
            CopyableCommand(command: Self.homebrewCommand, textStyle: .body, lineLimit: nil)
            Text("It asks for your Mac password and takes a few minutes. When it's done, also run the commands it shows under “Next steps”.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            statusLine(done: status.homebrew,
                       doneText: "Homebrew is installed",
                       waitingText: "Waiting for Homebrew…")
        }
    }

    // MARK: Step 2: the tools

    private var toolsStep: some View {
        VStack(alignment: .leading, spacing: 16) {
            header(title: status.isComplete ? "You're all set" : "Install the tools you need")
            Text(status.isComplete
                 ? "Every tool Ringan uses is installed."
                 : "Each kind of file needs its own tools. Install only what you'll use, or everything at once.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            VStack(spacing: 0) {
                ForEach(ToolGroup.allCases) { group in
                    if group != ToolGroup.allCases.first { Divider() }
                    groupRow(group)
                }
                if !status.isComplete {
                    Divider()
                    everythingRow
                }
            }
            .cardSurface(radius: Metrics.cornerRadius)
        }
    }

    private func groupRow(_ group: ToolGroup) -> some View {
        let missing = status.missing(group)
        return HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: group.symbol)
                .foregroundStyle(.secondary)
                .frame(width: 20)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline) {
                    Text(group.title).fontWeight(.semibold)
                    Spacer()
                    installedLabel(missing: missing.count, of: group.packages.count)
                }
                Text(group.toolNames).foregroundStyle(.secondary)
                if !missing.isEmpty {
                    CopyableCommand(command: "brew install " + missing.joined(separator: " "), textStyle: .body)
                }
            }
        }
        .padding(12)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(group.title): \(missing.isEmpty ? "installed" : "\(missing.count) of \(group.packages.count) tools missing")")
    }

    @ViewBuilder
    private var everythingRow: some View {
        let missing = status.missingEverything
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: "square.stack.3d.up")
                .foregroundStyle(.secondary)
                .frame(width: 20)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Everything at once").fontWeight(.semibold)
                    Spacer()
                    installedLabel(missing: missing.count, of: ToolGroup.allCases.flatMap(\.packages).count)
                }
                if !missing.isEmpty {
                    CopyableCommand(command: "brew install " + missing.joined(separator: " "), textStyle: .body)
                }
            }
        }
        .padding(12)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Everything at once: \(missing.isEmpty ? "installed" : "not installed")")
    }

    // MARK: Pieces

    private func header(title: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if showsHomebrewStep == true {
                Text(step == .homebrew ? "Step 1 of 2" : "Step 2 of 2")
                    .foregroundStyle(.secondary)
            }
            Text(title)
                .font(.title3)
                .fontWeight(.semibold)
                .accessibilityAddTraits(.isHeader)
        }
    }

    @ViewBuilder
    private func installedLabel(missing: Int, of total: Int) -> some View {
        if missing == 0 {
            Label("Installed", systemImage: "checkmark.circle.fill")
                .labelStyle(StatusLabelStyle(tint: .green))
        } else {
            Text(missing == total ? "Not installed" : "Partly installed").foregroundStyle(.secondary)
        }
    }

    private func statusLine(done: Bool, doneText: String, waitingText: String) -> some View {
        HStack(spacing: 8) {
            if done {
                Label(doneText, systemImage: "checkmark.circle.fill")
                    .labelStyle(StatusLabelStyle(tint: .green))
            } else {
                ProgressView().controlSize(.small)
                Text(waitingText).foregroundStyle(.secondary)
            }
        }
    }

    private var footer: some View {
        HStack {
            if !(step == .tools && status.isComplete) {
                Button("Open Terminal") { Self.openTerminal() }
                    .help("Opens Terminal, where you paste the command")
            }
            Spacer()
            switch step {
            case .homebrew:
                Button("Set Up Later", action: finish)
                    .keyboardShortcut(.cancelAction)
                Button("Continue") { step = .tools }
                    .keyboardShortcut(.defaultAction)
                    .primaryButtonStyle()
            case .tools:
                if showsHomebrewStep == true {
                    Button("Back") { step = .homebrew }
                }
                if status.isComplete {
                    Button("Done", action: finish)
                        .keyboardShortcut(.defaultAction)
                        .primaryButtonStyle()
                } else {
                    Button("Skip for Now", action: finish)
                        .keyboardShortcut(.cancelAction)
                }
            }
        }
    }

    private static func openTerminal() {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") {
            NSWorkspace.shared.openApplication(at: url, configuration: .init())
        }
    }
}

/// A label whose symbol carries a status color while the text stays primary.
private struct StatusLabelStyle: LabelStyle {
    let tint: Color

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon.foregroundStyle(tint)
            configuration.title
        }
    }
}
