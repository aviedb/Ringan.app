import Foundation
import ImageIO

// MARK: - What is stored in an image besides the picture

/// Everything Remove metadata takes out of one image: the details worth reading, and how many more there are.
nonisolated struct PhotoMetadata: Equatable {
    struct Fact: Identifiable, Equatable {
        let label: String
        let value: String
        var id: String { label }
    }

    var facts: [Fact] = []
    /// Details nobody needs to read one by one, such as camera internals. They are only counted.
    var other = 0
    var hasLocation = false
    /// A color profile other than sRGB. Without it the colors can look different.
    var hasWideProfile = false
    /// Every block in the file was looked at, so when nothing was found there really is nothing. Only for formats
    /// Ringan can walk through itself (JPG, PNG, WebP and BMP). For the others macOS says what is inside, and it can
    /// miss unusual things.
    var isComplete = false

    /// How many details there are.
    var count: Int { facts.count + other }
    /// There is certainly nothing to remove.
    var isEmpty: Bool { count == 0 && isComplete }

    static func read(_ url: URL) -> PhotoMetadata { MetadataReader(url: url).read() }
}

/// Sorts a file's tags into facts. Every tag that ends up in a fact is taken out, and whatever is left is counted.
private nonisolated struct MetadataReader {
    private typealias Tags = [String: Any]

    private var result = PhotoMetadata()
    private var exif: Tags, tiff: Tags, gps: Tags, iptc: Tags, aux: Tags
    private var makerNotes = 0
    private let profileName: String?
    private let extraXMP: Int
    private let blocks: FileBlocks

    init(url: URL) {
        blocks = FileBlocks(url: url)
        let source = CGImageSourceCreateWithURL(url as CFURL, nil)
        let properties = source.flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) as? Tags } ?? [:]
        func group(_ name: CFString, without described: Set<String> = []) -> Tags {
            (properties[name as String] as? Tags ?? [:]).filter { !described.contains($0.key) }
        }
        // Tags that describe the pixels stay out of it: the new file has them as well.
        exif = group(kCGImagePropertyExifDictionary, without: [
            "ColorSpace", "PixelXDimension", "PixelYDimension", "ComponentsConfiguration", "ExifVersion", "FlashPixVersion"
        ])
        tiff = group(kCGImagePropertyTIFFDictionary, without: [
            "Orientation", "XResolution", "YResolution", "ResolutionUnit", "Compression", "PhotometricInterpretation",
            "PrimaryChromaticities", "WhitePoint", "TransferFunction", "XPosition", "YPosition", "TileWidth", "TileLength"
        ])
        gps = group(kCGImagePropertyGPSDictionary, without: ["GPSVersion"])
        iptc = group(kCGImagePropertyIPTCDictionary)
        aux = group(kCGImagePropertyExifAuxDictionary)
        for (name, value) in properties where name.hasPrefix("{Maker") { makerNotes += (value as? Tags)?.count ?? 1 }
        profileName = properties[kCGImagePropertyProfileName as String] as? String
        extraXMP = source.map(Self.countExtraXMP) ?? 0
    }

    /// XMP tags that macOS doesn't also report as Exif or IPTC, such as an editing history.
    private static func countExtraXMP(_ source: CGImageSource) -> Int {
        // "iio" is macOS's own note that there is XMP.
        let reportedElsewhere: Set<String> = ["exif", "exifEX", "tiff", "aux", "dc", "photoshop", "Iptc4xmpCore", "xmp", "iio"]
        guard let metadata = CGImageSourceCopyMetadataAtIndex(source, 0, nil),
              let tags = CGImageMetadataCopyTags(metadata) as? [CGImageMetadataTag] else { return 0 }
        return tags.filter { tag in
            !reportedElsewhere.contains(CGImageMetadataTagCopyPrefix(tag) as String? ?? "")
        }.count
    }

    // MARK: Facts

    func read() -> PhotoMetadata {
        var reader = self
        reader.collect()
        return reader.result
    }

    private mutating func collect() {
        result.isComplete = blocks.isComplete
        var text = blocks.text

        location()
        taken(&text)

        let make = take(&tiff, "Make"), model = take(&tiff, "Model")
        // "Canon" and "Canon EOS R5" is one name.
        add("Camera", make.map { make in model.map { $0.hasPrefix(make) ? $0 : "\(make) \($0)" } ?? make } ?? model)

        let aperture = number(&exif, "FNumber").map { "f/\(short($0))" }
        let focal = number(&exif, "FocalLenIn35mmFilm") ?? number(&exif, "FocalLength")
        let lens = [focal.map { "\(short($0)) mm" }, aperture].compactMap { $0 }.joined(separator: ", ")
        add("Lens", lens.isEmpty ? take(&exif, "LensModel") : lens)

        let shutter = number(&exif, "ExposureTime").map { $0 > 0 && $0 < 0.4 ? "1/\(Int((1 / $0).rounded())) s" : "\(short($0)) s" }
        let iso = (exif.removeValue(forKey: "ISOSpeedRatings") as? [Int])?.first.map { "ISO \($0)" }
        add("Exposure", [shutter, iso].compactMap { $0 }.joined(separator: ", "))

        add("Serial number", take(&exif, "BodySerialNumber") ?? take(&aux, "SerialNumber"))
        aux["SerialNumber"] = nil
        add("Owner", take(&exif, "CameraOwnerName") ?? take(&aux, "OwnerName"))
        aux["OwnerName"] = nil

        add("Edited with", first(take(&tiff, "Software"), take(&iptc, "OriginatingProgram"), text.take("Software")))
        add("Author", first(take(&tiff, "Artist"), take(&iptc, "Byline"), text.take("Author")))
        add("Copyright", first(take(&tiff, "Copyright"), take(&iptc, "CopyrightNotice"), text.take("Copyright")))
        add("Title", first(take(&iptc, "ObjectName"), text.take("Title")))
        add("Description", first(take(&tiff, "ImageDescription"), take(&iptc, "Caption/Abstract"), text.take("Description")))
        add("Keywords", (iptc.removeValue(forKey: "Keywords") as? [String])?.joined(separator: ", "))
        add("Comment", first(take(&exif, "UserComment"), text.take("Comment")))

        // Files without a profile are read as sRGB, so an sRGB profile makes no difference.
        if let profileName, !profileName.contains("sRGB"), blocks.hasProfile || !blocks.isComplete {
            add("Color profile", profileName)
            result.hasWideProfile = true
        }

        for name in exif.keys { aux[name] = nil }          // the same tag under two names
        result.other = exif.count + tiff.count + gps.count + iptc.count + aux.count + makerNotes + extraXMP
            + text.count + blocks.unknown
        // There is a block for metadata, but nothing in it that macOS knows.
        if result.count == 0 { result.other = blocks.metadataBlocks }
    }

    private mutating func location() {
        guard let latitude = gps["Latitude"] as? Double, let longitude = gps["Longitude"] as? Double else { return }
        let north = gps["LatitudeRef"] as? String ?? "N", east = gps["LongitudeRef"] as? String ?? "E"
        for name in ["Latitude", "LatitudeRef", "Longitude", "LongitudeRef"] { gps[name] = nil }
        add("Location", String(format: "%.4f° %@, %.4f° %@", latitude, north, longitude, east))
        result.hasLocation = true
    }

    private mutating func taken(_ text: inout [String: String]) {
        let date = first(take(&exif, "DateTimeOriginal"), take(&exif, "DateTimeDigitized"))
        // These say the same moment again.
        for name in ["SubsecTimeOriginal", "SubsecTimeDigitized", "OffsetTimeOriginal", "OffsetTimeDigitized"] { exif[name] = nil }
        for name in ["DateCreated", "TimeCreated", "DigitalCreationDate", "DigitalCreationTime"] where date != nil { iptc[name] = nil }
        if let date { return add("Taken", readable(date)) }
        add("Date", first(take(&tiff, "DateTime"), text.take("Creation Time")).map(readable))
    }

    /// "2026:12:14 18:12:00" the way the user's Mac writes dates.
    private func readable(_ date: String) -> String {
        let parser = DateFormatter()
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return parser.date(from: date)?.formatted(date: .abbreviated, time: .shortened) ?? date
    }

    // MARK: Small helpers

    private mutating func add(_ label: String, _ value: String?) {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return }
        result.facts.append(.init(label: label, value: value.count > 160 ? value.prefix(160) + "…" : value))
    }

    private func take(_ tags: inout Tags, _ name: String) -> String? {
        let value = (tags.removeValue(forKey: name) as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return value?.isEmpty == false ? value : nil
    }

    private func number(_ tags: inout Tags, _ name: String) -> Double? { tags.removeValue(forKey: name) as? Double }
    private func short(_ number: Double) -> String { number.formatted(.number.precision(.fractionLength(0...1))) }
    /// Takes them all, because the others say the same thing, and returns the first one that is there.
    private func first(_ values: String?...) -> String? { values.compactMap { $0 }.first }
}

private nonisolated extension [String: String] {
    /// PNG keywords are written in any case.
    mutating func take(_ name: String) -> String? {
        keys.first { $0.caseInsensitiveCompare(name) == .orderedSame }.flatMap { removeValue(forKey: $0) }
    }
}

// MARK: - Looking through the file itself

/// The blocks a JPG, PNG or WebP is made of. macOS leaves out comments, unusual text and blocks it doesn't know, and
/// saying "no metadata" about a file that has them would be wrong.
private nonisolated struct FileBlocks {
    /// Comments and PNG text by keyword.
    var text: [String: String] = [:]
    var hasProfile = false
    /// Blocks for Exif, XMP and IPTC. What is in them comes from macOS.
    var metadataBlocks = 0
    /// Blocks with something else in them, such as content credentials.
    var unknown = 0
    var isComplete = false

    init(url: URL) {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return }
        if data.starts(with: [0xFF, 0xD8]) { readJPEG(data) }
        else if data.starts(with: [0x89, 0x50, 0x4E, 0x47]) { readPNG(data) }
        else if data.count > 12, data.starts(with: Data("RIFF".utf8)), data[8..<12] == Data("WEBP".utf8) { readWebP(data) }
        else if data.starts(with: Data("BM".utf8)) { isComplete = true }          // a BMP has no room for metadata
    }

    private mutating func readJPEG(_ data: Data) {
        var at = 2
        while at + 4 <= data.count, data[at] == 0xFF {
            let marker = data[at + 1]
            if marker == 0xFF { at += 1; continue }                               // padding
            if marker == 0xDA || marker == 0xD9 { isComplete = true; return }     // the picture starts here
            let length = Int(data[at + 2]) << 8 | Int(data[at + 3])
            guard length >= 2, at + 2 + length <= data.count else { return }
            let content = data[(at + 4)..<(at + 2 + length)]
            switch marker {
            case 0xE0, 0xEE: break                                                // JFIF and Adobe: how to read the colors
            case 0xE1, 0xED: metadataBlocks += 1
            case 0xE2 where content.starts(with: Data("ICC_PROFILE".utf8)): hasProfile = true
            case 0xE2...0xEF: unknown += 1
            case 0xFE: text["Comment"] = String(decoding: content, as: UTF8.self)
            default: break
            }
            at += 2 + length
        }
    }

    private mutating func readPNG(_ data: Data) {
        /// Chunks that make up the picture or say how to show it.
        let picture: Set<String> = ["IHDR", "PLTE", "IDAT", "IEND", "tRNS", "gAMA", "cHRM", "sRGB", "sBIT", "cICP", "mDCV", "cLLI",
                                    "bKGD", "hIST", "pHYs", "sPLT", "orNT", "acTL", "fcTL", "fdAT", "iDOT", "CgBI", "vpAg", "caNv"]
        var at = 8
        while at + 12 <= data.count {
            let length = data[at..<(at + 4)].reduce(0) { $0 << 8 | Int($1) }
            guard at + 12 + length <= data.count else { return }
            let name = String(decoding: data[(at + 4)..<(at + 8)], as: UTF8.self)
            let content = data[(at + 8)..<(at + 8 + length)]
            switch name {
            case "IEND": isComplete = true; return
            case "iCCP": hasProfile = true
            case "eXIf": metadataBlocks += 1
            case "tEXt", "zTXt", "iTXt": readText(content, kind: name)
            case "tIME": text["Modified"] = ""
            case _ where picture.contains(name): break
            default: unknown += 1
            }
            at += 12 + length
        }
    }

    /// A keyword, a zero byte, and the text. zTXt is compressed, and so can iTXt be: then only the keyword is known.
    private mutating func readText(_ content: Data, kind: String) {
        guard let end = content.firstIndex(of: 0) else { return unknown += 1 }
        let keyword = String(decoding: content[content.startIndex..<end], as: UTF8.self)
        // XMP, or Exif and IPTC the way ImageMagick stores them.
        if keyword == "XML:com.adobe.xmp" || keyword.hasPrefix("Raw profile type") { return metadataBlocks += 1 }
        var value = ""
        if kind == "tEXt" {
            value = String(data: content[(end + 1)...], encoding: .isoLatin1) ?? ""
        } else if kind == "iTXt", content.count > keyword.utf8.count + 3, content[end + 1] == 0 {
            // Compressed or not, the method, the language and the translated keyword come before the text.
            let rest = content[(end + 3)...].split(separator: 0, maxSplits: 2, omittingEmptySubsequences: false)
            if rest.count == 3 { value = String(decoding: rest[2], as: UTF8.self) }
        }
        text[keyword] = value.isEmpty ? "Yes" : value
    }

    private mutating func readWebP(_ data: Data) {
        let picture: Set<String> = ["VP8 ", "VP8L", "VP8X", "ALPH", "ANIM", "ANMF"]
        var at = 12
        while at + 8 <= data.count {
            let name = String(decoding: data[at..<(at + 4)], as: UTF8.self)
            let length = data[(at + 4)..<(at + 8)].reversed().reduce(0) { $0 << 8 | Int($1) }
            switch name {
            case "ICCP": hasProfile = true
            case "EXIF", "XMP ": metadataBlocks += 1
            case _ where picture.contains(name): break
            default: unknown += 1
            }
            at += 8 + length + length % 2
        }
        isComplete = at >= data.count
    }
}
