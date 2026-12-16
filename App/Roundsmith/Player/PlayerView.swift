import SwiftUI
import WorkoutCore

/// The full-screen player: the countdown in a ring, the step and what comes next, and the controls.
struct PlayerView: View {
    let model: PlayerViewModel

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var confirmingEnd = false

    private var ticking: Bool {
        model.state.status == .running && scenePhase == .active
    }

    var body: some View {
        let state = model.state
        ZStack {
            StepPalette.color(for: state.status == .finished ? nil : state.currentStep?.kind)
                .ignoresSafeArea()
            if state.status == .paused {
                Color.black.opacity(0.3).ignoresSafeArea()
            }
            GeometryReader { proxy in
                if proxy.size.width > proxy.size.height {
                    HStack(spacing: 24) {
                        ring(state)
                        VStack(spacing: 12) {
                            header(state)
                            details(state)
                            controls(state)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .padding()
                } else {
                    VStack(spacing: 16) {
                        header(state)
                        ring(state)
                        details(state)
                        Spacer(minLength: 0)
                        controls(state)
                    }
                    .padding()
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
        .confirmationDialog("End workout?", isPresented: $confirmingEnd, titleVisibility: .visible) {
            Button("End workout", role: .destructive) {
                model.leave()
                dismiss()
            }
            .accessibilityIdentifier("player.confirmEnd")
            Button("Keep going", role: .cancel) {}
        }
    }

    // MARK: Parts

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
                    .minimumScaleFactor(0.6)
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
                    .accessibilityIdentifier("player.stepName")
            }
            if state.status == .paused {
                Text(model.interrupted ? "PAUSED (INTERRUPTED)" : "PAUSED")
                    .font(.headline)
                    .accessibilityIdentifier("player.paused")
            }
        }
        .padding(.top, 28)
    }

    private func ring(_ state: EngineState) -> some View {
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
                .minimumScaleFactor(0.4)
                .lineLimit(1)
                .padding(24)
                .accessibilityIdentifier("player.countdown")
                .accessibilityLabel("\(state.stepSecondsLeft) seconds left in this step")
        }
        .aspectRatio(1, contentMode: .fit)
        .frame(maxWidth: 340)
        .padding(8)
    }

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
                        .accessibilityIdentifier("player.round")
                }
                Text("\(TimeText.clock(state.workoutSecondsLeft)) left in workout")
                    .font(.body)
                    .monospacedDigit()
                    .accessibilityIdentifier("player.workoutLeft")
            }
            if let problem = model.soundStatus.problem {
                Text(problem)
                    .font(.footnote)
                    .accessibilityIdentifier("player.sound")
            } else if model.soundStatus.voiceIncomplete {
                Text("Voice unavailable: beeps mark each step")
                    .font(.footnote)
                    .accessibilityIdentifier("player.sound")
            }
            if let voice = model.soundStatus.voice {
                Text(voice)
                    .font(.caption2)
                    .opacity(0.7)
                    .accessibilityIdentifier("player.voice")
            }
        }
    }

    @ViewBuilder
    private func controls(_ state: EngineState) -> some View {
        switch state.status {
        case .idle:
            Button {
                model.start()
            } label: {
                Text(model.isReady ? "Start" : "Getting ready")
                    .font(.title2.bold())
                    .frame(maxWidth: .infinity, minHeight: 64)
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
                    Label(state.status == .running ? "Pause" : "Resume",
                          systemImage: state.status == .running ? "pause.fill" : "play.fill")
                        .font(.title2.bold())
                        .frame(maxWidth: .infinity, minHeight: 64)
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
                Text("Done")
                    .font(.title2.bold())
                    .frame(maxWidth: .infinity, minHeight: 64)
            }
            .buttonStyle(.borderedProminent)
            .tint(.white.opacity(0.25))
            .accessibilityIdentifier("player.done")
        }
    }

    private func controlButton(_ title: String, systemImage: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .labelStyle(.iconOnly)
                .font(.title2)
                .frame(width: 64, height: 64)
        }
        .buttonStyle(.bordered)
        .tint(.white)
        .accessibilityLabel(title)
        .accessibilityIdentifier(id)
    }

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
                    .font(.headline)
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("Close")
            .accessibilityIdentifier("player.close")
            .padding(.trailing, 8)
        }
    }
}
