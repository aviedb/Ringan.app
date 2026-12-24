import SwiftUI

/// The empty main window: one line, one button, and a footer of real state (total saved, the last three runs,
/// the last-used action and the watched folders). Two type sizes: .title3 for the line, .body for the rest.
/// The whole window is the drop target (see RootView); this view only draws the highlight.
struct HomeView: View {
    let isTargeted: Bool
    let jobs: [JobRecord]
    let totalSavedBytes: Int64
    let totalFiles: Int
    let watchedFolders: Int
    let watchingPaused: Bool
    let notice: String?
    let choose: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var recent: ArraySlice<JobRecord> { jobs.prefix(3) }
    private var hasFooter: Bool { !jobs.isEmpty || watchedFolders > 0 }

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 24)

            VStack(spacing: 14) {
                Image(systemName: "arrow.down.doc")
                    .font(.title3)
                    .imageScale(.large)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text("Drop files or a folder anywhere")
                    .font(.title3)
                Button("Choose Files…", action: choose)
                    .primaryButtonStyle()
                    .controlSize(.large)
                    .help("Choose images, videos or PDFs (⌘O)")
                Text("or paste with ⌘V")
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Or paste files with Command V")
                if let notice {
                    Label(notice, systemImage: "exclamationmark.circle")
                        .foregroundStyle(.orange)
                        .multilineTextAlignment(.center)
                }
            }
            .padding(.horizontal, 24)

            Spacer(minLength: 24)

            if hasFooter {
                footer
                    .frame(maxWidth: 560)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 20)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.accentColor, lineWidth: 3)
                .padding(6)
                .opacity(isTargeted ? 1 : 0)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: isTargeted)
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !recent.isEmpty {
                HStack {
                    Text("Recent")
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    if totalFiles > 0 {
                        Text("\(formatBytes(totalSavedBytes)) saved across \(totalFiles) \(totalFiles == 1 ? "file" : "files")")
                            .monospacedDigit()
                    }
                }
                .foregroundStyle(.secondary)
                .padding(.bottom, 6)

                ForEach(recent) { job in
                    Divider()
                    HStack(spacing: 10) {
                        Image(systemName: job.symbol)
                            .foregroundStyle(.secondary)
                            .frame(width: 20)
                            .accessibilityHidden(true)
                        Text(job.name)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: 12)
                        Text(job.outcome)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 7)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("\(job.name), \(job.actionTitle), \(job.spokenOutcome)")
                    .help("\(job.actionTitle) · \(job.date.formatted(date: .abbreviated, time: .shortened))")
                }
                Divider()
            }

            HStack(spacing: 16) {
                if let last = jobs.first {
                    Label("Last used: \(last.actionTitle)", systemImage: last.actionSymbol)
                }
                Spacer()
                if watchedFolders > 0 {
                    Label(watchingPaused
                          ? "Folder watching paused"
                          : "Watching \(watchedFolders) \(watchedFolders == 1 ? "folder" : "folders")",
                          systemImage: watchingPaused ? "pause.circle" : "eye")
                }
            }
            .foregroundStyle(.secondary)
            .padding(.top, 8)
        }
    }
}
