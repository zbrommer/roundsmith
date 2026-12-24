import Foundation

/// One line of a workout's summary: a run of single steps of the same kind, or one repeat block.
public struct PlanPart: Sendable, Hashable, Identifiable {
    /// The index of the part's first step in the plan.
    public let id: Int
    public let kind: StepKind
    /// "Warm-up", "6 rounds", or the step's own name when the part is one step.
    public let title: String
    /// "5 steps", "30 s work, 90 s rest", or the kind of a single step. Nil when it would only repeat the title.
    public let detail: String?
    public let seconds: Int
    /// What the line sums up, in order.
    public let steps: [TimedStep]

    /// Whether the steps say more than the line does. One single step is already named by it; the exercise
    /// of a round is not, even when there is one round.
    public var hasMoreToShow: Bool {
        steps.count > 1 || steps.first?.round != nil
    }
}

extension ExpandedWorkout {
    /// The workout in a few lines, in order: what the player shows before Start. The seconds of the parts
    /// add up to `totalSeconds`.
    public var outline: [PlanPart] {
        var groups: [[TimedStep]] = []
        for step in steps {
            if let last = groups.last?.last, Self.belongTogether(last, step) {
                groups[groups.count - 1].append(step)
            } else {
                groups.append([step])
            }
        }
        return groups.compactMap(Self.part)
    }

    private static func belongTogether(_ first: TimedStep, _ second: TimedStep) -> Bool {
        if first.round != nil || second.round != nil {
            return first.blockIndex == second.blockIndex
        }
        return first.kind == second.kind
    }

    private static func part(_ group: [TimedStep]) -> PlanPart? {
        guard let first = group.first else { return nil }
        let seconds = group.reduce(0) { $0 + $1.seconds }
        if let rounds = first.roundCount {
            var detail = "\(LengthText.short(first.seconds)) work"
            if let rest = group.first(where: { $0.kind == .rest }) {
                detail += ", \(LengthText.short(rest.seconds)) rest"
            }
            return PlanPart(id: first.index, kind: .work, title: "\(rounds) \(rounds == 1 ? "round" : "rounds")",
                            detail: detail, seconds: seconds, steps: group)
        }
        let word = first.kind.defaultName
        if group.count == 1 {
            return PlanPart(id: first.index, kind: first.kind, title: first.name,
                            detail: first.name == word ? nil : word, seconds: seconds, steps: group)
        }
        return PlanPart(id: first.index, kind: first.kind, title: word, detail: "\(group.count) steps", seconds: seconds, steps: group)
    }
}

/// A length of time in running text.
public enum LengthText {
    /// "30 s", "90 s", "2 min", "2:15": seconds below 100, whole minutes, and otherwise minutes and seconds.
    public static func short(_ seconds: Int) -> String {
        if seconds < 100 { return "\(seconds) s" }
        if seconds % 60 == 0 { return "\(seconds / 60) min" }
        let tail = seconds % 60
        return "\(seconds / 60):\(tail < 10 ? "0" : "")\(tail)"
    }
}

/// Where each step sits in a strip that shows a whole workout to scale.
public enum StripLayout {
    public struct Segment: Sendable, Equatable {
        public let x: Double
        public let width: Double
    }

    /// One segment per length, in order, as wide as its share of the total. Together with the gaps they
    /// fill `width`. Gaps shrink when there are many segments, so they never take more than half of it.
    public static func segments(lengths: [Int], width: Double, gap: Double) -> [Segment] {
        let total = lengths.reduce(0) { $0 + max($1, 0) }
        guard total > 0, width > 0 else { return [] }
        let space = min(max(gap, 0), width / Double(2 * lengths.count))
        let room = width - space * Double(lengths.count - 1)
        var x = 0.0
        return lengths.map { length in
            let segment = Segment(x: x, width: room * Double(max(length, 0)) / Double(total))
            x += segment.width + space
            return segment
        }
    }
}
