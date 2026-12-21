// Whether an app holds macOS secure input, which one, and whether Caps Lock is down, read
// from the system. A password field holds secure input while it has focus, and meanwhile
// macOS hands no key to any event tap; the tap itself stays switched on, and keys arrive
// again the moment the holder lets go, whether the holder is in front or not (measured on
// macOS 26.2). None of these reads needs a permission. The holder macOS names is the app in
// front whenever a background app holds secure input, so it is for the log, not for telling
// the person which app to leave.

import AppKit
import Carbon.HIToolbox
import CapsJumpCore
import CoreGraphics

public enum SecureInput {
    /// Whether any app holds secure input now.
    public static var isOn: Bool {
        IsSecureEventInputEnabled()
    }

    /// The process macOS names as holding secure input; nil when it names none. Often the
    /// app in front rather than the holder.
    public static var holderPID: pid_t? {
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        return session?["kCGSSessionSecureInputPID"] as? pid_t
    }

    /// The name of the app running as `pid`, as the Dock shows it; nil when it has none.
    public static func name(of pid: pid_t) -> String? {
        NSRunningApplication(processIdentifier: pid)?.localizedName
    }

    /// Whether Caps Lock (as F18) is down, read from the keyboard's own state rather than
    /// from the keys the tap is handed.
    public static var capsLockHeld: Bool {
        CGEventSource.keyState(.hidSystemState, key: CGKeyCode(CapsLock.keyCode))
    }
}
