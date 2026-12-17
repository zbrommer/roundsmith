import Foundation
import Testing

// THROWAWAY, reverted in the next commit: proves the second attempt of the Mac job on real data.
// Fails the first time it runs on a runner and passes after that.
enum ThrowawayMarker {
    /// True when an earlier run on this runner left the marker. Otherwise leaves it and says where.
    static func wasLeft(_ name: String) -> (found: Bool, written: [String]) {
        let home = ProcessInfo.processInfo.environment["SIMULATOR_HOST_HOME"]
        let folders = [home, "/tmp", NSTemporaryDirectory()].compactMap { $0 }
        let paths = folders.map { ($0 as NSString).appendingPathComponent("roundsmith-throwaway-\(name)") }
        if paths.contains(where: { FileManager.default.fileExists(atPath: $0) }) {
            return (true, [])
        }
        return (false, paths.filter { FileManager.default.createFile(atPath: $0, contents: Data()) })
    }
}

struct ThrowawayRepeatTests {
    @Test func failsOnItsFirstRunOnly() {
        let marker = ThrowawayMarker.wasLeft("unit")
        #expect(marker.found, "throwaway: fails on purpose on the first attempt; marker written to \(marker.written)")
    }
}
