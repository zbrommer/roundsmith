import SwiftUI
import WorkoutCore

/// The full-screen player: the whole workout before Start, then one step at a time, then the finish.
///
/// While a step runs, its colour drains down the screen and the seconds left are as large as the screen
/// allows, so both can be read from across a room. Nothing is cut off, in portrait or landscape, at any
/// text size: the countdown takes the room the words leave. When the words do not fit at the size the
/// phone asks for, they are drawn at the largest size that does fit; only when even the standard size does
/// not fit do they scroll. The countdown and the controls never scroll.
struct PlayerView: View {
    let model: PlayerViewModel

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var confirmingEnd = false
    /// The user ended the workout early: while the player closes, it must not say that it is complete.
    @State private var endedEarly = false

    private var ticking: Bool {
        model.state.status == .running && scenePhase == .active
    }

    var body: some View {
        let state = model.state
        // A container of its own, not a `Group`: what is attached below (`onDisappear` ends the workout) belongs
        // to the player and must not fire when Start or the finish swaps the screen inside it.
        ZStack {
            switch state.status {
            case .idle:
                PlayerReadyView(model: model) { dismiss() }
            case .running, .paused:
                PlayerRunningView(model: model, ticking: ticking) { confirmingEnd = true }
            case .finished:
                if endedEarly {
                    StepPalette.ink.color.ignoresSafeArea()
                } else {
                    PlayerFinishedView(model: model) { dismiss() }
                }
            }
        }
        // The status bar follows the ground it is on: dark text on the bright step colours, white text on
        // the dark paused and finished screens. Before Start the screen is the phone's own light or dark.
        .preferredColorScheme(Self.scheme(for: state.status))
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
                endedEarly = true
                model.leave()
                dismiss()
            }
            Button("Keep going", role: .cancel) {}
        }
    }

    static func scheme(for status: EngineStatus) -> ColorScheme? {
        switch status {
        case .idle: nil
        case .running: .light
        case .paused, .finished: .dark
        }
    }
}

// MARK: - Before Start

/// The workout before it starts: its name, how long it takes, its strip and what it is made of.
private struct PlayerReadyView: View {
    let model: PlayerViewModel
    let close: () -> Void

    /// The parts that show their steps, by id. Kept here so that turning the phone does not close them.
    @State private var open: Set<Int> = []

    var body: some View {
        GeometryReader { proxy in
            if proxy.size.width > proxy.size.height {
                HStack(spacing: 32) {
                    VStack(alignment: .leading, spacing: 20) {
                        total
                        WorkoutStrip(steps: model.plan.steps)
                            .frame(height: 32)
                    }
                    .frame(maxWidth: .infinity)
                    VStack(alignment: .leading, spacing: 8) {
                        closeRow
                        ScrollView {
                            VStack(alignment: .leading, spacing: 16) {
                                title
                                SoundLines(model: model)
                                parts
                            }
                        }
                        start
                    }
                    .frame(maxWidth: .infinity)
                }
                .padding(.vertical, 12)
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    closeRow
                    ScrollView {
                        VStack(alignment: .leading, spacing: 24) {
                            title
                            total
                                .frame(height: 130)
                            WorkoutStrip(steps: model.plan.steps)
                                .frame(height: 36)
                            // In here, not above Start: at the largest text sizes these lines are tall, and
                            // Start and the close button must stay on screen.
                            SoundLines(model: model)
                            parts
                        }
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    start
                }
                .padding(.bottom, 8)
            }
        }
        .padding(.horizontal, 24)
        .foregroundStyle(Theme.text.color)
        .background(Theme.ground.color)
    }

    private var closeRow: some View {
        CloseButton(action: close)
            .frame(maxWidth: .infinity, alignment: .trailing)
    }

    private var title: some View {
        Text(model.title)
            .font(.largeTitle.weight(.heavy))
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("player.title")
    }

    private var total: some View {
        let clock = TimeText.clock(model.plan.totalSeconds)
        return BigNumber(text: clock, spoken: "\(clock) in all", id: "player.total", alignment: .leading)
    }

    private var parts: some View {
        VStack(spacing: 0) {
            ForEach(model.plan.outline) { part in
                Divider()
                if part.hasMoreToShow {
                    let isOpen = open.contains(part.id)
                    Button {
                        withAnimation {
                            open.formSymmetricDifference([part.id])
                        }
                    } label: {
                        PlanPartRow(part: part, isOpen: isOpen)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityValue(isOpen ? "expanded" : "collapsed")
                    .accessibilityHint(isOpen ? "Hides the steps" : "Shows the steps")
                    .accessibilityIdentifier("player.part.\(part.id)")
                    if isOpen {
                        PlanPartSteps(part: part)
                    }
                } else {
                    PlanPartRow(part: part)
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("player.part.\(part.id)")
                }
            }
        }
    }

    private var start: some View {
        Button {
            model.start()
        } label: {
            WideLabel(title: model.isReady ? "Start" : "Getting ready", systemImage: model.isReady ? "play.fill" : nil, large: true)
        }
        .buttonStyle(BlockButtonStyle.go)
        .disabled(!model.isReady)
        .accessibilityIdentifier("player.start")
    }
}

/// One line of the outline. `isOpen` is nil for a line that has nothing more to show: it has no arrow.
private struct PlanPartRow: View {
    let part: PlanPart
    var isOpen: Bool?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(StepPalette.color(for: part.kind))
                .frame(width: 14, height: 14)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(part.title)
                    .font(.headline)
                if let detail = part.detail {
                    Text(detail)
                        .font(.subheadline)
                        .foregroundStyle(Theme.quiet.color)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: 4) {
                Text(TimeText.clock(part.seconds))
                    .font(.title3.weight(.bold))
                    .monospacedDigit()
                    .lineLimit(1)
                // Under the time, not beside the title: at large text sizes the title needs its whole line.
                if let isOpen {
                    Image(systemName: "chevron.down")
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(Theme.quiet.color)
                        .rotationEffect(.degrees(isOpen ? 180 : 0))
                        .accessibilityHidden(true)
                }
            }
            .layoutPriority(1)
        }
        .padding(.vertical, 12)
    }
}

/// The steps of an open part under its line: each round with its number, exercise and time and the rest
/// after it, or the single steps with their times. Lazy, because a repeat block can have hundreds of rounds.
private struct PlanPartSteps: View {
    let part: PlanPart

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 10) {
            ForEach(part.steps) { step in
                line(step)
            }
        }
        // In line with the words of the part, past its square.
        .padding(.leading, 26)
        .padding(.bottom, 16)
    }

    private func line(_ step: TimedStep) -> some View {
        let isRest = step.round != nil && step.kind == .rest
        return HStack(alignment: .firstTextBaseline, spacing: 10) {
            if let count = step.roundCount {
                // As wide as the last round's number, so the names line up.
                Text("\(count)")
                    .hidden()
                    .overlay(alignment: .trailing) {
                        if let round = step.round, !isRest {
                            Text("\(round)")
                                .fixedSize()
                        }
                    }
                    .foregroundStyle(Theme.quiet.color)
            }
            Text(step.name)
                .fontWeight(isRest ? .regular : .semibold)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(TimeText.clock(step.seconds))
                .lineLimit(1)
                .layoutPriority(1)
        }
        .font(.subheadline)
        .monospacedDigit()
        .foregroundStyle(isRest ? Theme.quiet.color : Theme.text.color)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken(step, isRest: isRest))
        .accessibilityIdentifier("player.step.\(step.index)")
    }

    /// "Round 1, Squat, 30 sec"
    private func spoken(_ step: TimedStep, isRest: Bool) -> String {
        let words = "\(step.name), \(TimeWheel.text(step.seconds))"
        guard let round = step.round, !isRest else { return words }
        return "Round \(round), \(words)"
    }
}

// MARK: - Running and paused

private struct PlayerRunningView: View {
    let model: PlayerViewModel
    let ticking: Bool
    let close: () -> Void

    /// The text sizes tried in turn, largest first: as the phone asks, then two smaller limits.
    private static let textLimits: (DynamicTypeSize, DynamicTypeSize, DynamicTypeSize) = (.accessibility5, .xxxLarge, .large)

    private var paused: Bool {
        model.state.status == .paused
    }

    private var kind: StepKind {
        model.state.currentStep?.kind ?? .work
    }

    private var ink: Color {
        paused ? StepPalette.white.color : StepPalette.ink.color
    }

    var body: some View {
        let state = model.state
        GeometryReader { proxy in
            if proxy.size.width > proxy.size.height {
                landscape(state)
            } else {
                portrait(state)
            }
        }
        .foregroundStyle(ink)
        .background {
            StepLevel(model: model, state: state, ticking: ticking,
                      color: paused ? StepPalette.pausedLevel.color : StepPalette.color(for: kind))
                .background(paused ? StepPalette.ink.color : StepPalette.pale(for: kind).color)
                .ignoresSafeArea()
        }
    }

    // MARK: Layouts

    private func portrait(_ state: EngineState) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            topRow(state)
            ViewThatFits(in: .vertical) {
                portraitWords(state, limit: Self.textLimits.0)
                portraitWords(state, limit: Self.textLimits.1)
                portraitWords(state, limit: Self.textLimits.2)
                // Even the smallest text does not fit: the countdown stays, and the words scroll under it.
                VStack(alignment: .leading, spacing: 16) {
                    countdown(state)
                        .frame(height: 130)
                    ScrollView {
                        words(state, limit: Self.textLimits.2)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            controls(state)
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 8)
    }

    /// The portrait screen above the controls, with its text no larger than `limit`.
    private func portraitWords(_ state: EngineState, limit: DynamicTypeSize) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            PlayerFacts(state: state)
            StepTitle(state: state, size: 46)
            // The ideal height is the smallest one: that is what the screen is measured with when it is
            // decided whether the words fit. Laid out, the countdown grows into the room that is left.
            countdown(state)
                .frame(minHeight: 150, idealHeight: 150, maxHeight: .infinity)
            PlayerLines(model: model, state: state)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .dynamicTypeSize(...limit)
    }

    private func landscape(_ state: EngineState) -> some View {
        HStack(spacing: 32) {
            countdown(state)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            VStack(alignment: .leading, spacing: 8) {
                topRow(state)
                ViewThatFits(in: .vertical) {
                    words(state, limit: Self.textLimits.0)
                    words(state, limit: Self.textLimits.1)
                    words(state, limit: Self.textLimits.2)
                    ScrollView {
                        words(state, limit: Self.textLimits.2)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                controls(state)
            }
            .frame(maxWidth: .infinity)
        }
        .padding(.vertical, 12)
        // The notch's margin is not there on a phone without one.
        .padding(.horizontal, 12)
    }

    /// The words without the countdown, no larger than `limit`: beside it in landscape, and under it in
    /// portrait when they have to scroll.
    private func words(_ state: EngineState, limit: DynamicTypeSize) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            PlayerFacts(state: state)
            StepTitle(state: state, size: 38)
            PlayerLines(model: model, state: state)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .dynamicTypeSize(...limit)
    }

    // MARK: Parts

    /// How far the workout has come, and the way out.
    private func topRow(_ state: EngineState) -> some View {
        HStack(spacing: 12) {
            WorkoutStrip(steps: model.plan.steps, progress: WorkoutStrip.Progress(current: state.currentStep?.index ?? 0, ink: ink))
                .frame(height: 10)
            CloseButton(action: close)
        }
    }

    private func countdown(_ state: EngineState) -> some View {
        let seconds = state.stepSecondsLeft
        return BigNumber(text: TimeText.countdown(seconds), spoken: "\(seconds) seconds left in this step",
                         id: "player.countdown", steady: true, sizedFor: seconds < 60 ? "00" : nil)
            .foregroundStyle(paused ? StepPalette.color(for: kind) : ink)
    }

    private func controls(_ state: EngineState) -> some View {
        HStack(spacing: 10) {
            sideButton("Back", systemImage: "backward.end.fill", id: "player.back") { model.back() }
            Button {
                if state.status == .running {
                    model.pause()
                } else {
                    model.resume()
                }
            } label: {
                WideLabel(title: paused ? "Resume" : "Pause", systemImage: paused ? "play.fill" : "pause.fill", large: true)
            }
            .buttonStyle(BlockButtonStyle(fill: paused ? StepPalette.color(for: kind) : ink,
                                          ink: paused ? StepPalette.ink.color : StepPalette.white.color))
            .accessibilityIdentifier("player.pauseResume")
            sideButton("Skip", systemImage: "forward.end.fill", id: "player.skip") { model.skip() }
        }
    }

    private func sideButton(_ title: String, systemImage: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.title)
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .frame(width: 76)
                .frame(minHeight: WideLabel.playerHeight)
        }
        .buttonStyle(BlockButtonStyle(fill: ink.opacity(0.14), ink: ink))
        .accessibilityLabel(title)
        .accessibilityIdentifier(id)
    }
}

/// The step's colour, as high as the time that is left in it. It is drawn 30 times a second while the step
/// runs, straight from the engine, so it sinks evenly between two ticks of the player. It is not an
/// animation: each picture is the level at that moment.
private struct StepLevel: View {
    let model: PlayerViewModel
    /// Not read here: a skip while paused changes it, and the level has to be drawn again.
    let state: EngineState
    let ticking: Bool
    let color: Color

    @State private var firstDraw = Date.now

    var body: some View {
        GeometryReader { proxy in
            if ticking {
                TimelineView(.periodic(from: firstDraw, by: 1.0 / 30)) { _ in
                    level(in: proxy.size)
                }
            } else {
                level(in: proxy.size)
            }
        }
        .accessibilityHidden(true)
    }

    private func level(in size: CGSize) -> some View {
        color
            .frame(width: size.width, height: size.height * model.stepFraction())
            .frame(width: size.width, height: size.height, alignment: .bottom)
    }
}

/// The kind of step, the round and the time left in the workout: side by side when they fit, else stacked.
private struct PlayerFacts: View {
    let state: EngineState

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                kind
                round
                Spacer(minLength: 10)
                left
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 10) {
                    kind
                    round
                }
                left
            }
            VStack(alignment: .leading, spacing: 2) {
                kind
                round
                left
            }
        }
        .font(.headline)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Left out when the step is called by its kind ("Rest"): the title says it then.
    @ViewBuilder
    private var kind: some View {
        if let step = state.currentStep, step.name != step.kind.defaultName {
            Text(step.kind.defaultName)
                .accessibilityIdentifier("player.kind")
        }
    }

    @ViewBuilder
    private var round: some View {
        if let round = state.round, let count = state.roundCount {
            Text("Round \(round) of \(count)")
                .monospacedDigit()
                .accessibilityIdentifier("player.round")
        }
    }

    private var left: some View {
        Text("\(TimeText.clock(state.workoutSecondsLeft)) left")
            .monospacedDigit()
            .accessibilityLabel("\(TimeText.clock(state.workoutSecondsLeft)) left in workout")
            .accessibilityIdentifier("player.workoutLeft")
    }
}

/// The step's name and its tip. Both wrap and take the height they need, so neither is cut short.
private struct StepTitle: View {
    let state: EngineState
    /// The name grows with the text size, up to a quarter more: it starts so large that growing further
    /// would only break long words in two.
    private let largest: CGFloat
    @ScaledMetric private var size: CGFloat

    init(state: EngineState, size: CGFloat) {
        self.state = state
        largest = size * 1.25
        _size = ScaledMetric(wrappedValue: size, relativeTo: .largeTitle)
    }

    var body: some View {
        if let step = state.currentStep {
            VStack(alignment: .leading, spacing: 6) {
                Text(step.name)
                    .font(.system(size: min(size, largest), weight: .heavy))
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("player.stepName")
                if let tip = step.tip {
                    Text(tip)
                        .font(.title3)
                        .accessibilityIdentifier("player.tip")
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// Paused, what comes next, and anything to say about sound.
private struct PlayerLines: View {
    let model: PlayerViewModel
    let state: EngineState

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if state.status == .paused {
                Text(model.interrupted ? "Paused (interrupted)" : "Paused")
                    .font(.title2.weight(.bold))
                    .accessibilityIdentifier("player.paused")
            }
            Text(state.nextStep.map { "Next: \($0.name)" } ?? "Last step")
                .font(state.status == .paused ? .title3 : .title2.weight(.bold))
                .accessibilityIdentifier("player.next")
            SoundLines(model: model)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Finished

private struct PlayerFinishedView: View {
    let model: PlayerViewModel
    let done: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            // As large as the width allows, and never so tall that the lines under it have no room.
            BigNumber(text: "Done", spoken: "Workout complete", id: "player.stepName", alignment: .leading,
                      traits: [.isStaticText, .isHeader])
                .frame(minHeight: 60, maxHeight: 190)
                .frame(maxHeight: .infinity, alignment: .bottom)
            WorkoutStrip(steps: model.plan.steps)
                .frame(height: 36)
            // A long name on a phone on its side has little room: then the words scroll, and the button stays.
            ViewThatFits(in: .vertical) {
                words
                ScrollView { words }
            }
            .frame(maxHeight: .infinity, alignment: .top)
            Button(action: done) {
                WideLabel(title: "Back to workouts", large: true)
            }
            .buttonStyle(BlockButtonStyle(fill: StepPalette.white.color, ink: StepPalette.ink.color))
            .accessibilityIdentifier("player.done")
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 24)
        .padding(.top, 16)
        .padding(.bottom, 8)
        .foregroundStyle(StepPalette.white.color)
        .background(StepPalette.ink.color.ignoresSafeArea())
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(model.title)
                .font(.title2.weight(.bold))
                .accessibilityIdentifier("player.title")
            Text("\(TimeText.clock(model.plan.totalSeconds)) workout")
                .font(.title3)
                .monospacedDigit()
            SoundLines(model: model)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Shared parts

/// What there is to say about sound: that it is off, why, or that another voice speaks. Nothing otherwise.
private struct SoundLines: View {
    let model: PlayerViewModel

    var body: some View {
        if let line = model.soundLine {
            Text(line)
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("player.sound")
        }
        if let line = model.voiceLine {
            Text(line)
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("player.voiceMissing")
        }
        // How the voice rendered ("Voice: 18/18 phrases, 22050 Hz Float32") is for whoever builds the
        // app: a Debug build shows it, a Release build does not. The log has it in every build.
        #if DEBUG
        if let voice = model.soundStatus.voice {
            Text(voice)
                .font(.caption2)
                .opacity(0.8)
                .accessibilityIdentifier("player.voice")
        }
        #endif
    }
}

private struct CloseButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.system(size: 20, weight: .bold))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Close")
        .accessibilityIdentifier("player.close")
        // The cross, not its touch area, lines up with the edge of the text.
        .padding(.trailing, -12)
    }
}
