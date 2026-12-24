import SwiftUI
import AppKit

// MARK: - Rotate & flip

/// Laid out like Crop: a preview of the selected image, and the controls next to it (or below it, in a narrow
/// window). The buttons turn every image or only the selected one, and each image keeps its own turn, so all of them can
/// be turned and one put right after that. The preview changes straight away, before and after a run. Nothing is written
/// until the main button at the bottom of the window is pressed.
struct RotatePanel: View {
    @EnvironmentObject private var workspace: Workspace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if let item = workspace.selectedItem, item.kind == .image {
            ActionLayout {
                // Always the original with the turn drawn on top, which is what the result looks like.
                RotatePreview(url: item.url, settings: workspace.rotation(of: item))
                    .id(item.id)
            } inspector: {
                controls(for: workspace.rotation(of: item))
            }
        } else {
            EmptyStateView(symbol: "photo", title: "Select an image in the list to rotate or flip it")
        }
    }

    // MARK: Controls

    private func controls(for rotation: RotateSettings) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            ImageActionHeader(action: .rotate)

            Group {
                if workspace.imageCount > 1 {
                    InspectorSection(title: "Change") {
                        Picker("Change", selection: $workspace.rotatesAllImages) {
                            Text("This image").tag(false)
                            Text("All \(workspace.imageCount) images").tag(true)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                    }
                }

                InspectorSection(title: "Rotate") {
                    HStack(spacing: 6) {
                        operationButton(.rotateLeft)
                        operationButton(.rotateRight)
                    }
                }

                InspectorSection(title: "Flip") {
                    HStack(spacing: 6) {
                        operationButton(.flipHorizontal)
                        operationButton(.flipVertical)
                    }
                }

                InspectorSection(title: "Result") {
                    Text(rotation.summary)
                        .font(.callout)
                        .foregroundStyle(rotation.isUnchanged ? .secondary : .primary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button(workspace.rotatesAllImages && workspace.imageCount > 1 ? "Reset All" : "Reset") {
                        change { $0.reset() }
                    }
                    .disabled(workspace.imagesToRotate.allSatisfy { workspace.rotation(of: $0).isUnchanged })
                }
            }
            .disabled(workspace.isRunning)

            InspectorNote("The original files aren't changed. HEIC files are saved as JPG.")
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

    private func change(_ edit: (inout RotateSettings) -> Void) {
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.2)) {
            workspace.rotate(edit)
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
                    Text("No preview for this file, but it can still be turned.")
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
