// How the Check Config window groups the checkup's findings and what its headline says.

import Foundation
import Testing
@testable import CapsJumpCore

@Suite struct CheckSummaryTests {
    @Test func problemsComeFirstThenNotesAndThePassedAreCountedApart() {
        let summary = CheckSummary([
            Finding(.ok, "github → Profile 27"),
            Finding(.problem, "claude-henrik: no Chrome profile has the account"),
            Finding(.note, "the file isn't in CapsJump's layout"),
            Finding(.ok, "`g` → site github"),
            Finding(.problem, "`z` → no app named Zed"),
        ])
        #expect(summary.problems.map(\.text) == ["claude-henrik: no Chrome profile has the account", "`z` → no app named Zed"])
        #expect(summary.notes.map(\.text) == ["the file isn't in CapsJump's layout"])
        #expect(summary.passed.map(\.text) == ["github → Profile 27", "`g` → site github"])
        #expect(summary.headline == "The config has 2 problems")
        #expect(summary.passedLabel == "2 checks passed")
    }

    @Test func theHeadlineCountsProblemsOnly() {
        #expect(CheckSummary([Finding(.problem, "a")]).headline == "The config has 1 problem")
        #expect(CheckSummary([Finding(.note, "a"), Finding(.ok, "b")]).headline == "The config is fine")
        #expect(CheckSummary([]).headline == "The config is fine")
    }

    @Test func thePassedFoldIsNamedByItsCount() {
        #expect(CheckSummary([Finding(.ok, "a")]).passedLabel == "1 check passed")
        #expect(CheckSummary([Finding(.problem, "a")]).passedLabel == nil)
    }
}
