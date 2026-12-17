import Foundation

/// The exercises of a form: one row per exercise, each with an identity of its own, so the rows can be
/// dragged into another order and deleted while one of them is being typed into.
///
/// There is always at least one row; an empty row is a place to type and is left out of `names`.
public struct ExerciseList: Sendable, Hashable {
    public struct Row: Sendable, Hashable, Identifiable {
        public let id: UUID
        public var name: String

        public init(id: UUID = UUID(), name: String) {
            self.id = id
            self.name = name
        }
    }

    /// What the form does after `breakLines(in:)`.
    public enum AfterBreak: Sendable, Hashable {
        /// The keyboard stays where it is.
        case stay
        /// The keyboard goes to this row.
        case focus(UUID)
        /// Return on the empty last row: the keyboard closes.
        case closeKeyboard
    }

    public private(set) var rows: [Row]

    /// One row per name (trimmed, empty names left out), or one empty row when there is none.
    public init(_ names: [String] = []) {
        let kept = names.map { $0.trimmedName }.filter { !$0.isEmpty }
        rows = kept.isEmpty ? [Row(name: "")] : kept.map { Row(name: $0) }
    }

    /// The exercise names in order: trimmed, empty rows left out. A row that holds several lines (a
    /// paste that has not been broken up yet) counts as one name per line.
    public var names: [String] {
        rows.flatMap { Self.lines(of: $0.name) }
    }

    public func index(of id: UUID) -> Int? {
        rows.firstIndex { $0.id == id }
    }

    /// The text of the row with this id, or an empty text for an unknown id.
    public func name(of id: UUID) -> String {
        index(of: id).map { rows[$0].name } ?? ""
    }

    /// Stores what was typed into a row, as typed. Nothing happens for an unknown id.
    public mutating func setName(_ name: String, for id: UUID) {
        guard let index = index(of: id) else { return }
        rows[index].name = name
    }

    /// The row "Add exercise" gives the keyboard to: the last row while it is empty, otherwise a new
    /// empty row at the end.
    @discardableResult
    public mutating func add() -> UUID {
        if let last = rows.last, last.name.trimmedName.isEmpty {
            return last.id
        }
        let row = Row(name: "")
        rows.append(row)
        return row.id
    }

    /// True when the row's delete button does something: there is another row, or this one holds text.
    public func canDelete(_ id: UUID) -> Bool {
        guard let index = index(of: id) else { return false }
        return rows.count > 1 || !rows[index].name.isEmpty
    }

    /// Takes the row out. The last remaining row is emptied instead, so there is always one to type in.
    public mutating func delete(_ id: UUID) {
        rows.removeAll { $0.id == id }
        keepOneRow()
    }

    /// Takes the rows at these places out. Places outside the list are ignored.
    public mutating func delete(atOffsets offsets: IndexSet) {
        rows = rows.enumerated().filter { !offsets.contains($0.offset) }.map(\.element)
        keepOneRow()
    }

    /// The same result as SwiftUI's `move(fromOffsets:toOffset:)`.
    public mutating func move(fromOffsets offsets: IndexSet, toOffset: Int) {
        rows = rows.moving(fromOffsets: offsets, toOffset: toOffset)
    }

    /// Call when a row's text may hold a line break: Return was pressed in it, or several lines were
    /// pasted into it.
    ///
    /// - No line break: nothing changes.
    /// - Return (at most one line has text): the row keeps that line. On the empty last row the keyboard
    ///   closes; otherwise it goes to the row below, which is a new empty row unless the row below is
    ///   already empty.
    /// - Several lines with text (a paste): the row keeps the first and each further line becomes a row
    ///   of its own directly below, in order. Empty lines are left out. The keyboard stays where it is:
    ///   the last new row may be far below what is on screen.
    public mutating func breakLines(in id: UUID) -> AfterBreak {
        guard let index = index(of: id) else { return .stay }
        let typed = rows[index].name
        guard typed.contains(where: \.isNewline) else { return .stay }
        let lines = Self.lines(of: typed)

        if lines.count > 1 {
            rows[index].name = lines[0]
            rows.insert(contentsOf: lines.dropFirst().map { Row(name: $0) }, at: index + 1)
            return .stay
        }

        let line = lines.first ?? ""
        rows[index].name = line
        let isLast = index == rows.count - 1
        if isLast {
            if line.isEmpty {
                return .closeKeyboard
            }
            let row = Row(name: "")
            rows.append(row)
            return .focus(row.id)
        }
        let below = rows[index + 1]
        if line.isEmpty || below.name.trimmedName.isEmpty {
            return .focus(below.id)
        }
        let row = Row(name: "")
        rows.insert(row, at: index + 1)
        return .focus(row.id)
    }

    private mutating func keepOneRow() {
        if rows.isEmpty {
            rows = [Row(name: "")]
        }
    }

    /// The lines of a text that hold something, trimmed.
    private static func lines(of text: String) -> [String] {
        text.split(whereSeparator: \.isNewline).map { String($0).trimmedName }.filter { !$0.isEmpty }
    }
}
