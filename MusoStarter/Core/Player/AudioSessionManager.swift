import Foundation
import AVFAudio

enum AudioSessionManager {
    @MainActor
    static func configureForPlayback(mixWithOthers: Bool? = nil) {
        let shouldMix = mixWithOthers ?? AudioPreferencesStore.shared.mixWithOtherAudio
        do {
            let session = AVAudioSession.sharedInstance()
            var options: AVAudioSession.CategoryOptions = [.allowAirPlay]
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
