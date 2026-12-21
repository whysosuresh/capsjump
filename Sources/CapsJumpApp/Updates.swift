// Keeps CapsJump up to date, from launch to quit. While Check for Updates Automatically is
// on (it starts on, and the menu turns it off), the latest release is read once a day, at
// launch when a day has passed and then on the hour; a newer one puts "Update to 0.9.12…"
// at the top of the menu, and nothing pops up. Check for Updates… reads it at once and
// answers either way. Updating asks first, settles unsaved edits in the config window (an
// update quits CapsJump), then takes the route Update.route picks: Homebrew, the download, or
// a sentence saying how to update by hand. A Homebrew update that fails before it quits
// CapsJump is reported while CapsJump still runs; every other outcome is said by the next
// launch, from the line the updater left. Every check and update is logged under "update".

import AppKit
import CapsJumpCore
import CapsJumpSystem
import os

@MainActor
final class Updates {
    private let logger = Logger(subsystem: Identity.bundleID, category: "update")
    private let notifier: Notifier
    /// Settles unsaved edits before an update quits CapsJump; false keeps it running.
    var mayQuit: @MainActor () -> Bool = { true }
    var onChange: (@MainActor () -> Void)?
    /// The newer release, once a check found one.
    private(set) var available: Release?
    private var schedule: Task<Void, Never>?
    private var updating = false
    private static let automaticKey = "checksForUpdates"
    private static let lastCheckKey = "lastUpdateCheck"
    private static let tick = Duration.seconds(3600)
    private static let homebrewWatch = Duration.seconds(600)

    init(notifier: Notifier) {
        self.notifier = notifier
    }

    var checksAutomatically: Bool {
        get { UserDefaults.standard.object(forKey: Self.automaticKey) as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: Self.automaticKey)
            logger.notice("automatic update checks \(newValue ? "on" : "off", privacy: .public)")
            scheduleChecks()
        }
    }

    /// Says how the last update went, then starts the daily check.
    func start() {
        if let outcome = Update.outcome(of: Updater.takeResult(), running: AppVersion.current) {
            logger.notice("\(outcome, privacy: .public)")
            notifier.post(outcome)
        }
        scheduleChecks()
    }

    private func scheduleChecks() {
        schedule?.cancel()
        schedule = nil
        guard checksAutomatically else { return }
        schedule = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let last = UserDefaults.standard.object(forKey: Self.lastCheckKey) as? Date
                if Update.isDue(lastCheck: last, now: Date()) { await check(answering: false) }
                try? await Task.sleep(for: Self.tick)
            }
        }
    }

    /// Check for Updates…: reads the latest release now and answers either way.
    func checkNow() {
        Task { await check(answering: true) }
    }

    private func check(answering: Bool) async {
        UserDefaults.standard.set(Date(), forKey: Self.lastCheckKey)
        let current = AppVersion.current
        do {
            let release = try await Updater.latest(currentVersion: current)
            let newer = Update.isNewer(release.version, than: current) ? release : nil
            logger.notice("latest release \(release.version, privacy: .public); running \(current, privacy: .public)")
            if newer != available {
                available = newer
                onChange?()
            }
            guard answering else { return }
            if let newer {
                offer(newer)
            } else {
                Alerts.show(Update.upToDate(current), "CapsJump checks for a newer version once a day while Check for Updates Automatically is on.")
            }
        } catch {
            logger.error("update check failed: \(error.description, privacy: .public)")
            if answering { Alerts.show("CapsJump couldn't check for updates", "\(Self.sentence(error.description)) Try again later.") }
        }
    }

    /// Asks whether to update to `release`, and does.
    func offer(_ release: Release) {
        let (title, text) = Update.offer(release, current: AppVersion.current)
        switch Alerts.ask(title, text, buttons: ["Update", "Later", "What's New"]) {
        case .alertFirstButtonReturn:
            Task { await update(to: release) }
        case .alertThirdButtonReturn:
            NSWorkspace.shared.open(release.page)
        default:
            break
        }
    }

    private func update(to release: Release) async {
        guard !updating else { return }
        let app = Bundle.main.bundleURL
        let route = Update.route(
            appPath: app.path,
            team: Updater.team(of: app),
            brew: Updater.homebrew(),
            folderWritable: Updater.folderWritable(app)
        )
        if case let .checkOnly(text) = route {
            if Alerts.ask("CapsJump \(release.version) is out", text, buttons: ["Open GitHub", "OK"]) == .alertFirstButtonReturn {
                NSWorkspace.shared.open(release.page)
            }
            return
        }
        guard mayQuit() else { return }
        updating = true
        defer { updating = false }
        do {
            switch route {
            case let .homebrew(brew):
                logger.notice("updating to \(release.version, privacy: .public) through \(brew, privacy: .public)")
                notifier.post("Updating CapsJump to \(release.version) with Homebrew; it quits and reopens by itself.")
                try Updater.startHomebrew(brew: brew, app: app, version: release.version)
                await watchHomebrew()
            case let .replace(path):
                logger.notice("updating to \(release.version, privacy: .public) by download")
                guard let team = Updater.team(of: app) else { return }
                let new = try await Updater.download(release, team: team, beside: URL(fileURLWithPath: path))
                try Updater.swap(new, into: URL(fileURLWithPath: path), version: release.version, after: ProcessInfo.processInfo.processIdentifier)
                logger.notice("swapped in \(release.version, privacy: .public); quitting to reopen")
                NSApp.terminate(nil)
            case .checkOnly:
                break
            }
        } catch {
            logger.error("update failed: \(error.description, privacy: .public)")
            Alerts.show("CapsJump couldn't update", "\(Self.sentence(error.description)) CapsJump \(AppVersion.current) keeps running.")
        }
    }

    /// "the download failed: …" as a sentence of its own.
    private static func sentence(_ text: String) -> String {
        text.prefix(1).uppercased() + text.dropFirst() + "."
    }

    /// Homebrew quits CapsJump once it gets that far; if a result turns up while CapsJump
    /// still runs, it failed before then, and is said now.
    private func watchHomebrew() async {
        let deadline = ContinuousClock.now + Self.homebrewWatch
        while ContinuousClock.now < deadline {
            try? await Task.sleep(for: .seconds(2))
            if let outcome = Update.outcome(of: Updater.takeResult(), running: AppVersion.current) {
                logger.notice("\(outcome, privacy: .public)")
                notifier.post(outcome)
                return
            }
        }
    }
}
