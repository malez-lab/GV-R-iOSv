import AVFoundation
import CoreMedia
import Foundation

/// Port of the APK's `GvRec` "clip on SAVE MAP" (APK 0.1.13, `GvRec.WINDOW_US` = 28 s).
///
///  * While the Map Overlay switch is on, the last 28 seconds of the goggles' H.264 pictures are kept
///    (APK: segment files on disk, here: the CMSampleBuffers the pipeline already builds, in memory, capped).
///  * SAVE MAP in the map cuts the newest 28 s (starting on a keyframe) into an MP4 named
///    `GoggleView_replay_yyyyMMdd_HHmmss.mp4` (the APK's name) in the app's Documents folder, which is
///    visible in the Files app (On My iPhone > GoggleViewR) because file sharing is enabled.
///    The APK exports to Downloads; iOS has no such folder for apps.
///  * DISCARD keeps the clip (`GvRec.keep`): pressing SAVE MAP again does not cut a second one (APK `onMap`:
///    kept clip is only exported, and a clip is exported once).
final class ClipRecorder {
    static let shared = ClipRecorder()
    static let windowSeconds = 28.0

    private struct Item {
        let sb: CMSampleBuffer
        let key: Bool
        let pts: Double
        let bytes: Int
    }

    private let q = DispatchQueue(label: "gvr.clip")
    private let lock = NSLock()
    private var _active = false
    private var ring = [Item]()
    private var ringBytes = 0
    private var sinceTrim = 0
    private var _clipURL: URL?
    private var _pinned = false
    private var _lastFeedAt = Date.distantPast
    private var kept = false

    /// The clip's URL (thread safe). Only set once the MP4 is complete.
    private var clipURL: URL? {
        get { lock.lock(); defer { lock.unlock() }; return _clipURL }
        set { lock.lock(); _clipURL = newValue; lock.unlock() }
    }

    /// APK `GvRec.has()`: a finished clip exists (the replay button needs this).
    var hasClip: Bool {
        guard let u = clipURL else { return false }
        return FileManager.default.fileExists(atPath: u.path)
    }

    /// The clip for the replay popup, nil if there is none.
    var currentURL: URL? { hasClip ? clipURL : nil }

    /// APK `GvMapBridge.live()` = `GvRec.live() && !pin`: pictures arrived in the last 3 s and the map is not pinned
    /// by SAVE MAP. The replay button is only shown while this is false (feed lost or map saved).
    var isLive: Bool {
        lock.lock(); defer { lock.unlock() }
        return !_pinned && Date().timeIntervalSince(_lastFeedAt) < 3.0
    }

    /// APK `GvRec.unpin()` (DISCARD / `GVMap.unpin`).
    func unpin() { lock.lock(); _pinned = false; lock.unlock() }

    private init() {
        // APK `purgeOnLaunch`: while a saved map exists its clip survives a restart. Pick the newest replay file again.
        guard !(UserDefaults.standard.string(forKey: "gvmap_saved") ?? "").isEmpty,
              let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first,
              let files = try? FileManager.default.contentsOfDirectory(at: docs, includingPropertiesForKeys: nil) else { return }
        _clipURL = files.filter { $0.lastPathComponent.hasPrefix("GoggleView_replay_") && $0.pathExtension == "mp4" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }.last
    }
    /// Memory cap for the ring. A very high bitrate can make the clip a little shorter than 28 s.
    private let maxBytes = 80_000_000

    /// Called on the main thread with a short text for the user (toast).
    var onMessage: ((String) -> Void)?

    /// Recording runs while the Map Overlay is on (APK: `map_on` or `rbl_on`; Replay Before Loss is not ported).
    var active: Bool {
        get { lock.lock(); defer { lock.unlock() }; return _active }
        set {
            lock.lock(); let was = _active; _active = newValue; lock.unlock()
            if was && !newValue {
                q.async { [self] in ring.removeAll(); ringBytes = 0; sinceTrim = 0 }
            }
        }
    }

    // MARK: feed (H264Pipeline, one call per picture)

    func feed(_ sb: CMSampleBuffer, key: Bool) {
        lock.lock(); _lastFeedAt = Date(); lock.unlock()
        guard active else { return }
        let pts = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sb))
        let n = CMSampleBufferGetTotalSampleSize(sb)
        q.async { [self] in
            ring.append(Item(sb: sb, key: key, pts: pts, bytes: n))
            ringBytes += n
            sinceTrim += 1
            if sinceTrim >= 30 || ringBytes > maxBytes { sinceTrim = 0; trim() }
        }
    }

    /// Keeps everything from the last keyframe that is older than the window (+2 s margin), and stays under the byte cap
    /// by dropping whole GOPs from the front. The ring always starts on a keyframe.
    private func trim() {
        guard let newest = ring.last?.pts, ring.count > 1 else { return }
        var cut = 0
        var i = ring.count - 1
        while i >= 1 {
            if ring[i].key && newest - ring[i].pts >= Self.windowSeconds + 2 { cut = i; break }
            i -= 1
        }
        var bytes = ringBytes
        for k in 0..<cut { bytes -= ring[k].bytes }
        while bytes > maxBytes {
            guard let next = ring[(cut + 1)...].firstIndex(where: { $0.key }) else { break }
            for k in cut..<next { bytes -= ring[k].bytes }
            cut = next
        }
        if cut > 0 {
            ring.removeFirst(cut)
            ringBytes = ring.reduce(0) { $0 + $1.bytes }
        }
    }

    /// APK `GvRec.purgeOnExit` when no map is SAVED: drops the rolling 28 s buffer and deletes the saved clip files
    /// (`GoggleView_replay_*.mp4`, `clip_tmp.mp4`) from the app's Documents folder. Blocks until done (called right before exit).
    func purgeOnExit() {
        lock.lock(); _active = false; _pinned = false; lock.unlock()
        q.sync {
            ring.removeAll(); ringBytes = 0; sinceTrim = 0; kept = false
            let fm = FileManager.default
            if let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first,
               let files = try? fm.contentsOfDirectory(at: docs, includingPropertiesForKeys: nil) {
                for f in files where (f.lastPathComponent.hasPrefix("GoggleView_replay_") && f.pathExtension == "mp4")
                    || f.lastPathComponent == "clip_tmp.mp4" {
                    try? fm.removeItem(at: f)
                }
            }
        }
        clipURL = nil
    }

    // MARK: map buttons (GVMap.saveMap / GVMap.unsave)

    /// SAVE MAP.
    func onSaveMap() {
        lock.lock(); _pinned = true; lock.unlock()      // APK `GvRec.onMap` ends with pin = true
        q.async { [self] in
            if kept, let u = clipURL, FileManager.default.fileExists(atPath: u.path) {
                kept = false
                say("Clip already saved: " + u.lastPathComponent)
                return
            }
            kept = false
            cutAndWrite()
        }
    }

    /// DISCARD: the clip stays (APK `GvMap.unsave` -> `GvRec.keep`).
    func onUnsave() {
        unpin()                                          // APK `GvMap.unsave` -> `GvRec.unpin()` then `keep()`
        q.async { [self] in kept = clipURL != nil }
    }

    // MARK: cut + MP4

    private func cutAndWrite() {
        guard let newest = ring.last?.pts else {
            GvLog.log("clip: " + "No video to save yet. The clip needs the goggles picture while the map is open.")
            return
        }
        // only the newest run with one format (SPS/PPS change = new stream)
        let lastFmt = CMSampleBufferGetFormatDescription(ring[ring.count - 1].sb)
        var lo = ring.count - 1
        while lo > 0,
              let f = CMSampleBufferGetFormatDescription(ring[lo - 1].sb),
              let l = lastFmt, CFEqual(f, l) { lo -= 1 }
        let keys = (lo..<ring.count).filter { ring[$0].key }
        guard !keys.isEmpty else { GvLog.log("clip: " + "No video to save yet (waiting for a keyframe)"); return }
        // first keyframe that makes the clip at most 28 s; if that leaves under 1 s, take the one before it
        var pick = keys.firstIndex(where: { newest - ring[$0].pts <= Self.windowSeconds }) ?? (keys.count - 1)
        if newest - ring[keys[pick]].pts < 1.0 && pick > 0 { pick -= 1 }
        let items = Array(ring[keys[pick]...])
        guard items.count > 1 else { GvLog.log("clip: " + "No video to save yet"); return }
        let seconds = Int((newest - items[0].pts).rounded())
        let url = Self.newURL()
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            write(items, to: url) { ok in
                self.q.async {
                    if ok {
                        self.clipURL = url
                        self.say("Clip saved (\(seconds) s) to Files > GoggleViewR: " + url.lastPathComponent)
                    } else {
                        self.say("Could not save the clip")
                    }
                }
            }
        }
    }

    private func write(_ items: [Item], to url: URL, completion: @escaping (Bool) -> Void) {
        guard let first = items.first,
              let fmt = CMSampleBufferGetFormatDescription(first.sb) else { completion(false); return }
        try? FileManager.default.removeItem(at: url)
        guard let writer = try? AVAssetWriter(outputURL: url, fileType: .mp4) else { completion(false); return }
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: nil, sourceFormatHint: fmt)
        input.expectsMediaDataInRealTime = false
        guard writer.canAdd(input) else { completion(false); return }
        writer.add(input)
        guard writer.startWriting() else { completion(false); return }
        writer.startSession(atSourceTime: .zero)

        let scale: CMTimeScale = 90000
        let t0 = first.pts
        var shift = 0.0                      // gaps over 1 s (signal loss) are squeezed to one frame
        var ok = true
        for (i, it) in items.enumerated() {
            if i > 0 {
                let gap = it.pts - items[i - 1].pts
                if gap > 1.0 { shift += gap - 1.0 / 30.0 }
            }
            let t = it.pts - t0 - shift
            var dur = 1.0 / 30.0
            if i + 1 < items.count {
                let g = items[i + 1].pts - it.pts
                dur = g > 1.0 ? 1.0 / 30.0 : max(g, 1.0 / 240.0)
            }
            var timing = CMSampleTimingInfo(
                duration: CMTime(seconds: dur, preferredTimescale: scale),
                presentationTimeStamp: CMTime(seconds: t, preferredTimescale: scale),
                decodeTimeStamp: CMTime(seconds: t, preferredTimescale: scale))
            var copy: CMSampleBuffer?
            guard CMSampleBufferCreateCopyWithNewTiming(
                allocator: kCFAllocatorDefault, sampleBuffer: it.sb, sampleTimingEntryCount: 1,
                sampleTimingArray: &timing, sampleBufferOut: &copy) == noErr, let c = copy else { ok = false; break }
            var waited = 0
            while !input.isReadyForMoreMediaData && waited < 2000 { Thread.sleep(forTimeInterval: 0.005); waited += 1 }
            if !input.append(c) { ok = false; break }
        }
        if !ok {
            writer.cancelWriting()
            try? FileManager.default.removeItem(at: url)
            completion(false)
            return
        }
        input.markAsFinished()
        writer.finishWriting {
            let done = writer.status == .completed
            if !done { try? FileManager.default.removeItem(at: url) }
            completion(done)
        }
    }

    private static func newURL() -> URL {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd_HHmmss"
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return docs.appendingPathComponent("GoggleView_replay_" + f.string(from: Date()) + ".mp4")
    }

    private func say(_ m: String) {
        GvLog.log("clip: " + m)
        DispatchQueue.main.async { self.onMessage?(m) }
    }
}
