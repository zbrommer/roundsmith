import Foundation

extension Array {
    /// The array with the elements at `offsets` moved, in their order, to sit before the element that is
    /// at `toOffset` now (`count` means the end). The same result as SwiftUI's `move(fromOffsets:toOffset:)`.
    /// Offsets outside the array are ignored; `toOffset` is brought into 0...count.
    public func moving(fromOffsets offsets: IndexSet, toOffset: Int) -> [Element] {
        let valid = offsets.filter { $0 >= 0 && $0 < count }
        guard !valid.isEmpty else { return self }
        let target = Swift.min(Swift.max(toOffset, 0), count)
        let moved = valid.map { self[$0] }
        let picked = Set(valid)
        var result: [Element] = []
        result.reserveCapacity(count)
        for index in 0...count {
            if index == target {
                result.append(contentsOf: moved)
            }
            if index < count, !picked.contains(index) {
                result.append(self[index])
            }
        }
        return result
    }

    /// The array with the element at `index` one place earlier. Unchanged for the first element or an
    /// index outside the array.
    public func movingUp(_ index: Int) -> [Element] {
        guard index > 0, index < count else { return self }
        return moving(fromOffsets: IndexSet(integer: index), toOffset: index - 1)
    }

    /// The array with the element at `index` one place later. Unchanged for the last element or an index
    /// outside the array.
    public func movingDown(_ index: Int) -> [Element] {
        guard index >= 0, index < count - 1 else { return self }
        return moving(fromOffsets: IndexSet(integer: index), toOffset: index + 2)
    }
}

extension Workout {
    /// The name a copy of a workout called `name` gets: "Week 1 copy", then "Week 1 copy 2", "Week 1 copy 3",
    /// the first that is not in `existing`. Names are compared trimmed.
    public static func copyName(of name: String, among existing: [String]) -> String {
        let taken = Set(existing.map { $0.trimmedName })
        let base = "\(name.trimmedName) copy"
        if !taken.contains(base) {
            return base
        }
        var number = 2
        while taken.contains("\(base) \(number)") {
            number += 1
        }
        return "\(base) \(number)"
    }

    /// How many timed steps the workout has when it runs.
    public var stepCount: Int {
        expanded().steps.count
    }
}
