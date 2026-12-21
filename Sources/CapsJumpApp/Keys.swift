// The keyboard side of the app, from launch to quit. It reads the config once, then again
// on every change the watcher reports; a good file swaps the bindings and takes or gives
// back Caps Lock to match, and a broken one keeps the last good bindings and says so once.
// Caps Lock is mapped only while the tap runs, so it never becomes a key that nothing
// handles, and `stop` gives it back. While Accessibility is missing it is checked every two
// seconds, from launch whether or not a key is bound yet, and the keys start by themselves
// once it is granted. Each try waits first: macOS can read Accessibility as granted and
// still refuse the tap, and a try that didn't wait would follow the refusal at once,
// again and again. A pause (from the menu bar or `capsjump pause`) gives Caps Lock back
// and lasts until resumed, across restarts. Every change of state, the grant included,
// calls `onChange`, which redraws the menu-bar icon and the Welcome window. A key field in
// CapsJump's own window can ask for the keys pressed with Caps Lock instead of their
// actions, and the Welcome window for its window keys and unbound ones only; that ends
// whenever CapsJump stops being the active app, so nothing left listening can keep the
// keys from working elsewhere. Caps Lock pressed with Shift switches its lock and logs
// which way it went. While the keys run, secure input is read twice a second, and ten times
// a second while an app holds it: a password field takes it when it gains focus, which no
// notification reports. Each pause redraws the menu, logs as it starts and ends, and, the
// first time Caps Lock is pressed during it, posts a notification that says what lets the
// keys back in. The log carries the app macOS names as holding secure input and the app in
// front; macOS names the app in front when a background app holds it, so only the log,
// never the menu, shows the name.

import CapsJumpChrome
import CapsJumpCore
import CapsJumpSystem
import AppKit
import ApplicationServices
import Foundation
import os

@MainActor
final class Keys {
    private let logger: Logger
    private let notifier: Notifier
    private let layer: KeyLayer
    private var watcher: ConfigWatcher?
    private var config: Config?
    private var lastNotice: String?
    private var permissionNoticeShown = false
    private var waitingForAccess: Task<Void, Never>?
    private var refusedWhileTrusted = false
    private static let accessibilityPause = Duration.seconds(2)
    private var passwordWatch = PasswordPauseWatch()
    private var watchingPasswords: Task<Void, Never>?
    private static let passwordRead = Duration.milliseconds(500)
    private static let passwordReadWhilePaused = Duration.milliseconds(100)
    var onChange: (@MainActor () -> Void)?

    init(notifier: Notifier, onAction: @escaping @MainActor (KeyAction) -> Void) {
        let logger = Logger(subsystem: Identity.bundleID, category: "keys")
        self.logger = logger
        self.notifier = notifier
        layer = KeyLayer(onAction: onAction) { Self.toggleCapsLock(logger) }
        NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.layer.stopListening() }
        }
    }

    /// What key fields and the Welcome window use to hear the keys pressed with Caps Lock.
    var listening: KeyListening {
        KeyListening(
            listen: { [weak self] owner, hearing, heard in self?.layer.listen(owner, hearing: hearing, heard) },
            stop: { [weak self] owner in self?.layer.stopListening(owner) }
        )
    }

    /// Reads the config, starts watching it, and starts the tap when a key is bound. Safe
    /// to call again, as setup does once a permission is granted.
    func start() {
        if watcher == nil {
            let watcher = ConfigWatcher(file: Paths.config()) { [weak self] in self?.reload(quietWhenMissing: false) }
            watcher.start()
            self.watcher = watcher
        }
        reload(quietWhenMissing: true)
        if !AXIsProcessTrusted() { waitForAccessibility() }
    }

    var status: KeyStatus {
        KeyStatus.of(
            paused: Pause.isOn,
            config: config,
            configBroken: lastNotice != nil,
            tapRunning: layer.isRunning,
            accessibility: AXIsProcessTrusted(),
            passwordPause: passwordWatch.isOn
        )
    }

    /// How many keys the last good config binds; nil when none was ever read.
    var boundKeys: Int? {
        config?.keys.count
    }

    func pause() {
        Pause.isOn = true
        logger.notice("keys paused")
        apply()
    }

    func resume() {
        Pause.isOn = false
        logger.notice("keys resumed")
        apply()
    }

    /// Switches the Caps Lock lock after Shift + Caps Lock, and says which way. Static,
    /// since the layer that calls it is made before `self` is.
    private static func toggleCapsLock(_ logger: Logger) {
        switch KeyMapping.toggleLock() {
        case true?: logger.notice("caps lock on (Shift + Caps Lock)")
        case false?: logger.notice("caps lock off (Shift + Caps Lock)")
        case nil: logger.error("the system refused to switch the Caps Lock lock")
        }
    }

    /// Gives Caps Lock back and stops the tap.
    func stop() {
        watchPasswords(false)
        KeyMapping.apply(false)
        layer.stop()
    }

    private func reload(quietWhenMissing: Bool) {
        defer { onChange?() }
        do {
            let config = try Inputs.config()
            self.config = config
            lastNotice = nil
            logger.notice("config read: \(config.keys.count, privacy: .public) keys")
        } catch {
            if case .noConfig = error, quietWhenMissing || config == nil {
                apply()
                return
            }
            let message = config == nil ? error.description : "\(error.description)\nThe keys stay as they were."
            logger.error("\(message, privacy: .public)")
            if message != lastNotice {
                lastNotice = message
                notifier.post(message)
            }
            return
        }
        apply()
    }

    private func apply() {
        defer { onChange?() }
        let active = Pause.isOn ? nil : config
        layer.update(active.map(KeyRules.bindings(for:)) ?? [:])
        guard active?.takesCapsLock == true else {
            watchPasswords(false)
            KeyMapping.apply(false)
            return
        }
        guard layer.start() else {
            watchPasswords(false)
            KeyMapping.apply(false)
            if !AXIsProcessTrusted() {
                logger.error("the event tap was refused; Accessibility is missing")
            } else if !refusedWhileTrusted {
                refusedWhileTrusted = true
                logger.error("Accessibility reads granted but macOS refused the event tap")
            }
            if !permissionNoticeShown {
                permissionNoticeShown = true
                notifier.post("CapsJump needs Accessibility for its keys; click to finish setting up", opensWelcome: true)
            }
            waitForAccessibility()
            return
        }
        if !KeyMapping.apply(true) {
            logger.error("the system refused the Caps Lock mapping")
            notifier.post("macOS refused to let CapsJump take Caps Lock, so the keys do nothing")
        }
        watchPasswords(true)
    }

    /// Starts or stops reading secure input; stopping ends a pause there was.
    private func watchPasswords(_ on: Bool) {
        if on {
            guard watchingPasswords == nil else { return }
            watchingPasswords = Task { [weak self] in
                while !Task.isCancelled {
                    guard let self else { return }
                    readPasswordPause()
                    try? await Task.sleep(for: passwordWatch.isOn ? Self.passwordReadWhilePaused : Self.passwordRead)
                }
            }
        } else {
            watchingPasswords?.cancel()
            watchingPasswords = nil
            handle(passwordWatch.end(at: Self.now))
        }
    }

    private func readPasswordPause() {
        let holding = SecureInput.isOn
        handle(passwordWatch.read(holding: holding, capsHeld: holding && SecureInput.capsLockHeld, at: Self.now))
    }

    private func handle(_ events: [PasswordPauseEvent]) {
        for event in events {
            switch event {
            case .began:
                logger.notice("secure input on (\(Self.holders(), privacy: .public)); the keys wait")
                onChange?()
            case let .ended(seconds):
                logger.notice("secure input off after \(seconds, format: .fixed(precision: 1), privacy: .public) s; the keys work again")
                onChange?()
            case .notice:
                logger.notice("Caps Lock pressed during secure input (\(Self.holders(), privacy: .public))")
                notifier.post(PasswordPause.notice)
            }
        }
    }

    /// The app macOS names as holding secure input, and the app in front, for the log.
    private static func holders() -> String {
        let named = SecureInput.holderPID.map { "\(SecureInput.name(of: $0) ?? "?") pid \($0)" } ?? "none"
        let front = NSWorkspace.shared.frontmostApplication.map { "\($0.localizedName ?? "?") pid \($0.processIdentifier)" } ?? "none"
        return "macOS names \(named); in front: \(front)"
    }

    /// Seconds on a clock that only moves forward.
    private static var now: Double {
        ProcessInfo.processInfo.systemUptime
    }

    private func waitForAccessibility() {
        guard waitingForAccess == nil else { return }
        waitingForAccess = Task { [weak self] in
            repeat {
                try? await Task.sleep(for: Self.accessibilityPause)
            } while !AXIsProcessTrusted()
            guard let self else { return }
            waitingForAccess = nil
            if !refusedWhileTrusted { logger.notice("Accessibility granted; starting the keys") }
            apply()
        }
    }
}
