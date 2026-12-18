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

/// The app's one audio layer, haptics, screen switch and settings. The audio layer is made the first
/// time a player opens, and the voice list and the sample the first time Settings opens: nothing that
/// speaks or plays is touched at launch.
@MainActor
final class AppServices {
    private(set) lazy var audio: any CuePlaying = Self.makeAudio()
    private(set) lazy var voices: any VoiceListing = VoiceCatalog()
    private(set) lazy var preview: any VoicePreviewing = Self.makePreview()
    let haptics: any HapticPlaying = SystemHaptics()
    let screen: any ScreenAwakeControlling = SystemScreenAwake()
    /// Kept in the app's own preferences, so a setting lasts after the app is closed.
    let settings: any SettingsStoring = AppServices.makeSettings()

    /// `SettingsStore` always in a Release build. A Debug build started by a UI test with a store in
    /// memory gets settings in memory too, so no test reads what another wrote to the Simulator.
    static func makeSettings(arguments: [String] = ProcessInfo.processInfo.arguments) -> any SettingsStoring {
        #if DEBUG
        if arguments.contains(StoreFactory.memoryStoreArgument) || arguments.contains(StoreFactory.emptyStoreArgument) {
            return MemorySettingsStore()
        }
        #endif
        return SettingsStore()
    }

    private static func makePreview() -> any VoicePreviewing {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains(SilentCueAudio.launchArgument) {
            return SilentVoicePreview()
        }
        #endif
        return VoicePreview()
    }

    private static func makeAudio() -> any CuePlaying {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains(SilentCueAudio.launchArgument) {
            return SilentCueAudio()
        }
        #endif
        return CueAudioEngine()
    }
}
