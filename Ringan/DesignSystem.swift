import SwiftUI
import AppKit

// MARK: - Measurements

/// The few sizes the whole app shares, so every screen lines up the same way.
enum Metrics {
    static let inspectorWidth: CGFloat = 300
    /// Below this width, the inspector moves under the canvas.
    static let inspectorBreakpoint: CGFloat = 680
    static let cornerRadius: CGFloat = 12
    static let cardRadius: CGFloat = 14
    static let inspectorPadding: CGFloat = 18
}

// MARK: - Surfaces

extension View {
    /// The look of anything that floats above the content: toasts, overlays, compare labels.
    /// Liquid Glass on macOS 26 and later, a material with a hairline and shadow before that.
    @ViewBuilder
    func floatingSurface<S: Shape>(in shape: S) -> some View {
        if #available(macOS 26.0, *) {
            self.glassEffect(.regular, in: shape)
        } else {
            self
                .background(.regularMaterial, in: shape)
                .overlay(shape.stroke(Color.primary.opacity(0.10), lineWidth: 1))
                .shadow(color: .black.opacity(0.18), radius: 12, x: 0, y: 4)
        }
    }

    /// The main button of a screen (Run, Save). Liquid Glass on macOS 26 and later.
    @ViewBuilder
    func primaryButtonStyle() -> some View {
        if #available(macOS 26.0, *) {
            self.buttonStyle(.glassProminent)
        } else {
            self.buttonStyle(.borderedProminent)
        }
    }

    /// A card on the canvas or in the inspector: a soft fill with a hairline edge.
    func cardSurface(radius: CGFloat = Metrics.cardRadius) -> some View {
        self
            .background(Color(nsColor: .controlBackgroundColor),
                        in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08)))
    }
}

/// The background behind pictures, like Preview's: a little darker than the window, so pictures stand out.
struct CanvasBackground: View {
    var body: some View {
        Color(nsColor: .underPageBackgroundColor)
    }
}

// MARK: - Canvas and inspector

/// Every action uses this one layout: the file in the middle (the canvas) and the action's settings on the
/// right (the inspector). In a narrow window the settings move under the canvas and the two scroll together.
struct ActionLayout<Canvas: View, Inspector: View>: View {
    /// For a canvas with controls under the picture, such as Edit: in a lower window it scrolls,
    /// so the controls never push the picture out.
    var canvasMinHeight: CGFloat = 0
    @ViewBuilder var canvas: Canvas
    @ViewBuilder var inspector: Inspector

    var body: some View {
        GeometryReader { geometry in
            if geometry.size.width >= Metrics.inspectorBreakpoint {
                HStack(spacing: 0) {
                    Group {
                        if canvasMinHeight > 0 {
                            ScrollView {
                                canvas.frame(height: max(canvasMinHeight, geometry.size.height))
                            }
                            .scrollBounceBehavior(.basedOnSize)
                        } else {
                            canvas
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(CanvasBackground())
                    Divider()
                    ScrollView {
                        inspector
                            .padding(Metrics.inspectorPadding)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(width: Metrics.inspectorWidth)
                    .background(Color(nsColor: .windowBackgroundColor))
                }
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        canvas
                            .frame(height: max(240, canvasMinHeight, min(geometry.size.height * 0.55, 440)))
                            .frame(maxWidth: .infinity)
                            .background(CanvasBackground())
                        Divider()
                        inspector
                            .padding(Metrics.inspectorPadding)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
    }
}

/// The top of an inspector: the action's icon, name and a one-line description.
struct InspectorHeader: View {
    let symbol: String
    let title: String
    let subtitle: String
    var tint: Color = .accentColor

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ActionIcon(symbol: symbol, tint: tint, size: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(subtitle)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.bottom, 2)
    }
}

/// A group of settings with a small heading.
struct InspectorSection<Content: View>: View {
    let title: String
    var trailing: String? = nil
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 8)
                if let trailing {
                    Text(trailing)
                        .font(.subheadline)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Small explanatory text under a setting.
struct InspectorNote: View {
    let text: String
    var symbol: String? = nil

    init(_ text: String, symbol: String? = nil) {
        self.text = text
        self.symbol = symbol
    }

    var body: some View {
        Group {
            if let symbol {
                Label(text, systemImage: symbol)
            } else {
                Text(text)
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// Longer explanations that most people don't need, folded away.
struct InspectorDetails<Content: View>: View {
    var title = "How it works"
    @ViewBuilder var content: Content
    @State private var expanded = false

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: 6) { content }
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6)
        } label: {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
        }
    }
}

/// A rounded square with an action's symbol, tinted by its group.
struct ActionIcon: View {
    let symbol: String
    var tint: Color = .accentColor
    var size: CGFloat = 36

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.46, weight: .medium))
            .foregroundStyle(tint)
            .frame(width: size, height: size)
            .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: size * 0.28, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// A slider with a title, its value on the right, and words under each end.
struct LabeledSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let display: String
    var low: String? = nil
    var high: String? = nil

    var body: some View {
        InspectorSection(title: title, trailing: display) {
            WholeNumberSlider(value: $value, range: range)
                .accessibilityLabel(title)
                .accessibilityValue(display)
            if low != nil || high != nil {
                HStack {
                    Text(low ?? "")
                    Spacer()
                    Text(high ?? "")
                }
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
            }
        }
    }
}

// MARK: - Chips

/// A choice among several, such as a format or a ratio. The selected one is tinted and outlined.
/// Its text isn't: accent-colored text on an accent tint is hard to read, above all in dark mode.
struct ChipButton: View {
    let label: String
    var symbol: String? = nil
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let symbol { Image(systemName: symbol) }
                Text(label).lineLimit(1)
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(ChipStyle(selected: selected))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct ChipStyle: ButtonStyle {
    let selected: Bool

    func makeBody(configuration: Configuration) -> some View {
        ChipBody(configuration: configuration, selected: selected)
    }

    private struct ChipBody: View {
        let configuration: ButtonStyleConfiguration
        let selected: Bool
        @Environment(\.isEnabled) private var isEnabled
        @State private var hovering = false

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
            configuration.label
                .font(.system(size: 12, weight: selected ? .semibold : .regular))
                .foregroundStyle(.primary)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(
                    shape.fill(selected ? Color.accentColor.opacity(0.2)
                               : Color.primary.opacity(configuration.isPressed ? 0.14 : (hovering ? 0.09 : 0.05)))
                )
                .overlay(shape.strokeBorder(selected ? Color.accentColor : Color.primary.opacity(0.08)))
                .contentShape(shape)
                .opacity(isEnabled ? 1 : 0.45)
                .onHover { hovering = $0 }
                .animation(.easeOut(duration: 0.12), value: hovering)
                .animation(.easeOut(duration: 0.12), value: selected)
        }
    }
}

// MARK: - Notices

/// A short notice with an icon: tools to install, a warning, a tip. Can carry a command to copy, and buttons.
struct CalloutBanner<Actions: View>: View {
    let symbol: String
    var tint: Color = .orange
    let title: String
    var message: String? = nil
    var command: String? = nil
    @ViewBuilder var actions: Actions

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.callout.weight(.semibold))
                if let message {
                    Text(message)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let command { CopyableCommand(command: command) }
                HStack(spacing: 8) { actions }
                    .controlSize(.small)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(0.10), in: RoundedRectangle(cornerRadius: Metrics.cornerRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Metrics.cornerRadius, style: .continuous)
            .strokeBorder(tint.opacity(0.25)))
    }
}

extension CalloutBanner where Actions == EmptyView {
    init(symbol: String, tint: Color = .orange, title: String, message: String? = nil, command: String? = nil) {
        self.init(symbol: symbol, tint: tint, title: title, message: message, command: command) { EmptyView() }
    }
}

/// A Terminal command in a monospaced box, with a button that copies it.
struct CopyableCommand: View {
    let command: String
    var textStyle: Font.TextStyle = .caption
    var lineLimit: Int? = 2
    @State private var copied = false

    var body: some View {
        HStack(spacing: 6) {
            Text(command)
                .font(.system(textStyle, design: .monospaced))
                .textSelection(.enabled)
                .lineLimit(lineLimit)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(command, forType: .string)
                copied = true
                Task {
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                    copied = false
                }
            } label: {
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    .frame(width: 14)
            }
            .buttonStyle(.borderless)
            .help("Copy the command")
            .accessibilityLabel("Copy the command")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
    }
}

/// The friendly message shown when there is nothing to show yet.
struct EmptyStateView: View {
    let symbol: String
    let title: String
    var message: String? = nil
    var spinner = false

    var body: some View {
        VStack(spacing: 10) {
            if spinner {
                ProgressView()
            } else {
                Image(systemName: symbol)
                    .font(.system(size: 34, weight: .light))
                    .foregroundStyle(.tertiary)
            }
            Text(title)
                .font(.headline)
                .foregroundStyle(.secondary)
            if let message {
                Text(message)
                    .font(.callout)
                    .foregroundStyle(.tertiary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 320)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// A short label in a capsule, such as "−62%" or "Before".
struct Pill: View {
    let text: String
    var symbol: String? = nil
    var tint: Color = .secondary

    var body: some View {
        HStack(spacing: 3) {
            if let symbol { Image(systemName: symbol).font(.system(size: 9, weight: .bold)) }
            Text(text).font(.system(size: 11, weight: .semibold)).monospacedDigit()
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 7)
        .padding(.vertical, 2)
        .background(tint.opacity(0.14), in: Capsule())
    }
}

// MARK: - Key caps

/// A keyboard shortcut drawn like keys, for the Help window and hints.
struct KeyCaps: View {
    let keys: String

    var body: some View {
        Text(keys)
            .font(.system(size: 11, weight: .medium, design: .rounded))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(Color.primary.opacity(0.10)))
    }
}
