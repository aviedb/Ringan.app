import SwiftUI

// MARK: - Settings ▸ General ▸ Updates

/// The Updates section of Settings ▸ General. Plain values in, so it can be previewed without Sparkle running.
struct UpdatesSection: View {
    @Binding var checksAutomatically: Bool
    @Binding var downloadsAutomatically: Bool
    let currentVersion: String
    let lastCheck: Date?
    let availableVersion: String?
    let canCheck: Bool
    let check: () -> Void

    private var lastCheckText: String {
        guard let lastCheck else { return "Not checked yet" }
        return "Last checked " + lastCheck.formatted(.relative(presentation: .named))
    }

    var body: some View {
        Section {
            Toggle("Check for updates automatically", isOn: $checksAutomatically)
            Toggle("Download and install updates automatically", isOn: $downloadsAutomatically)
                .disabled(!checksAutomatically)
            LabeledContent {
                Button(availableVersion == nil ? "Check Now" : "Update…", action: check)
                    .disabled(!canCheck)
            } label: {
                if let availableVersion {
                    Text("Ringan \(availableVersion) is available")
                    Text("You have \(currentVersion)")
                } else {
                    Text("Ringan \(currentVersion)")
                    Text(lastCheckText)
                }
            }
        } header: {
            Text("Updates")
        } footer: {
            Text("Ringan checks GitHub once a day. The check sends only Ringan's version number; your files never leave your Mac. Updates wait until nothing is running.")
        }
    }
}

// MARK: - Menu bar panel

/// Shown in the menu bar panel when a scheduled check found an update, instead of a window popping up.
struct UpdateAvailableRow: View {
    let version: String
    let install: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "arrow.down.circle")
                .foregroundStyle(Color.accentColor)
                .accessibilityHidden(true)
            Text("Ringan \(version) is available")
                .font(.callout)
            Spacer(minLength: 8)
            Button("Update…", action: install)
                .controlSize(.small)
        }
        .padding(10)
        .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}
