import SwiftUI
import AppKit

// MARK: - Rotate & flip

/// Laid out like Crop: a preview of the selected image, and the controls next to it (or below it, in a narrow
/// window). The buttons change the preview straight away. Nothing is written until the Apply button at the
/// bottom of the window is pressed. Then the same changes are made to every image in the list, and the results
/// wait there to be copied or saved, like every other action.
struct RotatePanel: View {
    @EnvironmentObject private var workspace: Workspace

    /// The finished picture of the selected image, while its result waits to be copied or saved.
    private var resultURL: URL? {
        guard let item = workspace.selectedItem, item.kind == .image,
              workspace.isStaged(item.id),
              case .done(let output, _, _, _) = item.status else { return nil }
        return output
    }

    var body: some View {
        if let item = workspace.selectedItem, item.kind == .image {
            ActionLayout {
                editor(for: item)
            } inspector: {
                controls(for: item)
            }
        } else {
            EmptyStateView(symbol: "photo", title: "Select an image in the list to rotate or flip it")
        }
    }

    // MARK: Preview

    private func editor(for item: ImageItem) -> some View {
        let result = resultURL
        // A finished result is shown as it is. Its changes are already in the file, so none are added on top.
        return RotatePreview(url: result ?? item.url,
                             settings: result == nil ? workspace.rotate : RotateSettings())
            .id("\(result == nil ? "original" : "result")-\(item.id.uuidString)")
    }

    // MARK: Controls

    private func controls(for item: ImageItem) -> some View {
        let locked = workspace.isRunning || workspace.hasPendingResults

        return VStack(alignment: .leading, spacing: 20) {
            ImageActionHeader(action: .rotate)

            InspectorSection(title: "Rotate") {
                HStack(spacing: 6) {
                    operationButton(.rotateLeft)
                    operationButton(.rotateRight)
                }
            }
            .disabled(locked)

            InspectorSection(title: "Flip") {
                HStack(spacing: 6) {
                    operationButton(.flipHorizontal)
                    operationButton(.flipVertical)
                }
            }
            .disabled(locked)

            InspectorSection(title: "Result") {
                if resultURL != nil {
                    Label("Applied. Copy or save the result below, or Discard it to start over.",
                          systemImage: "checkmark.circle.fill")
                        .font(.callout)
                        .foregroundStyle(.green)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text(workspace.rotate.summary)
                        .font(.callout)
                        .foregroundStyle(workspace.rotate.isUnchanged ? .secondary : .primary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Button("Reset") { change { $0.reset() } }
                    .disabled(locked || workspace.rotate.isUnchanged)
            }

            InspectorNote(note)
        }
    }

    private func operationButton(_ operation: RotateOperation) -> some View {
        Button {
            change { $0.apply(operation) }
        } label: {
            Label(operation.rawValue.replacingOccurrences(of: "Rotate ", with: "").replacingOccurrences(of: "Flip ", with: "").capitalized,
                  systemImage: operation.symbol)
                .frame(maxWidth: .infinity)
        }
        .controlSize(.large)
        .help(operation.rawValue)
    }

    private var note: String {
        if workspace.imageCount > 1 {
            return "Apply changes all \(workspace.imageCount) images the same way. The preview shows the selected one. HEIC files are saved as JPG."
        }
        return "Nothing changes until you press Apply. HEIC files are saved as JPG."
    }

    private func change(_ edit: (inout RotateSettings) -> Void) {
        withAnimation(.smooth(duration: 0.3)) {
            edit(&workspace.rotate)
        }
    }
}

// MARK: - The preview picture

/// The picture on a checkerboard (so see-through parts show) with a border, turned and mirrored by `settings`.
private struct RotatePreview: View {
    let url: URL
    let settings: RotateSettings

    @State private var image: CGImage?
    @State private var failed = false

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                if let image {
                    picture(image, in: geometry.size)
                } else if failed {
                    Text("A preview isn't available for this file, but Apply will still work.")
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding()
                } else {
                    ProgressView()
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
        .padding(24)
        // Reloads when the file moves (for example after Save). The old picture stays until the new one is ready.
        .task(id: url) {
            let box = await Task.detached(priority: .userInitiated) {
                SendableBox(value: ImagePreview.cgImage(url: url, maxPixel: 1600))
            }.value
            if let loaded = box.value {
                image = loaded
                failed = false
            } else if image == nil {
                failed = true
            }
        }
    }

    private func picture(_ image: CGImage, in size: CGSize) -> some View {
        let width = CGFloat(image.width)
        let height = CGFloat(image.height)

        // A quarter turn swaps the picture's width and height on screen.
        let sideways = abs(settings.angle / 90) % 2 == 1
        let boxWidth = sideways ? height : width
        let boxHeight = sideways ? width : height

        // Small pictures are not enlarged.
        let scale = min(max(size.width, 1) / boxWidth, max(size.height, 1) / boxHeight, 1)

        return ZStack {
            TransparencyGrid()
                .frame(width: boxWidth * scale, height: boxHeight * scale)
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                .shadow(color: .black.opacity(0.18), radius: 10, x: 0, y: 3)

            // Turned first, then mirrored left to right, which is the order the final result is made in.
            Image(decorative: image, scale: 1)
                .resizable()
                .frame(width: width * scale, height: height * scale)
                .rotationEffect(.degrees(Double(settings.angle)))
                .scaleEffect(x: settings.mirrored ? -1 : 1, y: 1)
        }
    }
}
