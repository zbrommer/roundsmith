import AVFoundation
import Testing
@testable import Roundsmith

/// A synthesizer that counts the stops it is asked for, and stops as the real one does.
final class WatchedSynthesizer: AVSpeechSynthesizer {
    private(set) var stops = 0

    override func stopSpeaking(at boundary: AVSpeechBoundary) -> Bool {
        stops += 1
        return super.stopSpeaking(at: boundary)
    }
}

@MainActor
struct VoicePreviewTests {
    /// Just after Play the synthesizer does not yet say it is speaking. A stop then (a second Play, or Done)
    /// must still reach it, or the sample is queued twice or goes on with Settings closed.
    @Test func stopAlwaysReachesTheSynthesizer() {
        let synthesizer = WatchedSynthesizer()
        let preview = VoicePreview(synthesizer: synthesizer)
        preview.stop()
        #expect(synthesizer.stops == 1)
        preview.stop()
        #expect(synthesizer.stops == 2)
    }
}
