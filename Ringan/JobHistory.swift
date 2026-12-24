import Foundation
import Combine

/// One run from the main window whose results were saved or copied: which files, which action, and how many bytes
/// went in and came out.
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
        guard inBytes > 0 else { return formatBytes(outBytes) }
        let change = percentChange(from: inBytes, to: outBytes)
        if change == 0 { return "\(base) (same size)" }
        if outBytes < inBytes { return "\(base) (\(change)% smaller)" }
        if outBytes > inBytes { return "\(base) (\(change)% larger)" }
        return "\(base) (same size)"
    }

    /// The same as `outcome`, worded for VoiceOver.
    var spokenOutcome: String {
        outcome.replacingOccurrences(of: "→", with: "to")
    }
}

// MARK: - Which actions save space

// These keep what's in the file and only make it smaller. A crop, a trimmed video or a single frame is smaller too, but
// because part of it is gone, so those don't count as saved space.

nonisolated extension ImageAction {
    var savesSpace: Bool { [.optimize, .compress, .resize, .convert].contains(self) }
}

nonisolated extension VideoAction {
    /// Converting to audio only drops the picture, so that doesn't count.
    func savesSpace(convertingTo format: VideoFormat) -> Bool {
        self == .convert ? format.group != .audio : [.optimize, .compress, .downscale].contains(self)
    }
}

nonisolated extension PDFAction {
    var savesSpace: Bool { [.optimize, .compress].contains(self) }
}

// MARK: - The history

/// The runs from the main window whose results were kept, newest first, plus running totals. Saved between launches.
@MainActor
final class JobHistory: ObservableObject {
    @Published private(set) var jobs: [JobRecord] = []
    /// Bytes saved by every result that was saved or copied (see `savesSpace`). Each file counts once.
    @Published private(set) var totalSavedBytes: Int64 = 0
    /// How many files became smaller that way.
    @Published private(set) var totalFiles: Int = 0
    /// When off, runs aren't recorded and the empty window shows no history. What's stored stays until cleared.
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
        /// Version 1.2 and older added up every run. nil for those.
        var countsOnlySavedSpace: Bool?
    }

    init() {
        isEnabled = UserDefaults.standard.object(forKey: Self.enabledKey) as? Bool ?? true
        if let data = UserDefaults.standard.data(forKey: Self.key),
           let stored = try? JSONDecoder().decode(Stored.self, from: data) {
            jobs = stored.jobs
            totalSavedBytes = stored.totalSavedBytes
            totalFiles = stored.totalFiles
            if stored.countsOnlySavedSpace == nil { removeOtherActionsFromTotals() }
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
        save()
    }

    /// More of a run's results were kept, or they were made again after a setting changed: its record shows the
    /// new outcome.
    func replace(_ id: UUID, with job: JobRecord) {
        guard isEnabled, let index = jobs.firstIndex(where: { $0.id == id }) else { return }
        var updated = job
        updated.id = id
        jobs[index] = updated
        save()
    }

    /// `files` are the ones that weren't counted before.
    func addSavedSpace(_ bytes: Int64, files: Int) {
        guard isEnabled, bytes > 0 else { return }
        totalSavedBytes += bytes
        totalFiles += files
        save()
    }

    /// Version 1.2 and older also counted crops, frames and other new files as saved space. The runs still in the list
    /// can be taken out again; older ones aren't known any more.
    private func removeOtherActionsFromTotals() {
        let saving = Set(ImageAction.allCases.filter(\.savesSpace).map(\.title)
                         + VideoAction.allCases.filter { $0.savesSpace(convertingTo: .mp4H264) }.map(\.title)
                         + PDFAction.allCases.filter(\.savesSpace).map(\.title))
        for job in jobs where job.made == nil && !(saving.contains(job.actionTitle) && job.outBytes < job.inBytes) {
            totalSavedBytes = max(0, totalSavedBytes - max(0, job.inBytes - job.outBytes))
            totalFiles = max(0, totalFiles - job.fileCount)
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
        let stored = Stored(jobs: jobs, totalSavedBytes: totalSavedBytes, totalFiles: totalFiles,
                            countsOnlySavedSpace: true)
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
