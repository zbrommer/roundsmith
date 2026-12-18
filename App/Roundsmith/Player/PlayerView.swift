import SwiftUI
import WorkoutCore

/// The full-screen player: the countdown in a ring, the step and what comes next, and the controls.
///
/// Nothing on it is cut off, in portrait or landscape, at any text size. The ring takes the room the
/// words leave. When the words do not fit at the size the phone asks for, they are drawn at the largest
/// size that does fit; only when even the standard size does not fit do they scroll, under the ring at
/// its smallest. The countdown and the controls never scroll.
struct PlayerView: View {
    let model: PlayerViewModel

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var confirmingEnd = false

    /// The text sizes tried in turn, largest first: as the phone asks, then two smaller limits.
    private static let textLimits: (DynamicTypeSize, DynamicTypeSize, DynamicTypeSize) = (.accessibility5, .xxxLarge, .large)
    /// Room kept free at the top for the close button.
    private static let topRoom: CGFloat = 40

    private var ticking: Bool {
        model.state.status == .running && scenePhase == .active
    }

    var body: some View {
        let state = model.state
        ZStack {
            StepPalette.color(for: state.status == .finished ? nil : state.currentStep?.kind)
                .ignoresSafeArea()
            if state.status == .paused {
                Color.black.opacity(StepPalette.pausedDimming).ignoresSafeArea()
            }
            GeometryReader { proxy in
                if proxy.size.width > proxy.size.height {
                    landscape(state)
                } else {
                    portrait(state)
                }
            }
        }
        .foregroundStyle(.white)
        .overlay(alignment: .topTrailing) { closeButton(state) }
        .task { await model.prepare() }
        .task(id: ticking) {
            guard ticking else { return }
            while !Task.isCancelled {
                model.tick()
                do {
                    try await Task.sleep(for: .milliseconds(100))
                } catch {
                    return
                }
            }
        }
        .onChange(of: scenePhase) { _, phase in
            model.sceneChanged(active: phase == .active)
        }
        .onDisappear { model.leave() }
        // An alert, as in the builder: both answers are always on screen.
        .alert("End workout?", isPresented: $confirmingEnd) {
            Button("End workout", role: .destructive) {
                model.leave()
                dismiss()
            }
            Button("Keep going", role: .cancel) {}
        }
    }

    // MARK: Layouts

    private func portrait(_ state: EngineState) -> some View {
        VStack(spacing: 16) {
            ViewThatFits(in: .vertical) {
                portraitWords(state, limit: Self.textLimits.0)
                portraitWords(state, limit: Self.textLimits.1)
                portraitWords(state, limit: Self.textLimits.2)
                // Even the smallest text does not fit: the ring stays where it is, at its smallest, and
                // the words scroll under it.
                VStack(spacing: 16) {
                    ring(state, smallest: 170)
                        .frame(width: 170, height: 170)
                    ScrollView {
                        landscapeWords(state, limit: Self.textLimits.2)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.top, Self.topRoom)
            controls(state)
        }
        .padding()
    }

    /// The portrait screen above the controls, with its text no larger than `limit`.
    private func portraitWords(_ state: EngineState, limit: DynamicTypeSize) -> some View {
        VStack(spacing: 16) {
            header(state)
            ring(state, smallest: 170)
            details(state)
        }
        .frame(maxWidth: .infinity)
        .dynamicTypeSize(...limit)
    }

    private func landscape(_ state: EngineState) -> some View {
        HStack(spacing: 24) {
            ring(state, smallest: 150)
            VStack(spacing: 12) {
                ViewThatFits(in: .vertical) {
                    landscapeWords(state, limit: Self.textLimits.0)
                    landscapeWords(state, limit: Self.textLimits.1)
                    landscapeWords(state, limit: Self.textLimits.2)
                    ScrollView {
                        landscapeWords(state, limit: Self.textLimits.2)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.top, Self.topRoom)
                controls(state)
            }
            .frame(maxWidth: .infinity)
        }
        .padding()
    }

    /// The words without the ring, no larger than `limit`: beside the ring in landscape, and under it in
    /// portrait when they have to scroll.
    private func landscapeWords(_ state: EngineState, limit: DynamicTypeSize) -> some View {
        VStack(spacing: 10) {
            header(state)
            details(state)
        }
        .frame(maxWidth: .infinity)
        .dynamicTypeSize(...limit)
    }

    // MARK: Parts

    /// The kind, the step's name and its tip. Every line wraps and takes the height it needs, so none
    /// is cut short.
    @ViewBuilder
    private func header(_ state: EngineState) -> some View {
        VStack(spacing: 6) {
            if state.status == .finished {
                Text("DONE")
                    .font(.headline)
                    .accessibilityIdentifier("player.kind")
                Text("Workout complete")
                    .font(.largeTitle.bold())
                    .multilineTextAlignment(.center)
                    .accessibilityIdentifier("player.stepName")
            } else if let step = state.currentStep {
                Text(StepPalette.label(for: step.kind))
                    .font(.headline)
                    .accessibilityIdentifier("player.kind")
                Text(step.name)
                    .font(.largeTitle.bold())
                    .multilineTextAlignment(.center)
                    .accessibilityIdentifier("player.stepName")
                if let tip = step.tip {
                    Text(tip)
                        .font(.subheadline)
                        .multilineTextAlignment(.center)
                        .accessibilityIdentifier("player.tip")
                }
            } else {
                Text(model.title)
                    .font(.largeTitle.bold())
                    .multilineTextAlignment(.center)
                    .accessibilityIdentifier("player.stepName")
            }
            if state.status == .paused {
                Text(model.interrupted ? "PAUSED (INTERRUPTED)" : "PAUSED")
                    .font(.headline)
                    .multilineTextAlignment(.center)
                    .accessibilityIdentifier("player.paused")
            }
        }
        .frame(maxWidth: .infinity)
        .fixedSize(horizontal: false, vertical: true)
    }

    /// The ring with the countdown in it. It is as large as the room it is given, between `smallest`
    /// and 340 points. The countdown has one line and shrinks to fit the ring.
    private func ring(_ state: EngineState, smallest: CGFloat) -> some View {
        let total = Double(state.currentStep?.seconds ?? 0)
        let fraction = total > 0 ? min(max(state.stepRemaining / total, 0), 1) : 0
        return ZStack {
            Circle()
                .stroke(.white.opacity(0.25), lineWidth: 14)
            Circle()
                .trim(from: 0, to: fraction)
                .stroke(.white, style: StrokeStyle(lineWidth: 14, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text(TimeText.clock(state.stepSecondsLeft))
                .font(.system(size: 84, weight: .bold, design: .rounded))
                .monospacedDigit()
                .minimumScaleFactor(0.25)
                .lineLimit(1)
                .padding(22)
                .accessibilityIdentifier("player.countdown")
                .accessibilityLabel("\(state.stepSecondsLeft) seconds left in this step")
        }
        .padding(7)
        .aspectRatio(1, contentMode: .fit)
        // The ideal size is the smallest one: that is what the screen is measured with when it is
        // decided whether the words fit. Laid out, the ring grows into the room that is left.
        .frame(minWidth: smallest, idealWidth: smallest, maxWidth: 340,
               minHeight: smallest, idealHeight: smallest, maxHeight: 340)
    }

    /// What comes next, the round, the time left in the workout, and anything to say about sound.
    @ViewBuilder
    private func details(_ state: EngineState) -> some View {
        VStack(spacing: 6) {
            if state.status != .finished {
                Text(state.nextStep.map { "Next: \($0.name)" } ?? "Last step")
                    .font(.title3)
                    .multilineTextAlignment(.center)
                    .accessibilityIdentifier("player.next")
                if let round = state.round, let count = state.roundCount {
                    Text("Round \(round) of \(count)")
                        .font(.title3.weight(.semibold))
                        .multilineTextAlignment(.center)
                        .accessibilityIdentifier("player.round")
                }
                Text("\(TimeText.clock(state.workoutSecondsLeft)) left in workout")
                    .font(.body)
                    .monospacedDigit()
                    .multilineTextAlignment(.center)
                    .accessibilityIdentifier("player.workoutLeft")
            }
            if let line = model.soundLine {
                Text(line)
                    .font(.footnote)
                    .multilineTextAlignment(.center)
                    .accessibilityIdentifier("player.sound")
            }
            if let line = model.voiceLine {
                Text(line)
                    .font(.footnote)
                    .multilineTextAlignment(.center)
                    .accessibilityIdentifier("player.voiceMissing")
            }
            // How the voice rendered ("Voice: 18/18 phrases, 22050 Hz Float32") is for whoever builds the
            // app: a Debug build shows it, a Release build does not. The log has it in every build.
            #if DEBUG
            if let voice = model.soundStatus.voice {
                Text(voice)
                    .font(.caption2)
                    .multilineTextAlignment(.center)
                    .opacity(0.7)
                    .accessibilityIdentifier("player.voice")
            }
            #endif
        }
        .frame(maxWidth: .infinity)
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private func controls(_ state: EngineState) -> some View {
        switch state.status {
        case .idle:
            Button {
                model.start()
            } label: {
                wideLabel(Text(model.isReady ? "Start" : "Getting ready"))
            }
            .buttonStyle(.borderedProminent)
            .tint(.white.opacity(0.25))
            .disabled(!model.isReady)
            .accessibilityIdentifier("player.start")
        case .running, .paused:
            HStack(spacing: 16) {
                controlButton("Back", systemImage: "backward.end.fill", id: "player.back") { model.back() }
                Button {
                    if state.status == .running {
                        model.pause()
                    } else {
                        model.resume()
                    }
                } label: {
                    wideLabel(Label(state.status == .running ? "Pause" : "Resume",
                                    systemImage: state.status == .running ? "pause.fill" : "play.fill"))
                }
                .buttonStyle(.borderedProminent)
                .tint(.white.opacity(0.25))
                .accessibilityIdentifier("player.pauseResume")
                controlButton("Skip", systemImage: "forward.end.fill", id: "player.skip") { model.skip() }
            }
        case .finished:
            Button {
                dismiss()
            } label: {
                wideLabel(Text("Done"))
            }
            .buttonStyle(.borderedProminent)
            .tint(.white.opacity(0.25))
            .accessibilityIdentifier("player.done")
        }
    }

    /// The label of a wide button: one line that shrinks before it is cut, at least 64 points high.
    private func wideLabel(_ label: some View) -> some View {
        label
            .font(.title2.bold())
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .frame(maxWidth: .infinity, minHeight: 64)
    }

    private func controlButton(_ title: String, systemImage: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .labelStyle(.iconOnly)
                .font(.title2)
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                .frame(width: 64, height: 64)
        }
        .buttonStyle(.bordered)
        .tint(.white)
        .accessibilityLabel(title)
        .accessibilityIdentifier(id)
    }

    /// The close button: a white cross on a dark circle, so it reads on every step colour and on the
    /// dimmed paused screen alike.
    @ViewBuilder
    private func closeButton(_ state: EngineState) -> some View {
        if state.status != .finished {
            Button {
                if state.status == .idle {
                    dismiss()
                } else {
                    confirmingEnd = true
                }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 32, height: 32)
                    .background(Color.black.opacity(StepPalette.closeButtonBacking), in: Circle())
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Close")
            .accessibilityIdentifier("player.close")
            .padding(.trailing, 8)
        }
    }
}
