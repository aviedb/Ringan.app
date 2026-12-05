import Foundation
import PDFKit

// MARK: - Input types

nonisolated struct PDFJob {
    let url: URL
    let byteSize: Int64
    /// For PDF to images: the 1-based pages to save. nil means every page.
    var pages: [Int]? = nil
}

nonisolated struct PDFProcessorSettings {
    var optimize = PDFOptimizeSettings()
    var compress = PDFCompressSettings()
    var toImages = PDFToImagesSettings()
}

// MARK: - The engine

/// Processes a single PDF using qpdf (lossless cleanup) and Ghostscript (image re-compression).
nonisolated struct PDFProcessor {
    let gs: URL
    let qpdf: URL
    var magick: MagickRunner? = nil

    func process(job: PDFJob,
                 action: PDFAction,
                 settings: PDFProcessorSettings,
                 outputDirectory: URL?,
                 reserved: inout Set<String>) async throws -> ItemStatus {
        switch action {
        case .optimize:
            return try await optimize(job: job, settings: settings.optimize,
                                      outputDirectory: outputDirectory, reserved: &reserved)
        case .compress:
            return try await compress(job: job, settings: settings.compress,
                                      outputDirectory: outputDirectory, reserved: &reserved)
        case .toImages:
            return try await toImages(job: job, settings: settings.toImages,
                                      outputDirectory: outputDirectory, reserved: &reserved)
        case .organize:
            throw MagickError(message: "Organize is handled as one batch, not per file.")
        }
    }

    // MARK: - Smart optimize

    private func optimize(job: PDFJob,
                          settings: PDFOptimizeSettings,
                          outputDirectory: URL?,
                          reserved: inout Set<String>) async throws -> ItemStatus {
        let workDir = makeWorkDir()
        defer { try? FileManager.default.removeItem(at: workDir) }

        // Lossless cleanup first. For text-only PDFs Ghostscript often makes the file BIGGER, so keep
        // whichever candidate is smallest and only fail when none beats the original.
        let cleaned = try await runQPDF(input: job.url, workDir: workDir)
        let profile = PDFProfile.profile(for: settings.effectiveLevel)
        let recompressed = workDir.appendingPathComponent("optimized.pdf")
        try await runGhostscript(input: cleaned, output: recompressed, profile: profile, strip: settings.stripMetadata)

        var best: (url: URL, bytes: Int64, note: String)?
        func consider(_ url: URL, note: String) {
            guard FileManager.default.fileExists(atPath: url.path) else { return }
            let bytes = fileSize(url)
            if best == nil || bytes < best!.bytes { best = (url, bytes, note) }
        }
        // Only offer the linearized file as a fallback when we aren't promising to strip metadata,
        // because qpdf leaves metadata in place and it must not win over the stripped Ghostscript output.
        if !settings.stripMetadata {
            consider(cleaned, note: "cleaned up, no re-compression needed")
        }
        consider(recompressed, note: "\(profile.title), \(profile.resolution) dpi")

        guard let chosen = best, chosen.bytes < job.byteSize else {
            throw ItemSkip(message: "Already as small as it can get (\(formatBytes(job.byteSize))).")
        }

        let final = try move(output: chosen.url, job: job, suffix: PDFAction.optimize.suffix,
                              outputDirectory: outputDirectory, reserved: &reserved)
        return .done(output: final, inBytes: job.byteSize, outBytes: chosen.bytes, note: chosen.note)
    }

    // MARK: - Compress to size

    private func compress(job: PDFJob,
                          settings: PDFCompressSettings,
                          outputDirectory: URL?,
                          reserved: inout Set<String>) async throws -> ItemStatus {
        let target = settings.targetBytes
        guard target > 0 else { throw MagickError(message: "Enter a target size above 0.") }
        if job.byteSize <= target {
            throw ItemSkip(message: "Already \(formatBytes(job.byteSize)), under the target.")
        }

        let workDir = makeWorkDir()
        defer { try? FileManager.default.removeItem(at: workDir) }

        let cleaned = try await runQPDF(input: job.url, workDir: workDir)

        // Try profiles from highest to lowest quality. Keep the smallest result overall, and remember
        // the last one that actually fit the target, so a fit is never replaced by a smaller-looking miss.
        var smallest: (url: URL, bytes: Int64, note: String)?
        var fitting: (url: URL, bytes: Int64, note: String)?
        func consider(_ url: URL, note: String) {
            guard FileManager.default.fileExists(atPath: url.path) else { return }
            let bytes = fileSize(url)
            if smallest == nil || bytes < smallest!.bytes { smallest = (url, bytes, note) }
        }
        // The linearized file keeps its metadata, so don't let it stand in when metadata removal is on.
        if !settings.stripMetadata {
            consider(cleaned, note: "cleaned up only")
        }

        var hitTarget = false
        for profile in PDFProfile.compressProfiles {
            let attempt = workDir.appendingPathComponent("attempt-\(profile.title).pdf")
            do {
                try await runGhostscript(input: cleaned, output: attempt, profile: profile, strip: settings.stripMetadata)
            } catch {
                continue
            }
            let note = "\(profile.title), \(profile.resolution) dpi"
            consider(attempt, note: note)
            let bytes = fileSize(attempt)
            if bytes <= target {
                fitting = (attempt, bytes, note)
                hitTarget = true
                break
            }
        }

        let chosen = fitting ?? smallest
        guard let chosen, chosen.bytes < job.byteSize else {
            throw ItemSkip(message: "Couldn't make this PDF smaller than it already is (\(formatBytes(job.byteSize))).")
        }

        let final = try move(output: chosen.url, job: job, suffix: PDFAction.compress.suffix,
                              outputDirectory: outputDirectory, reserved: &reserved)
        var note = chosen.note
        if !hitTarget {
            note += ", \(formatBytes(chosen.bytes)) is still over the target"
        }
        return .done(output: final, inBytes: job.byteSize, outBytes: chosen.bytes, note: note)
    }

    // MARK: - PDF to images

    private func toImages(job: PDFJob,
                          settings: PDFToImagesSettings,
                          outputDirectory: URL?,
                          reserved: inout Set<String>) async throws -> ItemStatus {
        let workDir = makeWorkDir()
        defer { try? FileManager.default.removeItem(at: workDir) }

        let ext = settings.resolvedExtension
        guard !ext.isEmpty else { throw MagickError(message: "Choose a format for the page images.") }
        guard !ImageFiles.blockedOutputs.contains(ext) else {
            throw MagickError(message: "This app only exports pages as image formats.")
        }

        // Render the pages to PNG first, at the chosen resolution. Ghostscript is the reliable PDF renderer.
        let pattern = workDir.appendingPathComponent("page-%04d.png").path
        let dpi = max(36, Int(settings.dpi))
        // The pages that were picked (all of them when none were singled out), in page order.
        let pageNumbers = Array(Set(job.pages ?? [])).sorted()
        var args = [
            "-dBATCH", "-dNOPAUSE", "-dSAFER",
            "-sDEVICE=png16m",
            "-r\(dpi)"
        ]
        if !pageNumbers.isEmpty {
            args.append("-sPageList=" + pageNumbers.map(String.init).joined(separator: ","))
        }
        args += ["-sOutputFile=\(pattern)", job.url.path]
        _ = try await MagickRunner(executable: gs).run(args)

        let rendered = ((try? FileManager.default.contentsOfDirectory(at: workDir, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension.lowercased() == "png" }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        guard !rendered.isEmpty else {
            throw MagickError(message: "Ghostscript couldn't render any pages from this PDF.")
        }

        let stem = OutputNaming.sanitize(job.url.deletingPathExtension().lastPathComponent)
        let directory = outputDirectory ?? job.url.deletingLastPathComponent()
        let lossy = ImageFiles.lossyOutputs.contains(ext)
        let flatten = ImageFiles.noAlphaOutputs.contains(ext)

        var outputs: [URL] = []
        var totalOut: Int64 = 0

        for (index, pageFile) in rendered.enumerated() {
            // Files are named after the page's real number in the PDF, even when only some pages were picked.
            let pageNumber = pageNumbers.indices.contains(index) ? pageNumbers[index] : index + 1
            let pageStem = "\(stem)_page-\(String(format: "%03d", pageNumber))"
            let final = OutputNaming.uniqueURL(directory: directory, stem: pageStem, ext: ext, reserved: &reserved)

            if ext == "png" {
                try FileManager.default.moveItem(at: pageFile, to: final)
            } else {
                guard let magick else {
                    throw MagickError(message: "ImageMagick is needed to save pages as \(ext.uppercased()).")
                }
                var convertArgs = [pageFile.path]
                if flatten { convertArgs += ["-background", "white", "-alpha", "remove", "-alpha", "off"] }
                if lossy { convertArgs += ["-quality", String(Int(settings.format.quality))] }
                convertArgs.append(final.path)
                try await magick.run(convertArgs)
            }
            outputs.append(final)
            totalOut += fileSize(final)
        }

        let note = "\(outputs.count) \(outputs.count == 1 ? "page" : "pages"), \(ext.uppercased()) at \(dpi) dpi"
        return .done(output: outputs[0], inBytes: job.byteSize, outBytes: totalOut, note: note)
    }

    // MARK: - Helpers

    private func makeWorkDir() -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("Ringan-pdf", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Returns the path of the cleaned PDF.
    private func runQPDF(input: URL, workDir: URL) async throws -> URL {
        let output = workDir.appendingPathComponent("cleaned.pdf")
        let runner = MagickRunner(executable: qpdf)
        _ = try await runner.run(["--linearize", input.path, output.path])
        return output
    }

    private func runGhostscript(input: URL, output: URL, profile: PDFProfile, strip: Bool) async throws {
        var args: [String] = [
            "-dBATCH", "-dNOPAUSE", "-dSAFER",
            "-sDEVICE=pdfwrite",
            "-dPDFSETTINGS=\(profile.pdfSettings)",
            "-dColorImageResolution=\(profile.resolution)",
            "-dGrayImageResolution=\(profile.resolution)",
            "-dMonoImageResolution=\(profile.monoResolution)",
            "-dDownsampleColorImages=true",
            "-dDownsampleGrayImages=true",
            "-dDownsampleMonoImages=true",
            "-dAutoFilterColorImages=false",
            "-dAutoFilterGrayImages=false",
            "-dColorImageFilter=/DCTEncode",
            "-dGrayImageFilter=/DCTEncode"
        ]
        if strip {
            // -dShowAnnots=false would also throw away real annotations (links, form fields),
            // so metadata is removed with these two instead, which leave the page content alone.
            args += ["-dPreserveMetadata=false", "-dOmitXMP=true"]
        }
        args += ["-sOutputFile=" + output.path, input.path]

        let runner = MagickRunner(executable: gs)
        _ = try await runner.run(args)
    }

    private func move(output: URL, job: PDFJob, suffix: String,
                      outputDirectory: URL?, reserved: inout Set<String>) throws -> URL {
        let stem = OutputNaming.sanitize(job.url.deletingPathExtension().lastPathComponent) + suffix
        let directory = outputDirectory ?? job.url.deletingLastPathComponent()
        let final = OutputNaming.uniqueURL(directory: directory, stem: stem, ext: "pdf", reserved: &reserved)
        try FileManager.default.moveItem(at: output, to: final)
        return final
    }
}

// MARK: - PDF profile

nonisolated struct PDFProfile {
    let title: String
    let pdfSettings: String
    let resolution: Int
    let monoResolution: Int

    static func profile(for level: OptimizeLevel) -> PDFProfile {
        switch level {
        case .aggressive: return PDFProfile(title: "Aggressive", pdfSettings: "/screen",
                                            resolution: 72, monoResolution: 200)
        case .balanced, .custom: return PDFProfile(title: "Balanced", pdfSettings: "/ebook",
                                                   resolution: 150, monoResolution: 300)
        }
    }

    static let compressProfiles: [PDFProfile] = [
        PDFProfile(title: "Printer", pdfSettings: "/printer", resolution: 300, monoResolution: 1200),
        PDFProfile(title: "Default", pdfSettings: "/default", resolution: 200, monoResolution: 600),
        PDFProfile(title: "Ebook", pdfSettings: "/ebook", resolution: 150, monoResolution: 300),
        PDFProfile(title: "Screen", pdfSettings: "/screen", resolution: 72, monoResolution: 200)
    ]
}

// MARK: - Same page width

/// Redraws every page of a PDF so all pages share one width. Proportions are kept, so heights still
/// differ when the pages have different shapes. Pages are drawn as vectors: text stays sharp and selectable.
/// Links, form fields and the outline are not carried over.
nonisolated enum PDFPageScaler {
    static func scaleToSameWidth(input: URL, output: URL, reference: OrganizeWidthReference) throws {
        guard let document = CGPDFDocument(input as CFURL), document.numberOfPages > 0 else {
            throw MagickError(message: "The merged PDF could not be opened to resize its pages.")
        }
        let pages = (1...document.numberOfPages).compactMap { document.page(at: $0) }
        let sizes = pages.map(visibleSize)

        let widths = sizes.map(\.width).filter { $0 > 0 }
        let targetWidth: CGFloat
        switch reference {
        case .firstPage: targetWidth = widths.first ?? 612
        case .widest: targetWidth = widths.max() ?? 612
        case .narrowest: targetWidth = widths.min() ?? 612
        }

        var info: [CFString: Any] = [kCGPDFContextCreator: "Ringan"]
        if let title = PDFDocument(url: input)?.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String {
            info[kCGPDFContextTitle] = title
        }
        var firstBox = CGRect(x: 0, y: 0, width: targetWidth, height: targetWidth)
        guard let context = CGContext(output as CFURL, mediaBox: &firstBox, info as CFDictionary) else {
            throw MagickError(message: "The resized PDF could not be written.")
        }

        for (page, size) in zip(pages, sizes) {
            guard size.width > 0, size.height > 0 else { continue }
            let scale = targetWidth / size.width
            var box = CGRect(x: 0, y: 0, width: targetWidth, height: (size.height * scale).rounded(toPlaces: 2))
            context.beginPage(mediaBox: &box)
            context.saveGState()
            context.scaleBy(x: scale, y: scale)
            let rect = CGRect(origin: .zero, size: size)
            // At the page's own size this transform only handles rotation and the crop box offset.
            context.concatenate(page.getDrawingTransform(.cropBox, rect: rect, rotate: 0, preserveAspectRatio: true))
            context.clip(to: page.getBoxRect(.cropBox))
            context.drawPDFPage(page)
            context.restoreGState()
            context.endPage()
        }
        context.closePDF()
    }

    /// The size a page shows at: its crop box, turned when the page is rotated a quarter turn.
    private static func visibleSize(of page: CGPDFPage) -> CGSize {
        let box = page.getBoxRect(.cropBox).standardized
        let quarterTurn = abs(page.rotationAngle) % 180 == 90
        return quarterTurn ? CGSize(width: box.height, height: box.width) : box.size
    }
}

private extension CGFloat {
    nonisolated func rounded(toPlaces places: Int) -> CGFloat {
        let factor = pow(10, CGFloat(places))
        return (self * factor).rounded() / factor
    }
}
