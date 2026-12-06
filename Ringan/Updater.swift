import AppKit
import Combine
import Sparkle

/// In-app updates, through Sparkle.
///
/// - Ringan checks its update feed (`SUFeedURL` in Ringan-Info.plist) once a day.
/// - Gentle reminders: a scheduled check that finds an update doesn't pop a window over other apps. Unless a
///   Ringan window is in front, it only sets `availableVersion`, which the menu bar panel and Settings show.
///   Clicking there calls `checkForUpdates()`, which brings Sparkle's update window up.
/// - Installing never interrupts work: the relaunch waits while `AppContext.isBusy`.
@MainActor
final class UpdateController: NSObject, ObservableObject {
    /// The version of an update that was found but not shown yet, such as "1.2.0". nil when there is none.
    @Published private(set) var availableVersion: String?
    /// False while a check or an update is already in progress.
    @Published private(set) var canCheckForUpdates = false
    @Published private(set) var lastCheck: Date?

    private var controller: SPUStandardUpdaterController!
    private var cancellables = Set<AnyCancellable>()

    override init() {
        super.init()
        controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: self, userDriverDelegate: self)
        let updater = controller.updater
        updater.publisher(for: \.canCheckForUpdates)
            .receive(on: RunLoop.main)
            .sink { [weak self] value in self?.canCheckForUpdates = value }
            .store(in: &cancellables)
        updater.publisher(for: \.lastUpdateCheckDate)
            .receive(on: RunLoop.main)
            .sink { [weak self] value in self?.lastCheck = value }
            .store(in: &cancellables)
    }

    /// Checks now, or brings an update that was already found to the front.
    func checkForUpdates() {
        controller.checkForUpdates(nil)
    }

    var automaticallyChecks: Bool {
        get { controller.updater.automaticallyChecksForUpdates }
        set {
            objectWillChange.send()
            controller.updater.automaticallyChecksForUpdates = newValue
        }
    }

    var automaticallyDownloads: Bool {
        get { controller.updater.automaticallyDownloadsUpdates }
        set {
            objectWillChange.send()
            controller.updater.automaticallyDownloadsUpdates = newValue
        }
    }

    /// "1.0.0 (12)", from the running app.
    static var currentVersion: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
    }

    // MARK: Waiting until Ringan is idle

    private var relaunchWaiter: Task<Void, Never>?

    private func relaunchWhenIdle(_ install: @escaping () -> Void) {
        relaunchWaiter?.cancel()
        relaunchWaiter = Task { @MainActor in
            while AppContext.shared.isBusy {
                try? await Task.sleep(for: .seconds(2))
                if Task.isCancelled { return }
            }
            install()
        }
    }
}

// MARK: - Sparkle delegates

extension UpdateController: SPUUpdaterDelegate {
    /// Betas (tags like v1.2.0-beta.1) are published on the "beta" channel. A beta build keeps receiving betas;
    /// anyone else can opt in with `defaults write love.avied-tias.ringan betaUpdates -bool YES`.
    func allowedChannels(for updater: SPUUpdater) -> Set<String> {
        let runningBeta = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String)?.contains("-") ?? false
        return runningBeta || UserDefaults.standard.bool(forKey: "betaUpdates") ? ["beta"] : []
    }

    /// Hold the relaunch while a job runs, a watched folder is mid-file, the model downloads, or results are
    /// waiting to be saved (a relaunch would lose them). Sparkle installs as soon as `install` is called.
    func updater(_ updater: SPUUpdater,
                 shouldPostponeRelaunchForUpdate item: SUAppcastItem,
                 untilInvokingBlock installHandler: @escaping () -> Void) -> Bool {
        guard AppContext.shared.isBusy else { return false }
        relaunchWhenIdle(installHandler)
        return true
    }
}

extension UpdateController: @preconcurrency SPUStandardUserDriverDelegate {
    var supportsGentleScheduledUpdateReminders: Bool { true }

    /// Show Sparkle's window right away only when a Ringan window is in front; otherwise remind gently.
    func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem,
                                                              andInImmediateFocus immediateFocus: Bool) -> Bool {
        NSApp.isActive && immediateFocus
    }

    func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool,
                                                   forUpdate update: SUAppcastItem,
                                                   state: SPUUserUpdateState) {
        if !handleShowingUpdate {
            availableVersion = update.displayVersionString
        }
    }

    func standardUserDriverDidReceiveUserAttention(forUpdate update: SUAppcastItem) {
        availableVersion = nil
    }

    func standardUserDriverWillFinishUpdateSession() {
        availableVersion = nil
    }
}
