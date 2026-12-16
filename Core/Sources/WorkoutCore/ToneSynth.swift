import Foundation

/// The beeps and the finish sound, as mono samples from -1 to 1. Nothing is bundled: every sound the app
/// makes besides speech is computed here.
public enum ToneSynth {
    /// A sine tone that fades in and out, so it starts and ends at 0 and does not click.
    public static func tone(
        frequency: Double,
        seconds: Double,
        sampleRate: Double,
        amplitude: Float = 0.6,
        fadeSeconds: Double = 0.005
    ) -> [Float] {
        let count = max(Int((seconds * sampleRate).rounded()), 0)
        guard count > 1, sampleRate > 0 else { return [Float](repeating: 0, count: count) }
        let fade = max(Int((fadeSeconds * sampleRate).rounded()), 1)
        var samples = [Float](repeating: 0, count: count)
        for index in 0..<count {
            let edge = min(index, count - 1 - index)
            let gain = min(Float(edge) / Float(fade), 1)
            let phase = 2 * Double.pi * frequency * Double(index) / sampleRate
            samples[index] = Float(sin(phase)) * amplitude * gain
        }
        return samples
    }

    public static func silence(seconds: Double, sampleRate: Double) -> [Float] {
        [Float](repeating: 0, count: max(Int((seconds * sampleRate).rounded()), 0))
    }

    /// The samples of a beep or the finish sound. Nil for speech, which the synthesizer renders.
    public static func samples(for sound: CueSound, sampleRate: Double) -> [Float]? {
        switch sound {
        case .speech:
            return nil
        case .countdownBeep(let secondsLeft):
            return tone(frequency: 880, seconds: secondsLeft <= 1 ? 0.2 : 0.12, sampleRate: sampleRate)
        case .stepBeep:
            return tone(frequency: 660, seconds: 0.1, sampleRate: sampleRate)
                + tone(frequency: 990, seconds: 0.14, sampleRate: sampleRate)
        case .finishTones:
            return tone(frequency: 660, seconds: 0.2, sampleRate: sampleRate)
                + tone(frequency: 880, seconds: 0.2, sampleRate: sampleRate)
                + tone(frequency: 1320, seconds: 0.3, sampleRate: sampleRate)
        }
    }

    /// `samples` cut to at most `seconds`, with the last `fadeSeconds` faded to 0. Samples that already fit
    /// come back unchanged.
    public static func cut(_ samples: [Float], toSeconds seconds: Double, sampleRate: Double, fadeSeconds: Double = 0.03) -> [Float] {
        let limit = max(Int((seconds * sampleRate).rounded()), 0)
        guard samples.count > limit else { return samples }
        var cut = Array(samples.prefix(limit))
        let fade = min(max(Int((fadeSeconds * sampleRate).rounded()), 1), cut.count)
        for offset in 0..<fade {
            let index = cut.count - 1 - offset
            cut[index] *= Float(offset) / Float(fade)
        }
        return cut
    }
}
