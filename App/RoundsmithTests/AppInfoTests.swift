import Testing
@testable import Roundsmith

// The app target is main-actor isolated by default, so its tests are too.
@MainActor
struct AppInfoTests {
    @Test func nameIsTheNameUnderTheIcon() {
        #expect(AppInfo.name == "Roundsmith")
    }

    @Test func modelLineShowsTheVersionItIsGiven() {
        #expect(AppInfo.modelLine(version: "7") == "Workout model v7")
    }
}
