import SwiftUI
import UIKit

/// The colours of the screens around the player, in light and dark. The step colours and the ink written
/// on them are in `StepPalette` and are the same in both.
nonisolated enum Theme {
    /// One colour for light and one for dark.
    nonisolated struct Pair: Sendable, Equatable {
        let light: StepPalette.RGB
        let dark: StepPalette.RGB

        /// The colour that follows the phone. The closure runs on whatever thread draws, so it must not
        /// belong to the main actor; it does not, because this type is `nonisolated`.
        var color: Color {
            let pair = self
            return Color(uiColor: UIColor { traits in
                let shown = traits.userInterfaceStyle == .dark ? pair.dark : pair.light
                return UIColor(red: shown.red, green: shown.green, blue: shown.blue, alpha: 1)
            })
        }
    }

    /// The space at the sides of these screens: the one the navigation bar gives its title and buttons.
    static let margin: CGFloat = 16

    static let ground = Pair(light: StepPalette.white, dark: StepPalette.RGB(0x14181C))
    static let text = Pair(light: StepPalette.ink, dark: StepPalette.RGB(0xF5F3F0))
    /// The second line of a row, and notes.
    static let quiet = Pair(light: StepPalette.RGB(0x5A636E), dark: StepPalette.RGB(0xA6AEB8))
    /// What is wrong with a form. The system's red is too light to read on white.
    static let problem = Pair(light: StepPalette.RGB(0xC4231A), dark: StepPalette.RGB(0xFF7A70))
    /// Fields and the quieter buttons.
    static let surface = Pair(light: StepPalette.RGB(0xF0F1F3), dark: StepPalette.RGB(0x242A31))
    static let line = Pair(light: StepPalette.RGB(0xDFE2E6), dark: StepPalette.RGB(0x353C45))
    /// The main button of a screen that has no orange one, and what is written on it.
    static let button = text
    static let buttonText = Pair(light: StepPalette.white, dark: StepPalette.ink)
    /// The Rounds tile, which has no step colour of its own.
    static let slate = Pair(light: StepPalette.ink, dark: StepPalette.pausedLevel)
    /// A switch that is on. Its knob is white, so in dark it cannot be the near-white of `text`.
    static let switchOn = Pair(light: StepPalette.ink, dark: StepPalette.rgb(for: .work))
}

extension View {
    /// A row of a plain list on the app's ground: the margins every screen shares, and no line under it.
    func plainRow(top: CGFloat = 6, bottom: CGFloat = 6, line: Bool = false) -> some View {
        listRowInsets(EdgeInsets(top: top, leading: Theme.margin, bottom: bottom, trailing: Theme.margin))
            .listRowSeparator(line ? .visible : .hidden)
            .listRowSeparatorTint(Theme.line.color)
            .listRowBackground(Theme.ground.color)
            .foregroundStyle(Theme.text.color)
    }

    /// A list without cards: rows straight on the ground.
    func plainList() -> some View {
        listStyle(.plain)
            .scrollContentBackground(.hidden)
            .environment(\.defaultMinListRowHeight, 0)
            .background(Theme.ground.color)
            .foregroundStyle(Theme.text.color)
    }
}
