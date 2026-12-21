// The live side of CapsJump's updater; Update in Core has the rules. It asks GitHub for the
// latest release (one request, carrying only the app's name and version as its user agent),
// reads the Developer ID team a copy of the app is signed with, finds the Homebrew that
// installed CapsJump, and runs an update by one of two routes. Through Homebrew, a script
// started here outlives CapsJump: once CapsJump has quit, it refreshes CapsJump's tap
// (Homebrew's own refresh can lag a release by hours), runs `brew upgrade --cask capsjump`,
// and opens CapsJump again. Otherwise the zip is downloaded and unpacked beside the app,
// accepted only when it is CapsJump signed by the same team at the version the release
// claims, swapped in place, and opened again once this copy has quit. Through Homebrew too,
// CapsJump quits itself and the script waits for it: Homebrew won't quit an app it runs
// inside, and the script runs inside CapsJump. Either way the last
// step leaves one line in the result file for the next launch, and the script writes its
// output to ~/Library/Logs/CapsJump/update.log.

import CapsJumpCore
import Foundation
import Security

public enum UpdaterError: Error, CustomStringConvertible {
    case http(Int)
    case unreadable(UpdateError)
    case download(String)
    case notCapsJump(String)
    case swap(String)
    case launch(String)

    public var description: String {
        switch self {
        case let .http(code): "GitHub answered \(code)"
        case let .unreadable(error): error.description
        case let .download(why): "the download failed: \(why)"
        case let .notCapsJump(why): "the download isn't a CapsJump this copy can trust: \(why)"
        case let .swap(why): "the new copy couldn't replace this one: \(why)"
        case let .launch(why): "the updater couldn't start: \(why)"
        }
    }
}

public enum Updater {
    public static var log: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/CapsJump/update.log")
    }

    public static var resultFile: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/CapsJump/update-result")
    }

    /// GitHub's latest release.
    public static func latest(currentVersion: String) async throws(UpdaterError) -> Release {
        var request = URLRequest(url: Update.latestRelease, timeoutInterval: 20)
        request.setValue("CapsJump/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw .download(error.localizedDescription)
        }
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw .http(code) }
        do {
            return try Update.release(from: data)
        } catch {
            throw .unreadable(error)
        }
    }

    /// The Developer ID team `app` is signed by; nil when it is signed ad hoc or not at all.
    public static func team(of app: URL) -> String? {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code else { return nil }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let info = info as? [String: Any]
        else { return nil }
        return info[kSecCodeInfoTeamIdentifier as String] as? String
    }

    /// Homebrew's `brew`, when Homebrew installed CapsJump.
    public static func homebrew() -> String? {
        let files = FileManager.default
        for prefix in ["/opt/homebrew", "/usr/local"] {
            let brew = "\(prefix)/bin/brew"
            if files.fileExists(atPath: "\(prefix)/Caskroom/capsjump"), files.isExecutableFile(atPath: brew) {
                return brew
            }
        }
        return nil
    }

    /// Whether a new copy can be put where `app` is.
    public static func folderWritable(_ app: URL) -> Bool {
        FileManager.default.isWritableFile(atPath: app.deletingLastPathComponent().path)
    }

    /// Starts the Homebrew update. It waits for process `pid`, this copy, to quit, which the
    /// caller does next, then upgrades and opens `app`. `log` and `result` are for tests.
    public static func startHomebrew(
        brew: String,
        app: URL,
        version: String,
        after pid: Int32,
        log: URL = Updater.log,
        result: URL = Updater.resultFile
    ) throws(UpdaterError) {
        let script = """
        set -u
        log="$1"; brew="$2"; app="$3"; result="$4"; version="$5"; pid="$6"; tap="\(Update.owner)/tap"
        mkdir -p "$(dirname "$log")" "$(dirname "$result")"
        exec >>"$log" 2>&1
        echo "== $(date): updating to $version through Homebrew, once CapsJump (pid $pid) quits"
        while kill -0 "$pid" 2>/dev/null; do sleep 0.2; done
        export HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_INSTALL_CLEANUP=1 HOMEBREW_NO_ENV_HINTS=1
        export PATH="$(dirname "$brew"):/usr/bin:/bin:/usr/sbin:/sbin"
        repo="$("$brew" --repository "$tap")"
        if [ -d "$repo/.git" ]; then git -C "$repo" pull --ff-only --quiet || "$brew" update --quiet; else "$brew" update --quiet; fi
        "$brew" upgrade --cask capsjump
        code=$?
        if [ "$code" -eq 0 ]; then echo "ok $version" > "$result"; else echo "failed brew upgrade --cask capsjump exited $code" > "$result"; fi
        pgrep -qx CapsJump || open "$app"
        echo "== $(date): done ($code)"
        """
        try detach(script, arguments: [log.path, brew, app.path, result.path, version, String(pid)])
    }

    /// Downloads and unpacks `release` beside `app`, and returns the new copy once it is
    /// CapsJump, signed by `team`, at the release's version.
    public static func download(_ release: Release, team: String, beside app: URL) async throws(UpdaterError) -> URL {
        let files = FileManager.default
        let folder: URL
        let zip: URL
        do {
            folder = try files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: app, create: true)
            let (downloaded, response) = try await URLSession.shared.download(from: release.zip)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard code == 200 else { throw UpdaterError.http(code) }
            zip = folder.appendingPathComponent("CapsJump-\(release.version).zip")
            try files.moveItem(at: downloaded, to: zip)
        } catch let error as UpdaterError {
            throw error
        } catch {
            throw .download(error.localizedDescription)
        }
        let unzip = Process()
        unzip.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        unzip.arguments = ["-x", "-k", zip.path, folder.path]
        do {
            try unzip.run()
        } catch {
            throw .download("the zip couldn't be opened: \(error.localizedDescription)")
        }
        unzip.waitUntilExit()
        guard unzip.terminationStatus == 0 else { throw .download("the zip couldn't be unpacked") }
        let new = folder.appendingPathComponent("CapsJump.app")
        try verify(new, team: team, version: release.version)
        return new
    }

    /// Refuses `app` unless it is CapsJump, validly signed by `team`, at `version`.
    public static func verify(_ app: URL, team: String, version: String) throws(UpdaterError) {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code else {
            throw .notCapsJump("it has no code signature")
        }
        let text = "identifier \"\(Identity.bundleID)\" and anchor apple generic and certificate leaf[subject.OU] = \"\(team)\""
        var requirement: SecRequirement?
        guard SecRequirementCreateWithString(text as CFString, [], &requirement) == errSecSuccess, let requirement else {
            throw .notCapsJump("its signature can't be checked")
        }
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate)
        guard SecStaticCodeCheckValidity(code, flags, requirement) == errSecSuccess else {
            throw .notCapsJump("it isn't signed by team \(team)")
        }
        let found = Bundle(url: app)?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        guard found == version else {
            throw .notCapsJump("it says it is \(found ?? "no version"), not \(version)")
        }
    }

    /// Puts `new` where `app` is and opens it once process `pid` has quit; the caller quits next.
    public static func swap(_ new: URL, into app: URL, version: String, after pid: Int32) throws(UpdaterError) {
        do {
            _ = try FileManager.default.replaceItemAt(app, withItemAt: new)
        } catch {
            throw .swap(error.localizedDescription)
        }
        let script = """
        set -u
        pid="$1"; app="$2"; result="$3"; version="$4"; log="$5"
        mkdir -p "$(dirname "$log")" "$(dirname "$result")"
        echo "== $(date): swapped in $version; reopening" >>"$log"
        echo "ok $version" > "$result"
        while kill -0 "$pid" 2>/dev/null; do sleep 0.2; done
        open "$app"
        """
        try detach(script, arguments: [String(pid), app.path, resultFile.path, version, log.path])
    }

    /// The line the last update left, removed once read; nil when there is none.
    public static func takeResult() -> String? {
        guard let line = try? String(contentsOf: resultFile, encoding: .utf8) else { return nil }
        try? FileManager.default.removeItem(at: resultFile)
        return line
    }

    /// Runs `script` in a shell that keeps running after CapsJump quits.
    private static func detach(_ script: String, arguments: [String]) throws(UpdaterError) {
        let shell = Process()
        shell.executableURL = URL(fileURLWithPath: "/bin/sh")
        shell.arguments = ["-c", script, "capsjump-update"] + arguments
        shell.standardInput = FileHandle.nullDevice
        shell.standardOutput = FileHandle.nullDevice
        shell.standardError = FileHandle.nullDevice
        do {
            try shell.run()
        } catch {
            throw .launch(error.localizedDescription)
        }
    }
}
