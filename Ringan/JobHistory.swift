import Foundation
import Combine

/// One finished run from the main window: which files, which action, and how many bytes went in and came out.
struct JobRecord: Codable, Identifiable, Equatable {
    var id = UUID()
    var date = Date()
    /// "IMG_2041.HEIC", "Screenshots (24 files)" or "3 files".
    var name: String
    var fileCount: Int
    var kind: String
    var actionTitle: String
    var actionSymbol: String
    var inBytes: Int64
    var outBytes: Int64
    /// What was made, such as "39 files", when `inBytes` is 0 because there is nothing to compare with.
    var made: String? = nil

    var symbol: String {
        switch kind {
        case MediaKind.video.rawValue: return "film"
        case MediaKind.pdf.rawValue: return "doc.richtext"
        default: return fileCount > 1 ? "photo.on.rectangle" : "photo"
        }
    }

    /// "48 MB → 6 MB (87% smaller)", or "… (12% larger)" when the result grew. "39 files, 1.1 MB" for new files.
    var outcome: String {
        if let made { return fileCount > 1 ? "\(made) each, \(formatBytes(outBytes))" : "\(made), \(formatBytes(outBytes))" }
        let base = "\(formatBytes(inBytes)) → \(formatBytes(outBytes))"
        guard inBytes > 0 else { return base }
        let change = Int((abs(1 - Double(outBytes) / Double(inBytes)) * 100).rounded())
        if outBytes < inBytes { return "\(base) (\(change)% smaller)" }
        if outBytes > inBytes { return "\(base) (\(change)% larger)" }
        return "\(base) (same size)"
    }

    /// The same as `outcome`, worded for VoiceOver.
    var spokenOutcome: String {
        outcome.replacingOccurrences(of: "→", with: "to")
    }
}

/// The runs finished in the main window, newest first, plus running totals. Saved between launches.
@MainActor
final class JobHistory: ObservableObject {
    @Published private(set) var jobs: [JobRecord] = []
    /// Bytes saved by every run so far. Runs whose results came out larger add nothing.
    @Published private(set) var totalSavedBytes: Int64 = 0
    @Published private(set) var totalFiles: Int = 0
    /// When off, finished runs aren't recorded and the empty window shows no history. What's stored stays until cleared.
    @Published var isEnabled: Bool {
        didSet { UserDefaults.standard.set(isEnabled, forKey: Self.enabledKey) }
    }

    var isEmpty: Bool { jobs.isEmpty && totalSavedBytes == 0 && totalFiles == 0 }

    private static let key = "jobHistory"
    private static let enabledKey = "jobHistoryEnabled"
    private static let limit = 50

    private struct Stored: Codable {
        var jobs: [JobRecord]
        var totalSavedBytes: Int64
        var totalFiles: Int
    }

    init() {
        isEnabled = UserDefaults.standard.object(forKey: Self.enabledKey) as? Bool ?? true
        if let data = UserDefaults.standard.data(forKey: Self.key),
           let stored = try? JSONDecoder().decode(Stored.self, from: data) {
            jobs = stored.jobs
            totalSavedBytes = stored.totalSavedBytes
            totalFiles = stored.totalFiles
        }
    }

    /// For previews only.
    init(jobs: [JobRecord], totalSavedBytes: Int64, totalFiles: Int) {
        isEnabled = true
        self.jobs = jobs
        self.totalSavedBytes = totalSavedBytes
        self.totalFiles = totalFiles
    }

    func record(_ job: JobRecord) {
        guard isEnabled else { return }
        jobs.insert(job, at: 0)
        if jobs.count > Self.limit { jobs.removeLast(jobs.count - Self.limit) }
        // New files (icons) have no original to compare with, so they don't belong in "saved across 12 files".
        if job.made == nil {
            totalSavedBytes += max(0, job.inBytes - job.outBytes)
            totalFiles += job.fileCount
        }
        save()
    }

    func clear() {
        jobs = []
        totalSavedBytes = 0
        totalFiles = 0
        UserDefaults.standard.removeObject(forKey: Self.key)
    }

    private func save() {
        let stored = Stored(jobs: jobs, totalSavedBytes: totalSavedBytes, totalFiles: totalFiles)
        if let data = try? JSONEncoder().encode(stored) {
            UserDefaults.standard.set(data, forKey: Self.key)
        }
    }

    /// "IMG_2041.HEIC" for one file, "Screenshots (24 files)" when they share a folder, else "3 files".
    static func jobName(for urls: [URL]) -> String {
        guard let first = urls.first else { return "" }
        if urls.count == 1 { return first.lastPathComponent }
        let folders = Set(urls.map { $0.deletingLastPathComponent().standardizedFileURL })
        if folders.count == 1, let folder = folders.first {
            return "\(folder.lastPathComponent) (\(urls.count) files)"
        }
        return "\(urls.count) files"
    }
}
