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
            Form {
                Section {
                    Toggle("Voice", isOn: $model.voice)
                        .accessibilityIdentifier("settings.voice")
                    Toggle("Beeps", isOn: $model.beeps)
                        .accessibilityIdentifier("settings.beeps")
                } header: {
                    Text("Sound")
                } footer: {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(model.soundNote)
                            .accessibilityIdentifier("settings.soundNote")
                        Text(SettingsViewModel.appliesNote)
                            .accessibilityIdentifier("settings.appliesNote")
                    }
                }
                Section {
                    Toggle("Haptics", isOn: $model.hapticsOn)
                        .accessibilityIdentifier("settings.haptics")
                } header: {
                    Text("Taps")
                } footer: {
                    Text(SettingsViewModel.hapticsNote)
                }
                Section {
                    if model.chosenVoiceMissing {
                        voiceRow(title: SettingsViewModel.missingVoiceTitle, detail: SettingsViewModel.missingVoiceNote,
                                 selected: true, id: "settings.voice.missing") {}
                    }
                    if let unlisted = model.chosenVoiceUnlisted {
                        voiceRow(title: unlisted.name, detail: "\(unlisted.detail) · \(SettingsViewModel.unlistedVoiceNote)",
                                 selected: true, id: "settings.voice.chosen") {}
                    }
                    voiceRow(title: SettingsViewModel.automaticTitle, detail: SettingsViewModel.automaticNote,
                             selected: model.chosenVoice == nil, id: "settings.voice.automatic") {
                        model.chooseVoice(nil)
                    }
                    Button {
                        model.playSample()
                    } label: {
                        Label("Play sample", systemImage: "play.circle")
                    }
                    .accessibilityIdentifier("settings.playSample")
                } header: {
                    Text("Voice")
                } footer: {
                    Text(model.voice ? SettingsViewModel.moreVoicesNote : "Switch Voice on to choose a voice.")
                }
                .disabled(!model.voice)
                ForEach(model.sections) { section in
                    Section(section.title) {
                        ForEach(section.voices) { option in
                            voiceRow(title: option.name, detail: option.detail,
                                     selected: model.chosenVoice == option.id, id: "settings.voice.\(option.id)") {
                                model.chooseVoice(option.id)
                            }
                        }
                    }
                    .disabled(!model.voice)
                }
            }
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

    /// One voice to choose: its name, a line about it, and a checkmark on the chosen one.
    private func voiceRow(title: String, detail: String, selected: Bool, id: String, choose: @escaping () -> Void) -> some View {
        Button(action: choose) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .foregroundStyle(Color.primary)
                    Text(detail)
                        .font(.subheadline)
                        .foregroundStyle(Color.secondary)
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
        .accessibilityIdentifier(id)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
