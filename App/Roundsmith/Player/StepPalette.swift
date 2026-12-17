import Foundation
import SwiftUI
import WorkoutCore

/// The colour and the word for each kind of step. The word is always shown with the colour, so colour is
/// never the only signal. Each colour has a contrast of at least 4.5 to 1 against white text (a unit test
/// computes it).
enum StepPalette {
    /// Red, green and blue from 0 to 1.
    nonisolated struct RGB: Sendable, Equatable {
        let red: Double
        let green: Double
        let blue: Double

        /// This colour seen through a layer of black with this opacity.
        func under(black opacity: Double) -> RGB {
            let keep = 1 - min(max(opacity, 0), 1)
            return RGB(red: red * keep, green: green * keep, blue: blue * keep)
        }

        /// Relative luminance as WCAG defines it.
        var luminance: Double {
            func linear(_ channel: Double) -> Double {
                channel <= 0.039_28 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
        }

        /// The contrast ratio of white on this colour, from 1 to 21.
        var contrastWithWhite: Double {
            1.05 / (luminance + 0.05)
        }
    }

    /// How dark the paused player's layer of black is.
    static let pausedDimming = 0.3
    /// How dark the circle behind the close button is.
    static let closeButtonBacking = 0.3

    nonisolated static func rgb(for kind: StepKind?) -> RGB {
        switch kind {
        case .warmUp: RGB(red: 0.66, green: 0.35, blue: 0.00)
        case .work: RGB(red: 0.76, green: 0.25, blue: 0.05)
        case .rest: RGB(red: 0.06, green: 0.46, blue: 0.43)
        case .coolDown: RGB(red: 0.11, green: 0.31, blue: 0.85)
        case nil: RGB(red: 0.12, green: 0.16, blue: 0.22)
        }
    }

    static func color(for kind: StepKind?) -> Color {
        let value = rgb(for: kind)
        return Color(red: value.red, green: value.green, blue: value.blue)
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
