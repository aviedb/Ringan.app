import Foundation
import PDFKit

// MARK: - Tool output in plain words

nonisolated extension MagickError {
    /// What went wrong when a command-line tool failed, as one short sentence. The tool's own output (long, technical
    /// and full of temporary paths) is kept as `details`.
    init(tool: String, output: String, status: Int32) {
        // A damaged video can make ffmpeg print thousands of lines. The last ones say what stopped it.
        let printed = output.split(separator: "\n").suffix(20).joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        self.init(message: ToolErrorText.sentence(tool: tool, output: printed),
                  details: printed.isEmpty ? "\(tool) exited with status \(status)." : printed)
    }
}

/// Short enough to read in full under a file's name in the list.
nonisolated enum ToolErrorText {
    static let lockedPDF = "This PDF needs a password. Add a copy without one."

    static func sentence(tool: String, output: String) -> String {
        let text = output.lowercased()
        func says(_ phrases: String...) -> Bool { phrases.contains { text.contains($0) } }

        // The same for every tool.
        if says("no space left", "disk full") { return "The disk is full. Free up some space and try again." }
        if says("permission denied", "operation not permitted") { return "Ringan isn't allowed to open this file." }
        if says("no such file") { return "This file was moved or deleted." }

        switch tool {
        case "qpdf", "gs":
            if says("password") { return lockedPDF }
            return "Can't read this PDF. It may be damaged."

        case "ffmpeg":
            if says("moov atom not found", "invalid data found", "end of file") {
                return "Can't read this video. It may be damaged."
            }
            if says("unknown encoder", "encoder not found") {
                return "Your ffmpeg can't write this format. Try “brew reinstall ffmpeg”."
            }
            return "Something went wrong with this video."

        case "jpegoptim" where text.isEmpty:
            // It runs quietly, and says nothing about a file it can't read.
            return "Can't read this image. It may be damaged."

        default:
            if says("no encode delegate") { return "Your ImageMagick can't write this format." }
            if says("no decode delegate") { return "Your ImageMagick can't read this format." }
            if says("exceeds limit", "cache resources exhausted", "memory allocation failed") {
                return "This image is too large to process."
            }
            if says("not a jpeg", "not a png", "not a tiff", "bad magic", "improper image header", "corrupt",
                    "insufficient image data", "premature end", "unexpected end", "negative or zero image size",
                    "not a valid", "invalid file", "read error", "not recognized", "unable to decode",
                    "cannot decode", "cannot read") {
                return "Can't read this image. It may be damaged."
            }
            return "Something went wrong with this image."
        }
    }
}

nonisolated extension ItemStatus {
    /// A failed file: a plain sentence, and the tool's own output when there is one.
    static func failed(_ error: Error) -> ItemStatus {
        .failed(error.localizedDescription, details: (error as? MagickError)?.details)
    }
}

// MARK: - PDFs that can't be opened

nonisolated enum PDFLock {
    /// The PDF asks for a password before it can be read. Ghostscript doesn't report that as an error, so it has to
    /// be known before a run.
    static func isLocked(_ url: URL) -> Bool {
        PDFDocument(url: url)?.isLocked ?? false
    }
}
