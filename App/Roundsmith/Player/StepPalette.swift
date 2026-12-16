import SwiftUI
import WorkoutCore

/// The colour and the word for each kind of step. The word is always shown with the colour, so colour is
/// never the only signal. Each colour has a contrast of at least 4.5 to 1 against white text.
enum StepPalette {
    static func color(for kind: StepKind?) -> Color {
        switch kind {
        case .warmUp: Color(red: 0.66, green: 0.35, blue: 0.00)
        case .work: Color(red: 0.76, green: 0.25, blue: 0.05)
        case .rest: Color(red: 0.06, green: 0.46, blue: 0.43)
        case .coolDown: Color(red: 0.11, green: 0.31, blue: 0.85)
        case nil: Color(red: 0.12, green: 0.16, blue: 0.22)
        }
    }

    static func label(for kind: StepKind) -> String {
        switch kind {
        case .warmUp: "WARM-UP"
        case .work: "WORK"
        case .rest: "REST"
        case .coolDown: "COOL-DOWN"
        }
    }
}

/// Times as the player writes them.
enum TimeText {
    /// "1:05" for 65, "0:07" for 7, "12:00" for 720. Below zero reads as zero.
    static func clock(_ seconds: Int) -> String {
        let total = max(seconds, 0)
        let tail = total % 60
        return "\(total / 60):\(tail < 10 ? "0" : "")\(tail)"
    }
}
