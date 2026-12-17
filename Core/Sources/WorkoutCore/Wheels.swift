import Foundation

/// A time as two wheels show it: minutes and seconds, each 0 to 59, so the longest time the wheels set is
/// 59 min 59 sec.
///
/// The model allows longer steps (`WorkoutModel.maxStepSeconds`). A stored time above the wheels' range
/// is shown as it is: the minutes wheel gets one more entry for it. The form holds the time as seconds,
/// so a time nobody turns a wheel on stays exactly what it was.
public enum TimeWheel {
    /// What each wheel offers.
    public static let range = 0...59

    /// The whole minutes of a time. Below zero reads as zero.
    public static func minutes(of total: Int) -> Int {
        max(total, 0) / 60
    }

    /// The seconds left over after the whole minutes. Below zero reads as zero.
    public static func seconds(of total: Int) -> Int {
        max(total, 0) % 60
    }

    /// The entries of the minutes wheel while it shows `total`: 0 to 59, and the time's own minutes as
    /// one more entry at the end when they are above 59.
    public static func minuteChoices(showing total: Int) -> [Int] {
        let own = minutes(of: total)
        return range.contains(own) ? Array(range) : Array(range) + [own]
    }

    public static func total(minutes: Int, seconds: Int) -> Int {
        max(minutes, 0) * 60 + max(seconds, 0)
    }

    /// "30 sec", "5 min", "1 min 30 sec"; "0 sec" for nothing.
    public static func text(_ total: Int) -> String {
        let whole = minutes(of: total)
        let rest = seconds(of: total)
        if whole > 0 && rest > 0 {
            return "\(whole) min \(rest) sec"
        }
        return whole > 0 ? "\(whole) min" : "\(rest) sec"
    }
}

/// The rounds of a repeat block as one wheel shows them. The first entry is "one per exercise" (`nil`):
/// the rounds then follow the number of exercises. After it come 1 to 99. A stored number outside that
/// (the model allows up to `WorkoutModel.maxRounds`) is one more entry at the end, so it is shown as it
/// is and stays until the wheel is turned.
public enum RoundsWheel {
    public static let range = 1...99

    public static func choices(showing rounds: Int?) -> [Int?] {
        var choices: [Int?] = [nil] + range.map { Optional($0) }
        if let rounds, !range.contains(rounds) {
            choices.append(rounds)
        }
        return choices
    }

    /// "One per exercise", "1 round", "4 rounds".
    public static func title(_ choice: Int?) -> String {
        guard let choice else { return "One per exercise" }
        return "\(choice) \(choice == 1 ? "round" : "rounds")"
    }

    /// What the rounds row says: "4", or "3 · one per exercise" while the rounds follow the exercises.
    public static func text(_ rounds: Int?, exercises: Int) -> String {
        guard let rounds else { return "\(max(exercises, 1)) · one per exercise" }
        return String(rounds)
    }
}
