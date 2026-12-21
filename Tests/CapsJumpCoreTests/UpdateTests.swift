// The updater's rules: reading GitHub's latest release, which version is newer, when the
// daily check is due, which route an update takes, and what the next launch says.

import Foundation
import Testing
@testable import CapsJumpCore

@Suite struct UpdateTests {
    private func answer(tag: String, assets: [String]) -> Data {
        let list = assets.map { #"{"name": "\#($0)", "browser_download_url": "https://github.com/whysosuresh/capsjump/releases/download/\#(tag)/\#($0)"}"# }
        return Data(#"{"tag_name": "\#(tag)", "html_url": "https://github.com/whysosuresh/capsjump/releases/tag/\#(tag)", "assets": [\#(list.joined(separator: ","))], "body": "notes"}"#.utf8)
    }

    @Test func readsTheVersionAndItsZip() throws {
        let release = try Update.release(from: answer(tag: "v0.9.12", assets: ["CapsJump-0.9.12.zip"]))
        #expect(release.version == "0.9.12")
        #expect(release.zip.absoluteString == "https://github.com/whysosuresh/capsjump/releases/download/v0.9.12/CapsJump-0.9.12.zip")
        #expect(release.page.absoluteString == "https://github.com/whysosuresh/capsjump/releases/tag/v0.9.12")
    }

    @Test func aReleaseWithoutItsZipOrWithAStrangeTagIsRefused() {
        #expect(throws: UpdateError.noZip(version: "0.9.12")) {
            try Update.release(from: answer(tag: "v0.9.12", assets: ["CapsJump-0.9.11.zip", "notes.txt"]))
        }
        #expect(throws: UpdateError.unreadableRelease) {
            try Update.release(from: answer(tag: "nightly", assets: ["CapsJump-nightly.zip"]))
        }
        #expect(throws: UpdateError.unreadableRelease) {
            try Update.release(from: Data("<html>rate limited</html>".utf8))
        }
    }

    @Test func newerComparesNumbersOneByOne() {
        #expect(Update.isNewer("0.9.12", than: "0.9.11"))
        #expect(Update.isNewer("0.10.0", than: "0.9.11"))
        #expect(Update.isNewer("1.0", than: "0.9.11"))
        #expect(Update.isNewer("0.9.11.1", than: "0.9.11"))
        #expect(!Update.isNewer("0.9.11", than: "0.9.11"))
        #expect(!Update.isNewer("0.9.11.0", than: "0.9.11"))
        #expect(!Update.isNewer("0.9.9", than: "0.9.11"))
        #expect(!Update.isNewer("0.9.12", than: "dev"))
        #expect(!Update.isNewer("0.9.x", than: "0.9.11"))
        #expect(!Update.isNewer("0.9.-1", than: "0.9.11"))
    }

    @Test func theDailyCheckIsDueOnceADay() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        #expect(Update.isDue(lastCheck: nil, now: now))
        #expect(!Update.isDue(lastCheck: now.addingTimeInterval(-3600), now: now))
        #expect(Update.isDue(lastCheck: now.addingTimeInterval(-Update.interval), now: now))
        #expect(Update.isDue(lastCheck: now.addingTimeInterval(3600), now: now))
    }

    @Test func theRouteFollowsHowCapsJumpWasInstalled() {
        let app = "/Applications/CapsJump.app"
        #expect(Update.route(appPath: app, team: "HKRGLQJF8R", brew: "/opt/homebrew/bin/brew", folderWritable: true) == .homebrew(brew: "/opt/homebrew/bin/brew"))
        #expect(Update.route(appPath: app, team: "HKRGLQJF8R", brew: nil, folderWritable: true) == .replace(app: app))
        guard case let .checkOnly(folder) = Update.route(appPath: app, team: "HKRGLQJF8R", brew: nil, folderWritable: false) else {
            Issue.record("a folder it can't write only checks")
            return
        }
        #expect(folder.contains("can't write to /Applications"))
        guard case let .checkOnly(local) = Update.route(appPath: app, team: nil, brew: "/opt/homebrew/bin/brew", folderWritable: true) else {
            Issue.record("a local build only checks, even beside Homebrew")
            return
        }
        #expect(local.contains("make install-local"))
    }

    @Test func theNextLaunchSaysHowTheUpdateWent() {
        #expect(Update.outcome(of: nil, running: "0.9.12") == nil)
        #expect(Update.outcome(of: "\n", running: "0.9.12") == nil)
        #expect(Update.outcome(of: Update.resultLine(ok: "0.9.12") + "\n", running: "0.9.12") == "CapsJump is updated to 0.9.12")
        #expect(Update.outcome(of: "ok 0.9.12", running: "0.9.11")?.hasPrefix("The update to 0.9.12 didn't take; CapsJump 0.9.11 is still running.") == true)
        #expect(Update.outcome(of: "failed brew upgrade --cask capsjump exited 1", running: "0.9.11")
            == "The update didn't finish: brew upgrade --cask capsjump exited 1. CapsJump 0.9.11 is still running, and the details are in ~/Library/Logs/CapsJump/update.log.")
    }

    @Test func theWordsNameBothVersions() {
        let release = Release(version: "0.9.12", zip: URL(string: "https://example.com/a.zip")!, page: Update.releasesPage)
        #expect(Update.offer(release, current: "0.9.11").title == "CapsJump 0.9.12 is out")
        #expect(Update.offer(release, current: "0.9.11").text.hasPrefix("You have 0.9.11."))
        #expect(Update.upToDate("0.9.11") == "CapsJump 0.9.11 is the newest version")
    }
}
