import Foundation
import Testing
import WorkoutCore

struct PlanOutlineTests {
    private func lines(_ workout: Workout) -> [String] {
        workout.expanded().outline.map { "\($0.kind.rawValue) | \($0.title) | \($0.detail ?? "-") | \($0.seconds)" }
    }

    @Test func aStarterWeekIsThreeLines() throws {
        let week = try #require(StarterTemplates.week(1))
        #expect(lines(week) == [
            "warmUp | Warm-up | 5 steps | 330",
            "work | 6 rounds | 30 s work, 90 s rest | 630",
            "coolDown | Cool-down | 5 steps | 330",
        ])
        #expect(week.expanded().outline.reduce(0) { $0 + $1.seconds } == week.totalSeconds)
    }

    @Test func aSingleStepIsCalledByItsName() {
        #expect(lines(StarterTemplates.easyDay)[1] == "work | Easy walk | Work | 1200")
        let unnamed = Workout(name: "A", blocks: [.step(WorkoutStep(name: " ", seconds: 10, kind: .warmUp))])
        #expect(lines(unnamed) == ["warmUp | Warm-up | - | 10"])
    }

    @Test func repeatBlocksStayApartAndSayWhenThereIsNoRest() {
        let workout = Workout(name: "A", blocks: [
            .repeating(RepeatBlock(rounds: 2, workSeconds: 135, restSeconds: 0, exercises: ["Squat"])),
            .repeating(RepeatBlock(rounds: 1, workSeconds: 120, restSeconds: 30, exercises: ["Lunge"])),
            .step(WorkoutStep(name: "Plank", seconds: 45, kind: .work)),
        ])
        #expect(lines(workout) == [
            "work | 2 rounds | 2:15 work | 270",
            "work | 1 round | 2 min work | 120",
            "work | Plank | Work | 45",
        ])
    }

    @Test func aWorkoutWithNothingInItHasNoLines() {
        #expect(Workout(name: "A", blocks: []).expanded().outline.isEmpty)
    }
}

struct StripLayoutTests {
    @Test func segmentsAreToScaleAndFillTheWidth() throws {
        let segments = StripLayout.segments(lengths: [10, 30, 60], width: 104, gap: 2)
        #expect(segments.map(\.width) == [10, 30, 60])
        #expect(segments.map(\.x) == [0, 12, 44])
        let last = try #require(segments.last)
        #expect(last.x + last.width == 104)
    }

    @Test func manySegmentsKeepHalfTheWidthForThemselves() throws {
        let segments = StripLayout.segments(lengths: Array(repeating: 1, count: 1000), width: 100, gap: 2)
        #expect(segments.count == 1000)
        #expect(segments.reduce(0) { $0 + $1.width } >= 50)
        let last = try #require(segments.last)
        #expect(abs(last.x + last.width - 100) < 0.000_1)
    }

    @Test func nothingToShowGivesNoSegments() {
        #expect(StripLayout.segments(lengths: [], width: 100, gap: 2).isEmpty)
        #expect(StripLayout.segments(lengths: [0, 0], width: 100, gap: 2).isEmpty)
        #expect(StripLayout.segments(lengths: [5], width: 0, gap: 2).isEmpty)
    }
}
