import Foundation

/// The saved bytes of a workout: the JSON form in `Model.swift`, written the same way every time.
public enum WorkoutJSON {
    /// The workout as JSON with sorted keys, so the same workout always gives the same bytes.
    public static func data(for workout: Workout) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(workout)
    }

    /// The workout in `data`. Throws what `Workout.init(from:)` throws: a newer version, an unknown block
    /// type, or bytes that are not the JSON form.
    public static func workout(from data: Data) throws -> Workout {
        try JSONDecoder().decode(Workout.self, from: data)
    }

    /// The `version` the bytes carry, read without reading the rest: 1 when the field is missing, nil when
    /// the bytes are not a JSON object or the field is not a whole number.
    public static func version(in data: Data) -> Int? {
        struct Header: Decodable {
            let version: Int?
        }
        guard let header = try? JSONDecoder().decode(Header.self, from: data) else { return nil }
        return header.version ?? 1
    }
}
