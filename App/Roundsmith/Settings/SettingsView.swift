import SwiftUI
import WorkoutCore

/// One open settings screen.
struct SettingsSession: Identifiable {
    let id = UUID()
    let model: SettingsViewModel
}

/// Settings, opened from the workout list: what a workout sounds and feels like.
struct SettingsView: View {
    @Bindable var model: SettingsViewModel

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        NavigationStack {
            List {
                PartHeading(title: "During a workout")
                    .plainRow(top: 10, bottom: 4)
                switchRow("Voice", "Says each step's name", isOn: $model.voice, id: "settings.voice")
                switchRow("Beeps", "Counts down the last three seconds", isOn: $model.beeps, id: "settings.beeps")
                switchRow("Haptics", "A tap with each cue, screen on only", isOn: $model.hapticsOn, id: "settings.haptics")
                VStack(alignment: .leading, spacing: 6) {
                    // With a switch off a workout sounds different from what the lines above say.
                    if !(model.voice && model.beeps) {
                        NoteText(text: model.soundNote)
                            .accessibilityIdentifier("settings.soundNote")
                    }
                    NoteText(text: SettingsViewModel.appliesNote)
                        .accessibilityIdentifier("settings.appliesNote")
                }
                .plainRow(top: 12)
                PartHeading(title: "Voice")
                    .plainRow(top: 18, bottom: 4)
                if !model.voice {
                    NoteText(text: "Switch Voice on to choose a voice.")
                        .plainRow()
                }
                Group {
                    Button {
                        model.playSample()
                    } label: {
                        WideLabel(title: "Play sample", systemImage: "play.fill")
                    }
                    .buttonStyle(BlockButtonStyle.quiet)
                    .accessibilityIdentifier("settings.playSample")
                    .plainRow()
                    if model.chosenVoiceMissing {
                        voiceRow(title: SettingsViewModel.missingVoiceTitle, detail: SettingsViewModel.missingVoiceNote,
                                 selected: true, id: "settings.voice.missing") {}
                    }
                    if let unlisted = model.chosenVoiceUnlisted {
                        voiceRow(title: unlisted.name, detail: "\(unlisted.detail). \(SettingsViewModel.unlistedVoiceNote)",
                                 selected: true, id: "settings.voice.chosen") {}
                    }
                    voiceRow(title: SettingsViewModel.automaticTitle, detail: SettingsViewModel.automaticNote,
                             selected: model.chosenVoice == nil, id: "settings.voice.automatic") {
                        model.chooseVoice(nil)
                    }
                    ForEach(model.sections) { section in
                        Text(section.title)
                            .font(.headline)
                            .accessibilityAddTraits(.isHeader)
                            .plainRow(top: 16, bottom: 2)
                        ForEach(section.voices) { option in
                            voiceRow(title: option.name, detail: option.detail,
                                     selected: model.chosenVoice == option.id, id: "settings.voice.\(option.id)") {
                                model.chooseVoice(option.id)
                            }
                        }
                    }
                }
                .disabled(!model.voice)
                NoteText(text: SettingsViewModel.moreVoicesNote)
                    .plainRow(top: 12, bottom: 24)
            }
            .plainList()
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        dismiss()
                    }
                    .accessibilityIdentifier("settings.done")
                }
            }
        }
        .onAppear {
            model.refreshVoices()
        }
        .onDisappear {
            model.stopSample()
        }
        // A sample stops as soon as the app is not in front (inactive counts: the app switcher, a call
        // banner). Coming back, the phone's voices are read again.
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                model.refreshVoices()
            } else {
                model.stopSample()
            }
        }
    }

    /// One switch: its name and what it does.
    private func switchRow(_ title: String, _ detail: String, isOn: Binding<Bool>, id: String) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.title3.weight(.semibold))
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(Theme.quiet.color)
            }
        }
        .tint(Theme.switchOn.color)
        .accessibilityIdentifier(id)
        .plainRow(top: 12, bottom: 12, line: true)
    }

    /// One voice to choose: its name, a line about it, and a checkmark on the chosen one.
    private func voiceRow(title: String, detail: String, selected: Bool, id: String, choose: @escaping () -> Void) -> some View {
        Button(action: choose) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(Theme.text.color)
                    Text(detail)
                        .font(.subheadline)
                        .foregroundStyle(Theme.quiet.color)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if selected {
                    Image(systemName: "checkmark")
                        .fontWeight(.semibold)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityIdentifier(id)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .plainRow(top: 12, bottom: 12, line: true)
    }
}
