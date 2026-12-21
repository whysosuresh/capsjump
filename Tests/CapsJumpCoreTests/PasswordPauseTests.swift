// When a password pause begins and ends, and when Caps Lock earns the one notice a pause
// gets.

import Foundation
import Testing
@testable import CapsJumpCore

@Suite struct PasswordPauseTests {
    @Test func nothingHappensWhileNoAppHoldsSecureInput() {
        var watch = PasswordPauseWatch()
        #expect(watch.read(holding: false, capsHeld: false, at: 0).isEmpty)
        #expect(watch.read(holding: false, capsHeld: true, at: 1).isEmpty)
        #expect(!watch.isOn)
    }

    @Test func aPauseBeginsAndEndsWithItsLength() {
        var watch = PasswordPauseWatch()
        #expect(watch.read(holding: true, capsHeld: false, at: 10) == [.began])
        #expect(watch.isOn)
        #expect(watch.read(holding: true, capsHeld: false, at: 11).isEmpty)
        #expect(watch.read(holding: false, capsHeld: false, at: 14.5) == [.ended(seconds: 4.5)])
        #expect(!watch.isOn)
    }

    @Test func capsLockPressedDuringAPauseEarnsOneNotice() {
        var watch = PasswordPauseWatch()
        _ = watch.read(holding: true, capsHeld: false, at: 0)
        #expect(watch.read(holding: true, capsHeld: true, at: 1) == [.notice])
        #expect(watch.read(holding: true, capsHeld: true, at: 2).isEmpty)
        #expect(watch.read(holding: true, capsHeld: false, at: 3).isEmpty)
        #expect(watch.read(holding: true, capsHeld: true, at: 4).isEmpty)
    }

    @Test func capsLockAlreadyHeldAsAPauseBeginsIsNoPress() {
        var watch = PasswordPauseWatch()
        #expect(watch.read(holding: true, capsHeld: true, at: 0) == [.began])
        #expect(watch.read(holding: true, capsHeld: true, at: 1).isEmpty)
        #expect(watch.read(holding: true, capsHeld: false, at: 2).isEmpty)
        #expect(watch.read(holding: true, capsHeld: true, at: 3) == [.notice])
    }

    @Test func capsLockHeldAsTheKeysComeBackIsNoPressForTheNextPause() {
        var watch = PasswordPauseWatch()
        _ = watch.read(holding: true, capsHeld: false, at: 0)
        _ = watch.read(holding: false, capsHeld: true, at: 1)
        #expect(watch.read(holding: true, capsHeld: true, at: 2) == [.began])
        #expect(watch.read(holding: true, capsHeld: true, at: 3).isEmpty)
    }

    @Test func everyPauseGetsItsOwnNotice() {
        var watch = PasswordPauseWatch()
        _ = watch.read(holding: true, capsHeld: false, at: 0)
        _ = watch.read(holding: true, capsHeld: true, at: 1)
        _ = watch.read(holding: false, capsHeld: false, at: 2)
        _ = watch.read(holding: true, capsHeld: false, at: 3)
        #expect(watch.read(holding: true, capsHeld: true, at: 4) == [.notice])
    }

    @Test func endingByHandClosesThePauseThereIs() {
        var watch = PasswordPauseWatch()
        #expect(watch.end(at: 0).isEmpty)
        _ = watch.read(holding: true, capsHeld: false, at: 5)
        #expect(watch.end(at: 7) == [.ended(seconds: 2)])
        #expect(!watch.isOn)
        #expect(watch.read(holding: true, capsHeld: false, at: 8) == [.began])
    }

    @Test func theNoticeSaysWhatLetsTheKeysBackIn() {
        #expect(PasswordPause.notice.contains("Click out of the field, or switch to another app and back."))
        #expect(PasswordPause.notice.contains("quitting the app that last asked for a password"))
    }
}
