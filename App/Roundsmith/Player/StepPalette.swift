import Foundation
import SwiftUI
import WorkoutCore

/// The app's colours: one bright colour for each kind of step, a pale one to go with it, and the dark ink
/// of the icon that is written on both. The kind's word or the step's name is always shown with the
/// colour, so colour is never the only signal. Unit tests compute every contrast the screens rely on.
enum StepPalette {
    /// Red, green and blue from 0 to 1.
    nonisolated struct RGB: Sendable, Equatable {
        let red: Double
        let green: Double
        let blue: Double

        init(red: Double, green: Double, blue: Double) {
            self.red = red
            self.green = green
            self.blue = blue
        }

        /// `0xFF6B2B`
        init(_ hex: Int) {
            self.init(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
        }

        var color: Color {
            Color(red: red, green: green, blue: blue)
        }

        /// Relative luminance as WCAG defines it.
        var luminance: Double {
            func linear(_ channel: Double) -> Double {
                channel <= 0.039_28 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
        }

        /// The contrast ratio of two colours, from 1 to 21.
        func contrast(with other: RGB) -> Double {
            let lighter = max(luminance, other.luminance)
            let darker = min(luminance, other.luminance)
            return (lighter + 0.05) / (darker + 0.05)
        }
    }

    nonisolated static let white = RGB(0xFFFFFF)
    /// The icon's charcoal: text on every step colour, and the ground of the paused and finished screens.
    nonisolated static let ink = RGB(0x1E2329)
    /// What is left of the step on the paused screen, on `ink`.
    nonisolated static let pausedLevel = RGB(0x313943)

    /// The colour of a kind of step.
    nonisolated static func rgb(for kind: StepKind) -> RGB {
        switch kind {
        case .warmUp: RGB(0xFFC53D)
        case .work: RGB(0xFF6B2B)
        case .rest: RGB(0x45D0B5)
        case .coolDown: RGB(0x86B7FF)
        }
    }

    /// The pale colour of a kind: the part of the screen the step has already used up.
    nonisolated static func pale(for kind: StepKind) -> RGB {
        switch kind {
        case .warmUp: RGB(0xFFE3A0)
        case .work: RGB(0xFFB48F)
        case .rest: RGB(0xA9EADC)
        case .coolDown: RGB(0xC9DFFF)
        }
    }

    static func color(for kind: StepKind) -> Color {
        rgb(for: kind).color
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

    /// The countdown: the seconds alone in the last minute ("45", "7"), so they can be as large as the
    /// screen allows, and "1:30" above it.
    static func countdown(_ seconds: Int) -> String {
        seconds < 60 ? "\(max(seconds, 0))" : clock(seconds)
    }
}
