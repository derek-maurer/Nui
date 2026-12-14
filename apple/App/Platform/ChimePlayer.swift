import Foundation

#if canImport(UIKit)
import AudioToolbox
#elseif canImport(AppKit)
import AppKit
#endif

/// Plays the one bundled response-complete chime.
///
/// iOS uses System Sound Services so the cue mixes with other audio and honors
/// the Ring/Silent switch; macOS plays the same CAF through `NSSound`. The
/// asset is the same 0.16 s cue used by the React Native/Electron clients.
@MainActor
enum ChimePlayer {
    #if canImport(UIKit)
    private static var soundID: SystemSoundID = 0
    private static var prepared = false
    #elseif canImport(AppKit)
    private static var sound: NSSound?
    #endif

    static func playResponseComplete() {
        #if canImport(UIKit)
        if !prepared {
            guard let url = Bundle.main.url(
                forResource: "chime",
                withExtension: "caf"
            ) else { return }
            AudioServicesCreateSystemSoundID(url as CFURL, &soundID)
            prepared = true
        }
        guard soundID != 0 else { return }
        AudioServicesPlaySystemSound(soundID)
        #elseif canImport(AppKit)
        if sound == nil {
            guard let url = Bundle.main.url(
                forResource: "chime",
                withExtension: "caf"
            ) else { return }
            let loaded = NSSound(contentsOf: url, byReference: true)
            loaded?.volume = 0.5
            sound = loaded
        }
        sound?.stop()
        sound?.play()
        #endif
    }
}
