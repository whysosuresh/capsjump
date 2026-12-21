// The Homebrew update script, run for real against stand-ins: a `brew`, an `open` and a
// `pgrep` in one folder, which the script puts first on its PATH, and a short `sleep` as
// the CapsJump that must quit first. Homebrew won't quit an app it runs inside, so the
// script has to wait for CapsJump itself; these tests pin that it does, that it upgrades
// and reopens, and the line it leaves either way.

import Foundation
import Testing
@testable import CapsJumpSystem

@Suite struct UpdaterTests {
    /// A folder with the stand-ins; `upgradeExit` is what `brew upgrade` exits with.
    private func standIns(upgradeExit: Int) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("updater-\(UUID().uuidString)")
        let bin = folder.appendingPathComponent("bin")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        let calls = folder.appendingPathComponent("calls").path
        let scripts = [
            "brew": """
            #!/bin/sh
            case "$1" in
              --repository) echo "\(folder.path)/tap" ;;
              upgrade)
                if kill -0 "$(cat "\(folder.path)/app.pid")" 2>/dev/null; then echo "brew upgrade while CapsJump runs" >> "\(calls)"
                else echo "brew upgrade after CapsJump quit" >> "\(calls)"; fi
                exit \(upgradeExit) ;;
              *) echo "brew $*" >> "\(calls)" ;;
            esac
            """,
            "open": "#!/bin/sh\necho \"open $1\" >> \"\(calls)\"\n",
            "pgrep": "#!/bin/sh\nexit 1\n",
        ]
        for (name, text) in scripts {
            let file = bin.appendingPathComponent(name)
            try text.write(to: file, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        }
        return folder
    }

    /// Runs the script against the stand-ins with a stand-in CapsJump that quits after three
    /// seconds, and returns the calls made and the line left.
    private func update(upgradeExit: Int) async throws -> (calls: [String], result: String) {
        let folder = try standIns(upgradeExit: upgradeExit)
        defer { try? FileManager.default.removeItem(at: folder) }
        let capsJump = Process()
        capsJump.executableURL = URL(fileURLWithPath: "/bin/sleep")
        capsJump.arguments = ["3"]
        try capsJump.run()
        try String(capsJump.processIdentifier).write(to: folder.appendingPathComponent("app.pid"), atomically: true, encoding: .utf8)
        let result = folder.appendingPathComponent("result")
        try Updater.startHomebrew(
            brew: folder.appendingPathComponent("bin/brew").path,
            app: URL(fileURLWithPath: "/Applications/CapsJump.app"),
            version: "9.9.9",
            after: capsJump.processIdentifier,
            log: folder.appendingPathComponent("update.log"),
            result: result
        )
        let calls = folder.appendingPathComponent("calls")
        for _ in 0..<200 {
            if let text = try? String(contentsOf: calls, encoding: .utf8), text.contains("open ") { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        capsJump.waitUntilExit()
        let lines = (try? String(contentsOf: calls, encoding: .utf8))?.split(separator: "\n").map(String.init) ?? []
        return (lines, (try? String(contentsOf: result, encoding: .utf8)) ?? "")
    }

    @Test func waitsForCapsJumpToQuitThenUpgradesAndReopens() async throws {
        let (calls, result) = try await update(upgradeExit: 0)
        #expect(calls == ["brew update --quiet", "brew upgrade after CapsJump quit", "open /Applications/CapsJump.app"])
        #expect(result == "ok 9.9.9\n")
    }

    @Test func aFailedUpgradeStillReopensAndSaysWhy() async throws {
        let (calls, result) = try await update(upgradeExit: 1)
        #expect(calls.last == "open /Applications/CapsJump.app")
        #expect(result == "failed brew upgrade --cask capsjump exited 1\n")
    }
}
