import AVFoundation
import Foundation

/// DJI Fly declares the `audio` background mode (plus external-accessory / bluetooth-central) so
/// it keeps running with the screen locked. Same idea here: a silent, mix-with-others audio loop
/// keeps the process alive while the RTMP / WebRTC streaming and the goggles link are running.
final class KeepAlive {
    static let shared = KeepAlive()
    private var player: AVAudioPlayer?

    func start() {
        guard player == nil else { return }
        do {
            let s = AVAudioSession.sharedInstance()
            try s.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try s.setActive(true)
            let p = try AVAudioPlayer(data: Self.silence())
            p.numberOfLoops = -1
            p.volume = 0
            p.prepareToPlay()
            p.play()
            player = p
            GvLog.log("keepalive: silent audio running")
        } catch {
            GvLog.log("keepalive: failed \(error)")
        }
    }

    /// 1 s of 8 kHz mono 16-bit PCM silence as a WAV file.
    private static func silence() -> Data {
        let rate = 8000, samples = rate, dataLen = samples * 2
        var d = Data()
        func u32(_ v: Int) { var x = UInt32(v).littleEndian; d.append(Data(bytes: &x, count: 4)) }
        func u16(_ v: Int) { var x = UInt16(v).littleEndian; d.append(Data(bytes: &x, count: 2)) }
        d.append("RIFF".data(using: .ascii)!); u32(36 + dataLen)
        d.append("WAVEfmt ".data(using: .ascii)!); u32(16); u16(1); u16(1); u32(rate); u32(rate * 2); u16(2); u16(16)
        d.append("data".data(using: .ascii)!); u32(dataLen)
        d.append(Data(count: dataLen))
        return d
    }
}
