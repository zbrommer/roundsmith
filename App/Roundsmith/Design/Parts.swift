import SwiftUI
import WorkoutCore

/// The label of a wide button: one line that shrinks before it is cut.
struct WideLabel: View {
    /// The player's buttons are taller than those of the forms: they are pressed mid-workout.
    static let playerHeight: CGFloat = 76
    static let formHeight: CGFloat = 60

    let title: String
    var systemImage: String?
    /// The size of the player's buttons.
    var large = false

    /// Compact when the phone is on its side. The buttons of a form are then lower: with the keyboard up
    /// there is little room above them for the field being typed in.
    @Environment(\.verticalSizeClass) private var heightClass

    private var height: CGFloat {
        if large { return Self.playerHeight }
        return heightClass == .compact ? 44 : Self.formHeight
    }

    var body: some View {
        HStack(spacing: 10) {
            if let systemImage {
                Image(systemName: systemImage)
                    .accessibilityHidden(true)
            }
            Text(title)
        }
        .font((large ? Font.title2 : Font.title3).weight(.bold))
        .lineLimit(1)
        .minimumScaleFactor(0.5)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, minHeight: height)
    }
}

extension BlockButtonStyle {
    /// Orange, for starting a workout or getting to one.
    static var go: BlockButtonStyle {
        BlockButtonStyle(fill: StepPalette.color(for: .work), ink: StepPalette.ink.color)
    }

    /// The main button of a screen.
    static var main: BlockButtonStyle {
        BlockButtonStyle(fill: Theme.button.color, ink: Theme.buttonText.color)
    }

    /// Everything beside the main button.
    static var quiet: BlockButtonStyle {
        BlockButtonStyle(fill: Theme.surface.color, ink: Theme.text.color, corner: 18)
    }
}

/// A short figure in the app's number font that grows with the text size: a time in a row or on a tile.
struct FigureText: View {
    let text: String
    @ScaledMetric private var size: CGFloat

    init(_ text: String, size: CGFloat) {
        self.text = text
        _size = ScaledMetric(wrappedValue: size, relativeTo: .title)
    }

    var body: some View {
        Text(text)
            .font(Font(FigureFont.font(size: size)))
            .lineLimit(1)
            .minimumScaleFactor(0.4)
    }
}

/// The heading of a part of a form.
struct PartHeading: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.title3.weight(.bold))
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A quiet line of explanation.
struct NoteText: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(Theme.quiet.color)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A one-line text field with its name above it. The whole box takes the tap: `focus` gives the field the
/// keyboard when a tap lands beside its line of text.
struct NamedField<Field: View>: View {
    let title: String
    let focus: () -> Void
    @ViewBuilder let field: () -> Field

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.quiet.color)
                // The field says it: VoiceOver would read it twice.
                .accessibilityHidden(true)
            field()
                .font(.title3)
                .padding(.horizontal, 16)
                .frame(minHeight: 54)
                .background {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(Theme.surface.color)
                        .onTapGesture(perform: focus)
                }
        }
    }
}

/// The live total and the buttons of a pinned bar: one above the other, or side by side with the phone on
/// its side, where the keyboard and a tall bar would leave no room for the form.
struct TotalAndButtons<Content: View>: View {
    @ViewBuilder let content: () -> Content

    @Environment(\.verticalSizeClass) private var heightClass

    var body: some View {
        let layout = heightClass == .compact
            ? AnyLayout(HStackLayout(spacing: 24))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
        layout(content)
    }
}

/// What a workout comes to, live: a few words, the total and the strip. VoiceOver reads one sentence.
struct TotalLine: View {
    let words: String
    let plan: ExpandedWorkout
    let spoken: String
    let id: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(words)
                    .font(.headline)
                    .monospacedDigit()
                Spacer(minLength: 0)
                FigureText(TimeText.clock(plan.totalSeconds), size: 34)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            WorkoutStrip(steps: plan.steps)
                .frame(height: 14)
                .background {
                    // An empty workout has no strip yet: its place is shown.
                    if plan.steps.isEmpty {
                        RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Theme.surface.color)
                    }
                }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isStaticText)
        .accessibilityLabel(spoken)
        .accessibilityIdentifier(id)
    }
}

extension View {
    /// The bar pinned to the bottom of a form, on top of the keyboard when it is up.
    func pinnedBar() -> some View {
        padding(.horizontal, Theme.margin)
            .padding(.top, 10)
            .padding(.bottom, 8)
            .frame(maxWidth: .infinity)
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
            .foregroundStyle(Theme.text.color)
            .background(Theme.ground.color)
            .overlay(alignment: .top) {
                Rectangle()
                    .fill(Theme.line.color)
                    .frame(height: 1)
            }
    }
}
