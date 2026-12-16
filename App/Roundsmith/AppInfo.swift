/// Text the placeholder screen shows. Kept apart from the view so a unit test reaches it.
enum AppInfo {
    /// The name under the icon.
    static let name = "Roundsmith"

    /// The line that proves the app links the `WorkoutCore` package.
    static func modelLine(version: String) -> String {
        "Workout model v\(version)"
    }
}
