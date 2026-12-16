import SwiftUI
import WorkoutCore

/// One open player. Made when a workout is tapped, so its view model is made once, not on every redraw.
struct PlayerSession: Identifiable {
    let id = UUID()
    let model: PlayerViewModel
}

/// The entry screen for now: the starter workouts, straight from `WorkoutCore`. Nothing is saved yet.
struct TemplateListView: View {
    let services: AppServices

    @State private var session: PlayerSession?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(Array(StarterTemplates.all.enumerated()), id: \.offset) { _, workout in
                        Button {
                            session = PlayerSession(model: PlayerViewModel(
                                workout: workout,
                                audio: services.audio,
                                haptics: services.haptics,
                                screen: services.screen
                            ))
                        } label: {
                            HStack {
                                Text(workout.name)
                                Spacer()
                                Text(TimeText.clock(workout.totalSeconds))
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .accessibilityIdentifier("template.\(workout.name)")
                    }
                } header: {
                    Text("Starter workouts")
                } footer: {
                    Text(AppInfo.modelLine(version: String(describing: WorkoutModel.modelVersion)))
                        .accessibilityIdentifier("modelLine")
                }
            }
            .navigationTitle(AppInfo.name)
        }
        .fullScreenCover(item: $session) { session in
            PlayerView(model: session.model)
        }
    }
}
