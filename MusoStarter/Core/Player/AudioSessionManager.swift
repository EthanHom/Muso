import Foundation
import AVFAudio

enum AudioSessionManager {
    @MainActor
    static func configureForPlayback(mixWithOthers: Bool? = nil) {
        let shouldMix = mixWithOthers ?? AudioPreferencesStore.shared.mixWithOtherAudio
        do {
            let session = AVAudioSession.sharedInstance()
            // .playback supports AirPlay and Bluetooth A2DP automatically; .allowAirPlay is only valid for .playAndRecord and causes OSStatus -50 here.
            var options: AVAudioSession.CategoryOptions = []
            if shouldMix {
                options.insert(.mixWithOthers)
            }
            try session.setCategory(.playback, mode: .default, options: options)
            try session.setActive(true)
        } catch {
            #if DEBUG
            print("Audio session configuration failed:", error.localizedDescription)
            #endif
        }
    }

    static func deactivateAfterPlayback() {
        do {
            try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        } catch {
            #if DEBUG
            print("Audio session deactivation failed:", error.localizedDescription)
            #endif
        }
    }
}
