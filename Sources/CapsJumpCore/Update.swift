// The rules of CapsJump's own updater, kept here so each is tested; the app does the
// reading, downloading and swapping. The newest version is GitHub's latest release of
// whysosuresh/capsjump: its tag (v0.9.12) and its zip. A version is newer when its numbers
// are, compared one by one. The automatic check runs once a day, and only while it is on; it
// is the only connection CapsJump makes by itself. An update takes one of three routes: a
// copy Homebrew installed is upgraded through Homebrew, so Homebrew keeps knowing its
// version; any other signed copy downloads the zip, which must carry the same Developer ID
// team and the version it claims, and swaps itself in place; a local build, signed ad hoc,
// or a copy in a folder it can't write only checks and says how to update by hand. The
// updater that runs after CapsJump quits leaves one line saying how it went, which the next
// launch turns into a notification.

import Foundation

/// The newest release, as GitHub lists it.
public struct Release: Sendable, Equatable {
    public let version: String
    /// The zip holding CapsJump.app.
    public let zip: URL
    /// The release's page, with its notes.
    public let page: URL

    public init(version: String, zip: URL, page: URL) {
        self.version = version
        self.zip = zip
        self.page = page
    }
}

public enum UpdateError: Error, Equatable, CustomStringConvertible {
    case unreadableRelease
    case noZip(version: String)

    public var description: String {
        switch self {
        case .unreadableRelease: "GitHub's answer about the latest release couldn't be read"
        case let .noZip(version): "the \(version) release has no CapsJump-\(version).zip"
        }
    }
}

/// How an update would happen on this copy.
public enum UpdateRoute: Sendable, Equatable {
    /// Through Homebrew, which quits CapsJump, swaps it and leaves the relaunch to the script.
    case homebrew(brew: String)
    /// Download the zip and swap the app at this path.
    case replace(app: String)
    /// No update from here; the text says how.
    case checkOnly(String)
}

public enum Update {
    public static let owner = "whysosuresh"
    public static let repository = "capsjump"
    public static let latestRelease = URL(string: "https://api.github.com/repos/\(owner)/\(repository)/releases/latest")!
    public static let releasesPage = URL(string: "https://github.com/\(owner)/\(repository)/releases/latest")!
    /// How long after one automatic check the next is due.
    public static let interval: TimeInterval = 24 * 60 * 60

    /// Reads GitHub's answer for the latest release.
    public static func release(from data: Data) throws(UpdateError) -> Release {
        struct Asset: Decodable {
            let name: String
            let browser_download_url: URL
        }
        struct Answer: Decodable {
            let tag_name: String
            let html_url: URL
            let assets: [Asset]
        }
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data) else { throw .unreadableRelease }
        let version = answer.tag_name.hasPrefix("v") ? String(answer.tag_name.dropFirst()) : answer.tag_name
        guard numbers(version) != nil else { throw .unreadableRelease }
        guard let zip = answer.assets.first(where: { $0.name == "CapsJump-\(version).zip" }) else { throw .noZip(version: version) }
        return Release(version: version, zip: zip.browser_download_url, page: answer.html_url)
    }

    /// Whether `candidate` is a later version than `current`; never for a current version
    /// that isn't numbers, as a build run from source reports "dev".
    public static func isNewer(_ candidate: String, than current: String) -> Bool {
        guard var new = numbers(candidate), var old = numbers(current) else { return false }
        let length = max(new.count, old.count)
        new += Array(repeating: 0, count: length - new.count)
        old += Array(repeating: 0, count: length - old.count)
        return old.lexicographicallyPrecedes(new)
    }

    /// "0.9.12" as [0, 9, 12]; nil unless every part is a whole number.
    private static func numbers(_ version: String) -> [Int]? {
        var parts: [Int] = []
        for part in version.split(separator: ".", omittingEmptySubsequences: false) {
            guard part.allSatisfy(\.isASCII), let number = Int(part), number >= 0 else { return nil }
            parts.append(number)
        }
        return parts
    }

    /// Whether the automatic check should run now.
    public static func isDue(lastCheck: Date?, now: Date) -> Bool {
        guard let lastCheck else { return true }
        // A clock set back must not stop the checks for good.
        return now.timeIntervalSince(lastCheck) >= interval || now < lastCheck
    }

    /// `team` is the running app's Developer ID team, nil when it is signed ad hoc;
    /// `brew` is Homebrew's path when Homebrew installed CapsJump; `folderWritable` whether
    /// the folder holding the app can take a new copy.
    public static func route(appPath: String, team: String?, brew: String?, folderWritable: Bool) -> UpdateRoute {
        guard team != nil else {
            return .checkOnly("This copy of CapsJump was built on this Mac, so it doesn't update itself. Pull the source and run make install-local, or install the release with Homebrew.")
        }
        if let brew { return .homebrew(brew: brew) }
        guard folderWritable else {
            let folder = (appPath as NSString).deletingLastPathComponent
            return .checkOnly("CapsJump can't write to \(folder), so it can't put a new copy there. Download the new version from GitHub and replace it yourself.")
        }
        return .replace(app: appPath)
    }

    /// The question when a newer version is out.
    public static func offer(_ release: Release, current: String) -> (title: String, text: String) {
        ("CapsJump \(release.version) is out", "You have \(current). Updating quits CapsJump for a moment and reopens it; your keys and settings stay as they are.")
    }

    /// The answer when there is nothing newer.
    public static func upToDate(_ current: String) -> String {
        "CapsJump \(current) is the newest version"
    }

    /// The line the updater leaves for the next launch: "ok <version>" or "failed <why>".
    public static func resultLine(ok version: String) -> String { "ok \(version)" }

    /// What the next launch says about the line the updater left, given the version now
    /// running; nil for no line.
    public static func outcome(of line: String?, running: String) -> String? {
        guard let line = line?.trimmingCharacters(in: .whitespacesAndNewlines), !line.isEmpty else { return nil }
        if line.hasPrefix("ok ") {
            let version = String(line.dropFirst(3))
            if version == running { return "CapsJump is updated to \(version)" }
            return "The update to \(version) didn't take; CapsJump \(running) is still running. Try Check for Updates again."
        }
        let why = line.hasPrefix("failed ") ? String(line.dropFirst(7)) : line
        return "The update didn't finish: \(why). CapsJump \(running) is still running, and the details are in ~/Library/Logs/CapsJump/update.log."
    }
}
