import SwiftUI
import AppKit

// MARK: - What every action has in common

/// A heading on the start screen, such as "Make smaller", with the actions under it.
struct ActionGroup<Action: Hashable> {
    let title: String
    let tint: Color
    let actions: [Action]
}

/// Image, video and PDF actions all look the same in the start screen, the action switcher, the menus and Help.
protocol WorkspaceAction: Hashable, Identifiable {
    var title: String { get }
    var subtitle: String { get }
    var symbol: String { get }
    static var groups: [ActionGroup<Self>] { get }
}

extension WorkspaceAction {
    /// The actions in the order they are shown, which is also their ⌘1…⌘9 order.
    static var ordered: [Self] { groups.flatMap { $0.actions } }

    var tint: Color {
        Self.groups.first { $0.actions.contains(self) }?.tint ?? .accentColor
    }

    /// 1…9, for ⌘1…⌘9.
    var number: Int? {
        guard let index = Self.ordered.firstIndex(of: self), index < 9 else { return nil }
        return index + 1
    }

    /// The shortcut as shown next to the action: "⌘1". Create icons comes tenth, so it has a letter instead.
    var shortcutKeys: String? {
        if let number { return "⌘\(number)" }
        return self as? ImageAction == .icons ? "⇧⌘I" : nil
    }
}

private enum GroupTint {
    static let smaller = Color.green
    static let edit = Color.blue
    static let enhance = Color.purple
    static let export = Color.orange
    static let privacy = Color.pink
}

extension ImageAction: WorkspaceAction {
    static var groups: [ActionGroup<ImageAction>] {
        [
            ActionGroup(title: "Make smaller", tint: GroupTint.smaller, actions: [.optimize, .compress, .resize]),
            ActionGroup(title: "Edit", tint: GroupTint.edit, actions: [.crop, .rotate, .convert]),
            ActionGroup(title: "Enhance", tint: GroupTint.enhance, actions: [.removeBackground, .beautify]),
            ActionGroup(title: "Privacy", tint: GroupTint.privacy, actions: [.metadata]),
            // After Privacy, so the actions before it keep their ⌘1…⌘9.
            ActionGroup(title: "Export", tint: GroupTint.export, actions: [.icons])
        ]
    }
}

extension VideoAction: WorkspaceAction {
    static var groups: [ActionGroup<VideoAction>] {
        [
            ActionGroup(title: "Make smaller", tint: GroupTint.smaller, actions: [.optimize, .compress, .downscale]),
            ActionGroup(title: "Edit", tint: GroupTint.edit, actions: [.edit, .convert]),
            ActionGroup(title: "Export", tint: GroupTint.export, actions: [.frame])
        ]
    }
}

extension PDFAction: WorkspaceAction {
    static var groups: [ActionGroup<PDFAction>] {
        [
            ActionGroup(title: "Make smaller", tint: GroupTint.smaller, actions: [.optimize, .compress]),
            ActionGroup(title: "Pages", tint: GroupTint.edit, actions: [.organize]),
            ActionGroup(title: "Export", tint: GroupTint.export, actions: [.toImages])
        ]
    }
}

// MARK: - The current action, whatever kind of file is in the window

/// What the toolbar, menus and keyboard shortcuts need to know about the chosen action.
struct ActionSummary {
    let title: String
    let symbol: String
    let tint: Color
}

extension Workspace {
    var currentActionSummary: ActionSummary? {
        switch activeKind {
        case .image: return action.map { ActionSummary(title: $0.title, symbol: $0.symbol, tint: $0.tint) }
        case .video: return videoAction.map { ActionSummary(title: $0.title, symbol: $0.symbol, tint: $0.tint) }
        case .pdf: return pdfAction.map { ActionSummary(title: $0.title, symbol: $0.symbol, tint: $0.tint) }
        }
    }

    /// Actions can't be switched while one is running, or while its results wait to be saved. An action that shows its
    /// result live has nothing waiting that couldn't be made again.
    var canSwitchAction: Bool { !items.isEmpty && !isRunning && (!hasPendingResults || showsResultLive) }

    /// The names of the current kind's actions, in ⌘1…⌘9 order.
    var actionTitlesInOrder: [(title: String, symbol: String)] {
        switch activeKind {
        case .image: return ImageAction.ordered.map { ($0.title, $0.symbol) }
        case .video: return VideoAction.ordered.map { ($0.title, $0.symbol) }
        case .pdf: return PDFAction.ordered.map { ($0.title, $0.symbol) }
        }
    }

    /// ⌘1…⌘9.
    func chooseAction(number: Int) {
        guard canSwitchAction, number >= 1 else { return }
        let index = number - 1
        switch activeKind {
        case .image: if index < ImageAction.ordered.count { choose(ImageAction.ordered[index]) }
        case .video: if index < VideoAction.ordered.count { chooseVideo(VideoAction.ordered[index]) }
        case .pdf: if index < PDFAction.ordered.count { choosePDF(PDFAction.ordered[index]) }
        }
    }

    /// Back to the start screen that lists every action (⌘0).
    func showAllActions() {
        guard canSwitchAction else { return }
        dropLiveResults()
        switch activeKind {
        case .image:
            action = nil
            cropPreview = nil
        case .video: videoAction = nil
        case .pdf: pdfAction = nil
        }
    }
}

nonisolated extension ImageAction {
    /// The picture in the middle already is the result, so these have no Run button (see `Workspace.showsResultLive`).
    var showsResultLive: Bool { [.crop, .rotate, .beautify, .icons].contains(self) }
}

// MARK: - Start screen: every action, grouped

/// Shown right after files are added: "What would you like to do?" with the actions in groups.
struct ActionStartView<Action: WorkspaceAction>: View {
    let heading: String
    let choose: (Action) -> Void
    /// An extra line under a card, such as "Works on the selected video".
    var note: (Action) -> String? = { _ in nil }

    private let columns = [GridItem(.adaptive(minimum: 230), spacing: 12)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(heading)
                        .font(.system(size: 24, weight: .bold))
                    Text("You can switch to another action later from the toolbar, or with \("⌘1 to ⌘\(min(9, Action.ordered.count))".unbroken).")
                        .foregroundStyle(.secondary)
                }

                ForEach(Action.groups, id: \.title) { group in
                    VStack(alignment: .leading, spacing: 10) {
                        Text(group.title.uppercased())
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .tracking(0.6)
                        UniformCardGrid(columns: columns, spacing: 12) {
                            ForEach(group.actions) { action in
                                ActionCard(action: action, note: note(action)) { choose(action) }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 32)
            .padding(.vertical, 28)
            .frame(maxWidth: 980, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background(CanvasBackground())
    }
}

private struct ActionCard<Action: WorkspaceAction>: View {
    let action: Action
    let note: String?
    let choose: () -> Void

    var body: some View {
        Button(action: choose) {
            HStack(alignment: .top, spacing: 12) {
                ActionIcon(symbol: action.symbol, tint: action.tint, size: 38)
                VStack(alignment: .leading, spacing: 3) {
                    Text(action.title)
                        .font(.system(size: 14, weight: .semibold))
                    Text(action.subtitle)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    if let note {
                        Text(note)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(action.tint)
                            .padding(.top, 2)
                    }
                }
                Spacer(minLength: 0)
                if let keys = action.shortcutKeys {
                    KeyCaps(keys: keys)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .uniformCardHeight(minimum: 88)
            .cardSurface()
            .contentShape(RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous))
        }
        .buttonStyle(AppButtonStyle(.card))
        .accessibilityLabel(action.title)
        .accessibilityHint(action.subtitle)
    }
}

// MARK: - Toolbar: the action switcher

/// The button in the middle of the toolbar that names the current action. Clicking it lists every action.
struct ActionSwitcher: View {
    @EnvironmentObject private var workspace: Workspace
    @State private var showList = false

    var body: some View {
        if let summary = workspace.currentActionSummary {
            Button {
                showList.toggle()
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: summary.symbol)
                        .foregroundStyle(summary.tint)
                    Text(summary.title)
                        .fontWeight(.semibold)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        // Lets the title shrink in a narrow window, so the toolbar makes room by truncating it
                        // instead of moving the buttons on the right into the overflow menu.
                        .layoutPriority(-1)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 4)
            }
            .disabled(!workspace.canSwitchAction)
            .help(workspace.canSwitchAction ? "Switch to another action"
                  : workspace.isRunning ? "Wait for the run to finish to switch actions"
                  : "Continue with the results, or save or discard them, to switch actions")
            .popover(isPresented: $showList, arrowEdge: .bottom) {
                switcherList
            }
            .accessibilityLabel("Action: \(summary.title)")
        }
    }

    @ViewBuilder
    private var switcherList: some View {
        switch workspace.activeKind {
        case .image:
            ActionSwitcherList(current: workspace.action) { workspace.choose($0); showList = false }
                allActions: { workspace.showAllActions(); showList = false }
        case .video:
            ActionSwitcherList(current: workspace.videoAction) { workspace.chooseVideo($0); showList = false }
                allActions: { workspace.showAllActions(); showList = false }
        case .pdf:
            ActionSwitcherList(current: workspace.pdfAction) { workspace.choosePDF($0); showList = false }
                allActions: { workspace.showAllActions(); showList = false }
        }
    }
}

private struct ActionSwitcherList<Action: WorkspaceAction>: View {
    let current: Action?
    let choose: (Action) -> Void
    let allActions: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Action.groups, id: \.title) { group in
                VStack(alignment: .leading, spacing: 2) {
                    Text(group.title.uppercased())
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .tracking(0.5)
                        .padding(.horizontal, 8)
                    ForEach(group.actions) { action in
                        SwitcherRow(action: action, selected: action == current) { choose(action) }
                    }
                }
            }
            Divider()
            Button(action: allActions) {
                HStack {
                    Label("All Actions", systemImage: "square.grid.2x2")
                    Spacer()
                    KeyCaps(keys: "⌘0")
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .contentShape(Rectangle())
            }
            .buttonStyle(AppButtonStyle(.plain))
        }
        .padding(10)
        .frame(width: 300)
    }
}

private struct SwitcherRow<Action: WorkspaceAction>: View {
    let action: Action
    let selected: Bool
    let choose: () -> Void

    var body: some View {
        Button(action: choose) {
            HStack(spacing: 10) {
                ActionIcon(symbol: action.symbol, tint: action.tint, size: 24)
                Text(action.title)
                    .fontWeight(selected ? .semibold : .regular)
                Spacer()
                if selected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Color.accentColor)
                }
                if let keys = action.shortcutKeys {
                    KeyCaps(keys: keys)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(AppButtonStyle(.plain))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
