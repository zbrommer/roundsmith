import Foundation

/// What a step is for. The raw value is the JSON form.
public enum StepKind: String, Codable, Sendable, Hashable, CaseIterable {
    case warmUp
    case work
    case rest
    case coolDown

    /// The name a step of this kind gets when its own name is blank.
    public var defaultName: String {
        switch self {
        case .warmUp: return "Warm-up"
        case .work: return "Work"
        case .rest: return "Rest"
        case .coolDown: return "Cool-down"
        }
    }
}

/// One timed step: a name, a duration in whole seconds, a kind and an optional short tip.
public struct WorkoutStep: Codable, Sendable, Hashable {
    public var name: String
    public var seconds: Int
    public var kind: StepKind
    public var tip: String?

    public init(name: String, seconds: Int, kind: StepKind, tip: String? = nil) {
        self.name = name
        self.seconds = seconds
        self.kind = kind
        self.tip = tip
    }
}

/// N rounds of work then rest. There is no rest after the final round.
///
/// `exercises` names the work step of each round: round 1 uses the first name, round 2 the second, and the
/// list wraps when there are more rounds than names. One name means the same exercise every round.
/// `restSeconds` of 0 means no rest between rounds.
public struct RepeatBlock: Codable, Sendable, Hashable {
    public var rounds: Int
    public var workSeconds: Int
    public var restSeconds: Int
    public var exercises: [String]

    public init(rounds: Int, workSeconds: Int, restSeconds: Int, exercises: [String]) {
        self.rounds = rounds
        self.workSeconds = workSeconds
        self.restSeconds = restSeconds
        self.exercises = exercises
    }
}

/// A block of a workout: a single step or a repeat block.
///
/// JSON form: the block's own fields plus `"type"`, which is `"step"` or `"repeat"`.
public enum WorkoutBlock: Codable, Sendable, Hashable {
    case step(WorkoutStep)
    case repeating(RepeatBlock)

    private enum CodingKeys: String, CodingKey {
        case type
    }

    private static let stepType = "step"
    private static let repeatType = "repeat"

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let type = try container.decode(String.self, forKey: .type)
        switch type {
        case Self.stepType:
            self = .step(try WorkoutStep(from: decoder))
        case Self.repeatType:
            self = .repeating(try RepeatBlock(from: decoder))
        default:
            throw DecodingError.dataCorruptedError(
                forKey: .type,
                in: container,
                debugDescription: "Unknown block type \"\(type)\""
            )
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .step(let step):
            try container.encode(Self.stepType, forKey: .type)
            try step.encode(to: encoder)
        case .repeating(let block):
            try container.encode(Self.repeatType, forKey: .type)
            try block.encode(to: encoder)
        }
    }
}

/// A workout: a name and an ordered list of blocks.
///
/// JSON form: `{"version": 1, "name": "...", "blocks": [...]}`. A missing `version` reads as 1; a version
/// above `WorkoutModel.modelVersion` (or below 1) is a decoding error.
public struct Workout: Codable, Sendable, Hashable {
    public var name: String
    public var blocks: [WorkoutBlock]

    public init(name: String, blocks: [WorkoutBlock]) {
        self.name = name
        self.blocks = blocks
    }

    private enum CodingKeys: String, CodingKey {
        case version
        case name
        case blocks
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let version = try container.decodeIfPresent(Int.self, forKey: .version) ?? 1
        guard version >= 1, version <= WorkoutModel.modelVersion else {
            throw DecodingError.dataCorruptedError(
                forKey: .version,
                in: container,
                debugDescription: "Workout version \(version) is not supported (this build reads up to \(WorkoutModel.modelVersion))"
            )
        }
        self.name = try container.decode(String.self, forKey: .name)
        self.blocks = try container.decode([WorkoutBlock].self, forKey: .blocks)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(WorkoutModel.modelVersion, forKey: .version)
        try container.encode(name, forKey: .name)
        try container.encode(blocks, forKey: .blocks)
    }
}
