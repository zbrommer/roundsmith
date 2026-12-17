import XCTest

// THROWAWAY, reverted in the next commit: proves the second attempt of the Mac job on real data.
// Fails the first time it runs on a runner and passes after that. It does not launch the app.
final class ThrowawayRepeatUITests: XCTestCase {
    func testFailsOnItsFirstRunOnly() {
        let home = ProcessInfo.processInfo.environment["SIMULATOR_HOST_HOME"]
        let folders = [home, "/tmp", NSTemporaryDirectory()].compactMap { $0 }
        let paths = folders.map { ($0 as NSString).appendingPathComponent("roundsmith-throwaway-ui") }
        if paths.contains(where: { FileManager.default.fileExists(atPath: $0) }) {
            return
        }
        let written = paths.filter { FileManager.default.createFile(atPath: $0, contents: Data()) }
        XCTFail("throwaway: fails on purpose on the first attempt; marker written to \(written)")
    }
}
