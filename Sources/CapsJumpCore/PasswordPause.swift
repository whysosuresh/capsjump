// While an app holds macOS secure input, as a password field does while it has focus,
// macOS hands no key to any event tap, CapsJump's included, so the keys do nothing until
// that app lets go. CapsJump can neither stop that nor shorten it: an app that keeps
// holding after the field is done (a page still on its login form, a sudo prompt) is the
// whole of any wait. So CapsJump says it instead. This decides what it says: the menu's
// lines while it lasts, one notification per pause when Caps Lock is pressed during it, and
// when each pause starts and ends, for the log. It names no app: macOS reports the app in
// front rather than the one holding secure input when a background app holds it (measured
// on macOS 26.2), and that is just when a name would matter. The app reads the system and
// feeds `PasswordPauseWatch` each reading.

import Foundation

/// What CapsJump says while macOS keeps every key from it for a password field.
public enum PasswordPause {
    /// The menu's first line while it lasts.
    public static let title = "Paused by a password field"

    /// The menu's second line: what lets the keys back in.
    public static let help = "Click out of the field, or switch to another app and back"

    /// The notification when Caps Lock is pressed during it.
    public static let notice = "Your Caps Lock keys are paused: macOS keeps every key from CapsJump while an app has a password field. Click out of the field, or switch to another app and back. If they stay paused, an app in the background still holds one; quitting the app that last asked for a password ends it."
}

/// What changed since the last reading of the system.
public enum PasswordPauseEvent: Sendable, Equatable {
    case began
    case ended(seconds: Double)
    /// Caps Lock was pressed during the pause; once per pause.
    case notice
}

/// Turns readings of the system into pauses. Caps Lock already held as a pause begins
/// doesn't count as pressed during it: only a press made while the keys are dead earns the
/// notice.
public struct PasswordPauseWatch: Sendable {
    public private(set) var isOn = false
    private var since: Double = 0
    private var noticed = false
    private var capsWasHeld = false

    public init() {}

    /// `holding` is whether any app holds secure input, `capsHeld` whether Caps Lock is
    /// down, and `now` a monotonic time in seconds.
    public mutating func read(holding: Bool, capsHeld: Bool, at now: Double) -> [PasswordPauseEvent] {
        defer { capsWasHeld = capsHeld }
        guard holding else { return end(at: now) }
        guard isOn else {
            isOn = true
            since = now
            noticed = false
            return [.began]
        }
        guard capsHeld, !capsWasHeld, !noticed else { return [] }
        noticed = true
        return [.notice]
    }

    /// Ends the pause there is, as when the keys stop being CapsJump's to watch.
    public mutating func end(at now: Double) -> [PasswordPauseEvent] {
        guard isOn else { return [] }
        isOn = false
        return [.ended(seconds: max(0, now - since))]
    }
}
