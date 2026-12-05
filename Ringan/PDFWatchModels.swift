import Foundation
import Combine

// MARK: - What a watched PDF folder does

nonisolated enum PDFWatchTask: String, CaseIterable, Identifiable, Codable {
    case optimize, compress

    var id: String { rawValue }

    var title: String {
        switch self {
        case .optimize: return "Smart optimize"
        case .compress: return "Compress to an exact target size"
        }
    }

    var shortTitle: String {
        switch self {
        case .optimize: return "Smart optimize"
        case .compress: return "Compress to size"
        }
    }

    var workingTitle: String {
        switch self {
        case .optimize: return "Optimizing…"
        case .compress: return "Compressing…"
        }
    }

    var action: PDFAction {
        switch self {
        case .optimize: return .optimize
        case .compress: return .compress
        }
    }
}

nonisolated struct PDFWatchRule: Codable, Identifiable {
    var id = UUID()
    var path: String
    var enabled = true
    var task: PDFWatchTask = .optimize
    var optimize = PDFOptimizeSettings()
    var compress = PDFCompressSettings()
    var originalHandling: OriginalHandling = .trash
    var onlyIfSmaller = true

    var folderURL: URL { URL(fileURLWithPath: path, isDirectory: true) }
    var folderName: String { folderURL.lastPathComponent.isEmpty ? path : folderURL.lastPathComponent }

    init(path: String) {
        self.path = path
    }

    private enum CodingKeys: String, CodingKey {
        case id, path, enabled, task, optimize, compress, originalHandling, onlyIfSmaller
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        path = try container.decode(String.self, forKey: .path)
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        task = try container.decodeIfPresent(PDFWatchTask.self, forKey: .task) ?? .optimize
        optimize = try container.decodeIfPresent(PDFOptimizeSettings.self, forKey: .optimize) ?? optimize
        compress = try container.decodeIfPresent(PDFCompressSettings.self, forKey: .compress) ?? compress
        originalHandling = try container.decodeIfPresent(OriginalHandling.self, forKey: .originalHandling) ?? .trash
        onlyIfSmaller = try container.decodeIfPresent(Bool.self, forKey: .onlyIfSmaller) ?? true
    }
}

// MARK: - Saved list (separate from the image and video folders)

@MainActor
final class PDFRuleStore: ObservableObject {
    @Published var rules: [PDFWatchRule] {
        didSet { save() }
    }

    private let key = "pdfWatchRules"

    init() {
        if let data = UserDefaults.standard.data(forKey: "pdfWatchRules"),
           let decoded = try? JSONDecoder().decode([PDFWatchRule].self, from: data) {
            rules = decoded
        } else {
            rules = []
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(rules) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    /// Adds a rule for the folder (unless it's already watched) and returns its id.
    @discardableResult
    func addFolder(_ url: URL) -> UUID {
        if let existing = rules.first(where: { $0.path == url.path }) { return existing.id }
        let rule = PDFWatchRule(path: url.path)
        rules.append(rule)
        return rule.id
    }
}
