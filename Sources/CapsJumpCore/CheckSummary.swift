// What the Check Config window shows, from the same findings `capsjump check` prints: a
// headline with how many problems there are, the problems first, then the notes, and the
// checks that passed apart, under a count, since with a real config they run to fifty lines
// and would bury the one that matters. Each group keeps the checkup's own order.

import Foundation

public struct CheckSummary: Sendable, Equatable {
    public let problems: [Finding]
    public let notes: [Finding]
    public let passed: [Finding]

    public init(_ findings: [Finding]) {
        problems = findings.filter { $0.level == .problem }
        notes = findings.filter { $0.level == .note }
        passed = findings.filter { $0.level == .ok }
    }

    public var headline: String {
        switch problems.count {
        case 0: "The config is fine"
        case 1: "The config has 1 problem"
        case let count: "The config has \(count) problems"
        }
    }

    /// The fold that holds the checks that passed; nil when none did.
    public var passedLabel: String? {
        switch passed.count {
        case 0: nil
        case 1: "1 check passed"
        case let count: "\(count) checks passed"
        }
    }
}
