/// Constants of the workout model. See `docs/architecture.md`.
public enum WorkoutModel {
    /// Version of the workout model's saved JSON form. A file with a higher version is refused.
    public static let modelVersion = 1

    /// Longest single step or work interval, in seconds (24 hours). Longer values are reported by
    /// validation and shortened to this by expansion.
    public static let maxStepSeconds = 86_400

    /// Most rounds one repeat block may have. More are reported by validation and cut to this by expansion.
    public static let maxRounds = 999
}
