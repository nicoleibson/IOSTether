import Foundation
import AVFoundation

/// Mantiene la app viva en segundo plano reproduciendo un bucle de audio
/// silencioso (requiere `UIBackgroundModes` = `audio` en Info.plist).
final class BackgroundKeepAlive {
    private var player: AVAudioPlayer?
    private(set) var isEnabled = false

    func enable() {
        guard !isEnabled else { return }
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)
            let player = try AVAudioPlayer(data: Self.silentWAV(seconds: 1))
            player.numberOfLoops = -1
            player.volume = 0
            player.prepareToPlay()
            player.play()
            self.player = player
            isEnabled = true
        } catch {
            isEnabled = false
        }
    }

    func disable() {
        guard isEnabled else { return }
        player?.stop()
        player = nil
        isEnabled = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private static func silentWAV(seconds: Int) -> Data {
        let sampleRate = 8000
        let sampleCount = sampleRate * seconds
        let dataSize = sampleCount * 2

        var data = Data()
        func appendLE32(_ value: UInt32) {
            var little = value.littleEndian
            withUnsafeBytes(of: &little) { data.append(contentsOf: $0) }
        }
        func appendLE16(_ value: UInt16) {
            var little = value.littleEndian
            withUnsafeBytes(of: &little) { data.append(contentsOf: $0) }
        }

        data.append(contentsOf: Array("RIFF".utf8))
        appendLE32(UInt32(36 + dataSize))
        data.append(contentsOf: Array("WAVE".utf8))
        data.append(contentsOf: Array("fmt ".utf8))
        appendLE32(16)
        appendLE16(1) // PCM
        appendLE16(1) // mono
        appendLE32(UInt32(sampleRate))
        appendLE32(UInt32(sampleRate * 2))
        appendLE16(2) // block align
        appendLE16(16) // bits per sample
        data.append(contentsOf: Array("data".utf8))
        appendLE32(UInt32(dataSize))
        data.append(Data(count: dataSize))
        return data
    }
}
