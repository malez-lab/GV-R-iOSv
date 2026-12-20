import CoreMedia
import Foundation
import VideoToolbox

/// Bitrate limiter for the RTMP output (port of RtmpCli$Tc). Android re-encodes with
/// MediaCodec; here VideoToolbox decodes the goggles' H.264 and re-encodes it at
/// the requested bitrate. Output is AVCC (4-byte length prefixed) + SPS/PPS.
final class Transcoder {
    var onOutput: ((_ avcc: [UInt8], _ key: Bool, _ sps: [UInt8], _ pps: [UInt8]) -> Void)?

    private var kbps: Int
    private let queue = DispatchQueue(label: "gvr.transcode")
    private var sps: [UInt8]?, pps: [UInt8]?
    private var inFmt: CMVideoFormatDescription?
    private var dec: VTDecompressionSession?
    private var enc: VTCompressionSession?
    private var encW: Int32 = 0, encH: Int32 = 0
    private var forceKey = true
    private var stopped = false
    private var lastPtsMs: Int64 = 0
    // measured source frame rate (the APK passes the real fps to MediaCodec, 30 until measured)
    private var fps = 30
    private var fpsCount = 0
    private var fpsStart: TimeInterval = 0
    /// Called once when the decoder or encoder cannot be created (APK: RtmpCli.tcFailed).
    var onFailure: (() -> Void)?
    private var failed = false

    init(kbps: Int) { self.kbps = kbps }

    private func fail() {
        guard !failed else { return }
        failed = true
        onFailure?()
    }

    func requestSync() { queue.async { self.forceKey = true } }

    /// Changes the target bitrate of the running encoder in place. The compression session, its SPS / PPS and the
    /// keyframe cadence are untouched, so the receiver sees no new sequence header, no gap and no blink.
    func setKbps(_ k: Int) {
        queue.async {
            guard k > 0, k != self.kbps else { return }
            self.kbps = k
            guard let e = self.enc else { return }       // not created yet: the new value is used on creation
            Self.applyRate(e, k)
        }
    }

    private static func applyRate(_ session: VTCompressionSession, _ kbps: Int) {
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_AverageBitRate, value: NSNumber(value: kbps * 1000))
        // constant bitrate: at most kbps*1000/8 bytes in any 1 s window
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_DataRateLimits,
                             value: [NSNumber(value: kbps * 1000 / 8), NSNumber(value: 1)] as CFArray)
    }

    func stop() {
        queue.async {
            self.stopped = true
            if let d = self.dec { VTDecompressionSessionInvalidate(d) }
            if let e = self.enc { VTCompressionSessionInvalidate(e) }
            self.dec = nil; self.enc = nil
        }
    }

    func setParams(sps: [UInt8], pps: [UInt8]) {
        queue.async {
            guard self.sps != sps || self.pps != pps else { return }
            self.sps = sps; self.pps = pps
            self.rebuildDecoder()
        }
    }

    func input(nal: [UInt8], key: Bool) {
        queue.async {
            guard !self.stopped, let dec = self.dec, let fmt = self.inFmt, let sb = Self.sample(fmt, nal) else { return }
            VTDecompressionSessionDecodeFrame(dec, sampleBuffer: sb, flags: [], infoFlagsOut: nil) { status, _, image, _, _ in
                guard status == noErr, let image = image else { return }
                self.queue.async { self.encode(image) }
            }
        }
    }

    // MARK: decoder

    private func rebuildDecoder() {
        if let d = dec { VTDecompressionSessionInvalidate(d); dec = nil }
        guard let s = sps, let p = pps else { return }
        var fmt: CMVideoFormatDescription?
        let st = s.withUnsafeBufferPointer { sp in
            p.withUnsafeBufferPointer { pp -> OSStatus in
                let ptrs: [UnsafePointer<UInt8>] = [sp.baseAddress!, pp.baseAddress!]
                return CMVideoFormatDescriptionCreateFromH264ParameterSets(
                    allocator: kCFAllocatorDefault, parameterSetCount: 2, parameterSetPointers: ptrs,
                    parameterSetSizes: [s.count, p.count], nalUnitHeaderLength: 4, formatDescriptionOut: &fmt)
            }
        }
        guard st == noErr, let f = fmt else { fail(); return }
        inFmt = f
        let attrs: [CFString: Any] = [kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange]
        var session: VTDecompressionSession?
        if VTDecompressionSessionCreate(allocator: kCFAllocatorDefault, formatDescription: f, decoderSpecification: nil,
                                        imageBufferAttributes: attrs as CFDictionary, outputCallback: nil,
                                        decompressionSessionOut: &session) == noErr {
            dec = session
        } else {
            fail()
        }
    }

    // MARK: encoder

    private func encode(_ image: CVImageBuffer) {
        guard !stopped else { return }
        let w = Int32(CVPixelBufferGetWidth(image)), h = Int32(CVPixelBufferGetHeight(image))
        if enc == nil || w != encW || h != encH {
            if let e = enc { VTCompressionSessionInvalidate(e) }
            enc = nil
            var s: VTCompressionSession?
            guard VTCompressionSessionCreate(allocator: kCFAllocatorDefault, width: w, height: h,
                                             codecType: kCMVideoCodecType_H264, encoderSpecification: nil,
                                             imageBufferAttributes: nil, compressedDataAllocator: nil,
                                             outputCallback: nil, refcon: nil, compressionSessionOut: &s) == noErr,
                  let session = s else { fail(); return }
            // Same settings as RtmpCli$Tc (MediaCodec): bitrate = kbps*1000, CBR, i-frame-interval 1 s,
            // no B-frames (max-b-frames 0), low latency / real time (latency 1, priority 0).
            VTSessionSetProperty(session, key: kVTCompressionPropertyKey_RealTime, value: kCFBooleanTrue)
            VTSessionSetProperty(session, key: kVTCompressionPropertyKey_AllowFrameReordering, value: kCFBooleanFalse)
            VTSessionSetProperty(session, key: kVTCompressionPropertyKey_ProfileLevel, value: kVTProfileLevel_H264_Main_AutoLevel)
            Self.applyRate(session, kbps)
            VTSessionSetProperty(session, key: kVTCompressionPropertyKey_ExpectedFrameRate, value: NSNumber(value: fps))
            VTSessionSetProperty(session, key: kVTCompressionPropertyKey_MaxKeyFrameIntervalDuration, value: NSNumber(value: 1))
            VTSessionSetProperty(session, key: kVTCompressionPropertyKey_MaxKeyFrameInterval, value: NSNumber(value: 60))
            VTCompressionSessionPrepareToEncodeFrames(session)
            enc = session; encW = w; encH = h; forceKey = true
        }
        guard let e = enc else { return }
        var props: CFDictionary?
        if forceKey { props = [kVTEncodeFrameOptionKey_ForceKeyFrame: true] as CFDictionary; forceKey = false }
        // real capture time (not a fixed 60 fps clock) so the rate control sees the true frame rate
        let nowT = ProcessInfo.processInfo.systemUptime
        var ms = Int64(nowT * 1000)
        if ms <= lastPtsMs { ms = lastPtsMs + 1 }
        lastPtsMs = ms
        let pts = CMTime(value: ms, timescale: 1000)
        if fpsStart == 0 { fpsStart = nowT }
        fpsCount += 1
        if nowT - fpsStart >= 1 {
            let m = max(5, min(120, Int((Double(fpsCount) / (nowT - fpsStart)).rounded())))
            if abs(m - fps) >= 2 {
                fps = m
                VTSessionSetProperty(e, key: kVTCompressionPropertyKey_ExpectedFrameRate, value: NSNumber(value: m))
            }
            fpsCount = 0; fpsStart = nowT
        }
        VTCompressionSessionEncodeFrame(e, imageBuffer: image, presentationTimeStamp: pts, duration: .invalid,
                                        frameProperties: props, infoFlagsOut: nil) { [weak self] status, _, sb in
            guard let self = self, status == noErr, let sb = sb else { return }
            self.deliver(sb)
        }
    }

    private func deliver(_ sb: CMSampleBuffer) {
        guard let fmt = CMSampleBufferGetFormatDescription(sb), let bb = CMSampleBufferGetDataBuffer(sb) else { return }
        var key = true
        if let arr = CMSampleBufferGetSampleAttachmentsArray(sb, createIfNecessary: false) as? [[CFString: Any]],
           let a = arr.first, (a[kCMSampleAttachmentKey_NotSync] as? Bool) == true { key = false }
        func ps(_ i: Int) -> [UInt8]? {
            var ptr: UnsafePointer<UInt8>?; var size = 0
            guard CMVideoFormatDescriptionGetH264ParameterSetAtIndex(fmt, parameterSetIndex: i, parameterSetPointerOut: &ptr,
                                                                    parameterSetSizeOut: &size, parameterSetCountOut: nil,
                                                                    nalUnitHeaderLengthOut: nil) == noErr, let p = ptr else { return nil }
            return Array(UnsafeBufferPointer(start: p, count: size))
        }
        guard let s = ps(0), let p = ps(1) else { return }
        let n = CMBlockBufferGetDataLength(bb)
        var data = [UInt8](repeating: 0, count: n)
        guard CMBlockBufferCopyDataBytes(bb, atOffset: 0, dataLength: n, destination: &data) == noErr else { return }
        onOutput?(data, key, s, p)
    }

    // MARK: helpers

    static func sample(_ fmt: CMVideoFormatDescription, _ nal: [UInt8]) -> CMSampleBuffer? {
        var avcc = [UInt8](repeating: 0, count: 4 + nal.count)
        let n = UInt32(nal.count).bigEndian
        withUnsafeBytes(of: n) { avcc.replaceSubrange(0..<4, with: $0) }
        avcc.replaceSubrange(4..., with: nal)
        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: avcc.count,
                                                 blockAllocator: kCFAllocatorDefault, customBlockSource: nil, offsetToData: 0,
                                                 dataLength: avcc.count, flags: 0, blockBufferOut: &block) == noErr,
              let bb = block,
              CMBlockBufferReplaceDataBytes(with: avcc, blockBuffer: bb, offsetIntoDestination: 0,
                                            dataLength: avcc.count) == noErr else { return nil }
        var size = avcc.count
        var timing = CMSampleTimingInfo(duration: .invalid,
                                        presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()),
                                        decodeTimeStamp: .invalid)
        var sb: CMSampleBuffer?
        guard CMSampleBufferCreateReady(allocator: kCFAllocatorDefault, dataBuffer: bb, formatDescription: fmt,
                                        sampleCount: 1, sampleTimingEntryCount: 1, sampleTimingArray: &timing,
                                        sampleSizeEntryCount: 1, sampleSizeArray: &size, sampleBufferOut: &sb) == noErr else { return nil }
        return sb
    }
}
