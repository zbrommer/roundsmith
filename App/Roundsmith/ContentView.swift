import SwiftUI
import WorkoutCore

/// Placeholder screen: the app name and the workout model version read from `WorkoutCore` (`WorkoutModel.modelVersion`).
struct ContentView: View {
    var body: some View {
        VStack(spacing: 12) {
            Text(AppInfo.name)
                .font(.largeTitle.bold())
                .accessibilityIdentifier("appName")
            Text(AppInfo.modelLine(version: String(describing: WorkoutModel.modelVersion)))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("modelLine")
        }
        .padding()
    }
}

#Preview {
    ContentView()
}
