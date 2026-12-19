import Foundation

/// Diagnostic (v0.1.16): writes the first bytes of every goggles USB session into Documents (visible in the
/// Files app and, with UIFileSharingEnabled, in Finder / iTunes file sharing):
///
///   GoggleViewR-raw-<time>.bin    everything that came in on the logiclink pipe, untouched
///   GoggleViewR-video-<time>.h264 what StreamDemux hands to the decoder (should play in VLC / ffplay)
///
/// If the .h264 file is already garbled when played on a PC, the corruption is in the byte stream
/// (USB link / demux). If it plays cleanly, the bug is in the phone's decode path.
final class RawCapture {
    static let shared = RawCapture()
    static let rawLimit = 8_000_000
    static let videoLimit = 6_000_000
    private static let keepSessions = 3

    private let q = DispatchQueue(label: "gvr.rawcap")
    private var rawH: FileHandle?
    private var vidH: FileHandle?
    private var rawLeft = 0
    private var vidLeft = 0

    func begin() {
        q.async { [self] in
            closeFiles()
            guard let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
            prune(dir)
            let f = DateFormatter(); f.dateFormat = "yyyyMMdd-HHmmss"
            let stamp = f.string(from: Date())
            rawH = create(dir.appendingPathComponent("GoggleViewR-raw-\(stamp).bin"))
            vidH = create(dir.appendingPathComponent("GoggleViewR-video-\(stamp).h264"))
            rawLeft = Self.rawLimit
            vidLeft = Self.videoLimit
        }
    }

    func end() {
        q.async { [self] in closeFiles() }
    }

    func raw(_ bytes: [UInt8]) {
        q.async { [self] in
            guard let h = rawH, rawLeft > 0 else { return }
            let part = bytes.prefix(rawLeft)
            try? h.write(contentsOf: Data(part))
            rawLeft -= part.count
            if rawLeft <= 0 { try? h.close(); rawH = nil }
        }
    }

    func video(_ data: Data) {
        q.async { [self] in
            guard let h = vidH, vidLeft > 0 else { return }
            let part = data.prefix(vidLeft)
            try? h.write(contentsOf: part)
            vidLeft -= part.count
            if vidLeft <= 0 { try? h.close(); vidH = nil }
        }
    }

    private func closeFiles() {
        try? rawH?.close(); rawH = nil
        try? vidH?.close(); vidH = nil
    }

    private func create(_ url: URL) -> FileHandle? {
        guard FileManager.default.createFile(atPath: url.path, contents: nil) else { return nil }
        return try? FileHandle(forWritingTo: url)
    }

    /// Keep only the newest few capture files so repeated reconnects do not fill the phone.
    private func prune(_ dir: URL) {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        for prefix in ["GoggleViewR-raw-", "GoggleViewR-video-"] {
            let mine = names.filter { $0.hasPrefix(prefix) }.sorted()
            if mine.count >= Self.keepSessions {
                for n in mine.prefix(mine.count - Self.keepSessions + 1) {
                    try? FileManager.default.removeItem(at: dir.appendingPathComponent(n))
                }
            }
        }
    }
}
