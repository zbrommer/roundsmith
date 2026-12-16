import UIKit

/// The taps the player gives.
nonisolated enum WorkoutHaptic: Sendable, Equatable {
    /// One of the last three seconds of a step.
    case tick
    /// A step began.
    case stepStart
    /// The workout ended.
    case finish
}

@MainActor
protocol HapticPlaying: AnyObject {
    func play(_ haptic: WorkoutHaptic)
}

/// Keeps the screen from dimming and locking while a workout runs.
@MainActor
protocol ScreenAwakeControlling: AnyObject {
    func setAwake(_ on: Bool)
}

@MainActor
final class SystemHaptics: HapticPlaying {
    private let light = UIImpactFeedbackGenerator(style: .light)
    private let heavy = UIImpactFeedbackGenerator(style: .heavy)
    private let notice = UINotificationFeedbackGenerator()

    func play(_ haptic: WorkoutHaptic) {
        switch haptic {
        case .tick:
            light.impactOccurred()
        case .stepStart:
            heavy.impactOccurred()
        case .finish:
            notice.notificationOccurred(.success)
        }
    }
}

@MainActor
final class SystemScreenAwake: ScreenAwakeControlling {
    func setAwake(_ on: Bool) {
        UIApplication.shared.isIdleTimerDisabled = on
    }
}

/// The app's one audio layer, haptics and screen switch, made the first time a player opens: nothing here
/// is touched at launch.
@MainActor
final class AppServices {
    private(set) lazy var audio: any CuePlaying = Self.makeAudio()
    let haptics: any HapticPlaying = SystemHaptics()
    let screen: any ScreenAwakeControlling = SystemScreenAwake()

    private static func makeAudio() -> any CuePlaying {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains(SilentCueAudio.launchArgument) {
            return SilentCueAudio()
        }
        #endif
        return CueAudioEngine()
    }
}
