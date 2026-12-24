import SwiftUI
import WorkoutCore

/// A whole workout as one strip, each step to scale. In colour it shows what the workout is made of; with
/// `progress` it is drawn in one ink and shows how far the workout has come. It repeats what is written
/// beside it, so VoiceOver skips it.
struct WorkoutStrip: View {
    struct Progress: Equatable {
        /// The index of the step that is running.
        let current: Int
        let ink: Color
    }

    let steps: [TimedStep]
    var progress: Progress?

    var body: some View {
        Canvas { context, size in
            let segments = StripLayout.segments(lengths: steps.map(\.seconds), width: size.width, gap: 2)
            for (step, segment) in zip(steps, segments) {
                let frame = CGRect(x: segment.x, y: 0, width: segment.width, height: size.height)
                let corner = min(size.height / 3, segment.width / 2, 5)
                context.fill(Path(roundedRect: frame, cornerRadius: corner), with: .color(color(of: step)))
            }
        }
        .accessibilityHidden(true)
    }

    private func color(of step: TimedStep) -> Color {
        guard let progress else { return StepPalette.color(for: step.kind) }
        if step.index == progress.current { return progress.ink }
        return progress.ink.opacity(step.index < progress.current ? 0.22 : 0.5)
    }
}
