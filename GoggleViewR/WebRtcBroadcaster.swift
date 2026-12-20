import CoreMedia
import CryptoKit
import Foundation
import Network
import QuartzCore
import VideoToolbox

/// Port of io.basco.djiaoa.WebRtcBroadcaster + WebRtcGlue (the "WebRTC" mode).
///
/// Same protocol as the APK: an HTTP server on :8080 serves webrtc-viewer.html and a
/// WebSocket at /ws. For every browser that connects, the phone is the offerer
/// (send-only video track); messages are JSON: offer / answer / ice / full.
/// The goggles' H.264 is decoded with VideoToolbox and handed to libwebrtc, which
/// re-encodes it (hardware H.264) for each viewer.
#if canImport(WebRTC)
import WebRTC

final class WebRtcBroadcaster: NSObject {
    static let shared = WebRtcBroadcaster()
    static let httpPort: UInt16 = 8080
    private static let maxViewers = 4

    private let q = DispatchQueue(label: "gvr.webrtc")
    private let lock = NSLock()
    private var _state = "off"
    private var _bytes = 0, _frames = 0, _peerCount = 0
    private var _kbps = UserDefaults.standard.integer(forKey: "wrtc_kbps")
    private var running = false

    // touched only on `q`
    private var listener: NWListener?
    private var listenerUp = false          // listener reached .ready (touched only on `q`)
    private var conns = [WsConn]()
    private var peers = [WrtPeer]()

    /// Created when WebRTC is switched on and released when it is switched off (APK `stop()` calls
    /// `peerConnectionFactory.dispose()`), so while WebRTC is off no libwebrtc thread, codec factory or SSL state exists.
    private var factory: RTCPeerConnectionFactory?
    /// The goggles' current SPS / PPS (from `H264Pipeline`), asked once when WebRTC is switched on mid-stream.
    var parameterSets: (() -> ([UInt8]?, [UInt8]?))?
    private var source: RTCVideoSource?
    private var capturer: RTCVideoCapturer?
    fileprivate var track: RTCVideoTrack?
    private let decoder = H264Decoder()

    private func sync<T>(_ f: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return f() }

    // MARK: values read by the panel (G.wstate / wstat / wbr)

    var wstate: String { sync { _state } }
    var wstat: String { sync { "\(_bytes)|\(_frames)|\(_peerCount)" } }
    /// WebRtcPanel.wbr: 0 (Auto) whenever the saved maximum equals the 2800 kbps default, else the maximum in kbps.
    var wbr: Int { let b = maxBitrateBps; return b == 2_800_000 ? 0 : b / 1000 }

    func setBitrate(_ k: Int) {
        let old = sync { _kbps }
        sync { _kbps = max(0, k) }
        UserDefaults.standard.set(max(0, k), forKey: "wrtc_kbps")
        log("bitrate set to \(k > 0 ? "\(k) kbps" : "default")")
        // The APK only applies the bitrate when the next viewer connects (WebRtcGlue.tune() in createPeer).
        // Here, if WebRTC is on and the value really changed, it is switched off for 0.5 s and back on, so the
        // viewers reconnect and the stream runs at the new bitrate.
        let st = wstate
        guard max(0, k) != old, st != "off", st != "busy" else { return }
        log("restarting WebRTC to apply the new bitrate")
        stop()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self = self, self.wstate == "off" else { return }
            self.start()
        }
    }

    fileprivate var maxBitrateBps: Int {
        let k = sync { _kbps }
        return (k > 0 ? k : 2800) * 1000
    }

    // MARK: on / off

    func toggle() {
        switch wstate {
        case "off": start()
        case "busy": break
        default: stop()
        }
    }

    private func start() {
        sync { _state = "busy"; _bytes = 0; _frames = 0 }
        q.async {
            RTCInitializeSSL()
            let f = RTCPeerConnectionFactory(encoderFactory: RTCDefaultVideoEncoderFactory(),
                                             decoderFactory: RTCDefaultVideoDecoderFactory())
            self.factory = f
            let src = f.videoSource()
            self.source = src
            self.capturer = RTCVideoCapturer(delegate: src)
            self.track = f.videoTrack(with: src, trackId: "gv-video")
            self.decoder.onFrame = { [weak self] pb in self?.emit(pb) }
            // SPS / PPS that arrived before WebRTC was on are not kept here (nothing runs while it is off): ask the pipeline
            if let ps = self.parameterSets?() {
                if let sps = ps.0 { self.decoder.setSps(sps) }
                if let pps = ps.1 { self.decoder.setPps(pps) }
            }
            self.openListener(attempt: 0)
        }
    }

    /// Opens the HTTP / WebSocket listener, once. Switching WebRTC off does NOT close it any more: on iOS a cancelled
    /// listener keeps port 8080 busy for about 30 s (log 20261220-185024: 10 retries x 5 rounds of "address already in
    /// use"), so turning WebRTC back on, or applying a new bitrate, had to wait that long. The listener stays bound and
    /// simply refuses connections while WebRTC is off. A first start still retries "address in use" for ~4 s.
    /// Touched only on `q`.
    private func openListener(attempt: Int) {
        guard sync({ _state }) == "busy" else { return }          // switched off again while retrying
        if listener != nil {                                      // kept from the last run: nothing to bind again
            if listenerUp { announce() }                          // else its .ready handler announces
            return
        }
        do {
            let params = NWParameters.tcp
            params.allowLocalEndpointReuse = true
            let l = try NWListener(using: params, on: NWEndpoint.Port(rawValue: Self.httpPort)!)
            l.stateUpdateHandler = { [weak self, weak l] st in
                guard let self = self, let l = l, self.listener === l else { return }
                switch st {
                case .ready:
                    self.listenerUp = true
                    self.announce()
                case .failed(let e):
                    l.cancel(); self.listener = nil; self.listenerUp = false
                    guard self.sync({ self._state }) != "off" else { return }   // died while idle: next start opens a new one
                    if attempt < 10, case .posix(let code) = e, code == .EADDRINUSE, self.sync({ self._state }) == "busy" {
                        self.log("WebRTC: port \(Self.httpPort) still busy, retrying (\(attempt + 1))")
                        self.q.asyncAfter(deadline: .now() + 0.4) { [weak self] in self?.openListener(attempt: attempt + 1) }
                    } else {
                        self.log("WebRTC failed: \(e)")
                        self.teardown(closeListener: true)
                    }
                default: break
                }
            }
            l.newConnectionHandler = { [weak self] c in
                guard let self = self, self.sync({ self._state }) != "off" else { c.cancel(); return }   // WebRTC off: refuse
                self.accept(c)
            }
            listener = l
            l.start(queue: q)
        } catch {
            log("WebRTC failed: \(error)")
            teardown(closeListener: true)
        }
    }

    /// Listener is up and WebRTC is switched on: publish the address. Touched only on `q`.
    private func announce() {
        guard sync({ _state }) == "busy" else { return }
        let ip = RtmpClient.localIPv4()
        sync { _state = "on:\(ip.isEmpty ? "127.0.0.1" : ip):\(Self.httpPort)"; running = true }
        log("WebRTC: http://\(ip):\(Self.httpPort)")
    }

    func stop() {
        guard sync({ _state }) != "off" else { return }          // already off: nothing exists, nothing to do
        q.async { self.teardown(); self.log("WebRTC stopped") }
    }

    private func teardown(closeListener: Bool = false) {
        if closeListener { listener?.cancel(); listener = nil; listenerUp = false }
        conns.forEach { $0.c.cancel() }; conns.removeAll()
        peers.forEach { $0.close() }; peers.removeAll()
        decoder.onFrame = nil
        decoder.reset()
        track = nil; source = nil; capturer = nil
        factory = nil                      // last reference: libwebrtc threads, encoder / decoder factories go away
        sync { _state = "off"; _peerCount = 0; running = false; _bytes = 0; _frames = 0 }
        // Drop libwebrtc's global SSL state too, unless WebRTC was switched on again in the meantime.
        q.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            guard let self = self, self.factory == nil, self.sync({ self._state }) == "off" else { return }
            RTCCleanupSSL()
        }
    }

    // MARK: video input (H264Pipeline queue)

    func feed(type: Int, nal: [UInt8]) {
        // WebRTC off: nothing happens here at all (no SPS / PPS bookkeeping, no VideoToolbox session, no copy).
        guard sync({ _state }) != "off" else { return }
        switch type {
        case 7: decoder.setSps(nal)
        case 8: decoder.setPps(nal)
        case 1, 5:
            let (on, n) = sync { (running, _peerCount) }
            guard on, n > 0 else { return }
            sync { _bytes += nal.count * n }
            decoder.decode(nal)
        default: break
        }
    }

    private func emit(_ pb: CVPixelBuffer) {
        guard let src = source, let cap = capturer else { return }
        let buf = RTCCVPixelBuffer(pixelBuffer: pb)
        let ts = Int64(CACurrentMediaTime() * 1_000_000_000)
        src.capturer(cap, didCapture: RTCVideoFrame(buffer: buf, rotation: ._0, timeStampNs: ts))
        sync { _frames += 1 }
    }

    // MARK: HTTP + WebSocket server

    final class WsConn {
        let c: NWConnection
        var buf = [UInt8]()
        var upgraded = false
        var peer: WrtPeer?
        init(_ c: NWConnection) { self.c = c }
    }

    private func accept(_ c: NWConnection) {
        let w = WsConn(c)
        conns.append(w)
        c.stateUpdateHandler = { [weak self, weak w] st in
            if case .failed = st, let w = w { self?.drop(w) }
            if case .cancelled = st, let w = w { self?.drop(w) }
        }
        c.start(queue: q)
        receive(w)
    }

    private func receive(_ w: WsConn) {
        w.c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, done, err in
            guard let self = self else { return }
            if let d = data, !d.isEmpty { w.buf += [UInt8](d); self.process(w) }
            if done || err != nil { self.drop(w); return }
            self.receive(w)
        }
    }

    fileprivate func drop(_ w: WsConn) {
        conns.removeAll { $0 === w }
        if let p = w.peer { peers.removeAll { $0 === p }; p.close(); w.peer = nil; syncPeers() }
        w.c.cancel()
    }

    private func syncPeers() { let n = peers.count; sync { _peerCount = n } }

    private func process(_ w: WsConn) {
        if !w.upgraded {
            guard let end = Self.headerEnd(w.buf) else { return }
            let head = String(decoding: w.buf[..<end], as: UTF8.self)
            w.buf.removeFirst(end + 4)
            handleHttp(w, head)
        }
        if w.upgraded { parseFrames(w) }
    }

    /// Index of the "\r\n\r\n" that ends the HTTP header, if complete.
    private static func headerEnd(_ b: [UInt8]) -> Int? {
        guard b.count >= 4 else { return nil }
        for i in 0...(b.count - 4) where b[i] == 13 && b[i + 1] == 10 && b[i + 2] == 13 && b[i + 3] == 10 { return i }
        return nil
    }

    private func handleHttp(_ w: WsConn, _ head: String) {
        let lines = head.components(separatedBy: "\r\n")
        let parts = (lines.first ?? "").split(separator: " ")
        guard parts.count >= 2 else { w.c.cancel(); return }
        var h = [String: String]()
        for l in lines.dropFirst() {
            if let i = l.firstIndex(of: ":") { h[l[..<i].lowercased()] = l[l.index(after: i)...].trimmingCharacters(in: .whitespaces) }
        }
        let path = String(parts[1]).components(separatedBy: "?")[0]
        if (h["upgrade"] ?? "").lowercased() == "websocket", path == "/ws", let key = h["sec-websocket-key"] {
            let digest = Insecure.SHA1.hash(data: Data((key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").utf8))
            let accept = Data(digest).base64EncodedString()
            let resp = "HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: \(accept)\r\n\r\n"
            w.c.send(content: Data(resp.utf8), completion: .contentProcessed { _ in })
            w.upgraded = true
            onOpen(w)
            return
        }
        if ["/", "/index.html", "/webrtc-viewer.html"].contains(path),
           let url = Bundle.main.url(forResource: "webrtc-viewer", withExtension: "html", subdirectory: "Web"),
           let body = try? Data(contentsOf: url) {
            let hd = "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(body.count)\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n"
            w.c.send(content: Data(hd.utf8) + body, completion: .contentProcessed { _ in w.c.cancel() })
        } else {
            let body = "Not found"
            let hd = "HTTP/1.1 404 Not Found\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
            w.c.send(content: Data(hd.utf8), completion: .contentProcessed { _ in w.c.cancel() })
        }
    }

    private func parseFrames(_ w: WsConn) {
        while w.buf.count >= 2 {
            let b = w.buf
            let op = Int(b[0] & 0x0F)
            let masked = (b[1] & 0x80) != 0
            var len = Int(b[1] & 0x7F), off = 2
            if len == 126 { guard b.count >= 4 else { return }; len = Int(b[2]) << 8 | Int(b[3]); off = 4 }
            else if len == 127 { guard b.count >= 10 else { return }; len = 0; for i in 2..<10 { len = len << 8 | Int(b[i]) }; off = 10 }
            let ml = masked ? 4 : 0
            guard b.count >= off + ml + len else { return }
            var payload = Array(b[(off + ml)..<(off + ml + len)])
            if masked { let m = Array(b[off..<(off + 4)]); for i in 0..<len { payload[i] ^= m[i & 3] } }
            w.buf.removeFirst(off + ml + len)
            switch op {
            case 1: handleText(w, String(decoding: payload, as: UTF8.self))
            case 8: drop(w); return
            case 9: sendFrame(w, op: 0x8A, payload)
            default: break
            }
        }
    }

    private func sendFrame(_ w: WsConn, op: UInt8, _ payload: [UInt8]) {
        var f: [UInt8] = [op]
        if payload.count < 126 { f.append(UInt8(payload.count)) }
        else if payload.count < 65536 { f += [126, UInt8(payload.count >> 8), UInt8(payload.count & 255)] }
        else { f.append(127); for i in stride(from: 56, through: 0, by: -8) { f.append(UInt8((payload.count >> i) & 255)) } }
        f += payload
        w.c.send(content: Data(f), completion: .contentProcessed { _ in })
    }

    fileprivate func sendJSON(_ w: WsConn, _ o: [String: Any]) {
        guard let d = try? JSONSerialization.data(withJSONObject: o) else { return }
        sendFrame(w, op: 0x81, [UInt8](d))
    }

    // MARK: signaling

    private func onOpen(_ w: WsConn) {
        guard peers.count < Self.maxViewers, let track = track, let factory = factory else {
            sendJSON(w, ["type": "full"])
            q.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.drop(w) }
            return
        }
        let p = WrtPeer(owner: self, conn: w, factory: factory, track: track)
        w.peer = p
        peers.append(p)
        syncPeers()
        p.start()
    }

    private func handleText(_ w: WsConn, _ s: String) {
        guard let d = s.data(using: .utf8), let m = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let type = m["type"] as? String, let p = w.peer else { return }
        switch type {
        case "answer": if let sdp = m["sdp"] as? String { p.setAnswer(sdp) }
        case "ice":
            if let c = m["candidate"] as? String {
                p.addCandidate(c, mid: m["sdpMid"] as? String, index: (m["sdpMLineIndex"] as? NSNumber)?.int32Value ?? 0)
            }
        default: break
        }
    }

    fileprivate func peerDied(_ p: WrtPeer) {
        q.async {
            guard self.peers.contains(where: { $0 === p }) else { return }
            if let c = self.conns.first(where: { $0.peer === p }) { self.drop(c) }
        }
    }

    func log(_ s: String) { GvLog.log("webrtc: " + s) }
}

/// One browser (RtmpPeer analogue): a send-only RTCPeerConnection.
final class WrtPeer: NSObject, RTCPeerConnectionDelegate {
    private unowned let owner: WebRtcBroadcaster
    private weak var conn: WebRtcBroadcaster.WsConn?
    private var pc: RTCPeerConnection!
    private var sender: RTCRtpSender?

    init(owner: WebRtcBroadcaster, conn: WebRtcBroadcaster.WsConn, factory: RTCPeerConnectionFactory, track: RTCVideoTrack) {
        self.owner = owner; self.conn = conn
        super.init()
        let cfg = RTCConfiguration()
        cfg.sdpSemantics = .unifiedPlan
        cfg.iceServers = []                                   // LAN only, host candidates
        cfg.continualGatheringPolicy = .gatherOnce
        let cons = RTCMediaConstraints(mandatoryConstraints: nil,
                                       optionalConstraints: ["DtlsSrtpKeyAgreement": kRTCMediaConstraintsValueTrue])
        pc = factory.peerConnection(with: cfg, constraints: cons, delegate: self)
        sender = pc.add(track, streamIds: ["gv"])
        for t in pc.transceivers where t.mediaType == .video { t.setDirection(.sendOnly, error: nil) }
    }

    func start() {
        let c = RTCMediaConstraints(mandatoryConstraints: [kRTCMediaConstraintsOfferToReceiveVideo: kRTCMediaConstraintsValueFalse,
                                                           kRTCMediaConstraintsOfferToReceiveAudio: kRTCMediaConstraintsValueFalse],
                                    optionalConstraints: nil)
        pc.offer(for: c) { [weak self] sdp, _ in
            guard let self = self, let sdp = sdp else { return }
            self.pc.setLocalDescription(sdp) { [weak self] err in
                guard let self = self, err == nil, let conn = self.conn else { return }
                self.owner.sendJSON(conn, ["type": "offer", "sdp": sdp.sdp])
            }
        }
    }

    func setAnswer(_ sdp: String) {
        pc.setRemoteDescription(RTCSessionDescription(type: .answer, sdp: sdp)) { [weak self] err in
            if err == nil { self?.applyBitrate() }
        }
    }

    func addCandidate(_ c: String, mid: String?, index: Int32) {
        pc.add(RTCIceCandidate(sdp: c, sdpMLineIndex: index, sdpMid: mid)) { _ in }
    }

    /// WebRtcGlue.applyParams: max = mx (2800 kbps default), min = mn (950 kbps, lowered to mx if mx is smaller),
    /// 30 fps cap, no resolution scaling (scaleResolutionDownBy 1.0), MAINTAIN_RESOLUTION.
    func applyBitrate() {
        guard let s = sender else { return }
        let p = s.parameters
        let mx = owner.maxBitrateBps
        let mn = min(950_000, mx)
        for e in p.encodings {
            e.maxBitrateBps = NSNumber(value: mx)
            e.minBitrateBps = NSNumber(value: mn)
            e.maxFramerate = NSNumber(value: 30)
            e.scaleResolutionDownBy = NSNumber(value: 1.0)
        }
        p.degradationPreference = NSNumber(value: RTCDegradationPreference.maintainResolution.rawValue)
        s.parameters = p
    }

    func close() { pc?.close() }

    // MARK: RTCPeerConnectionDelegate
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange stateChanged: RTCSignalingState) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didAdd stream: RTCMediaStream) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove stream: RTCMediaStream) {}
    func peerConnectionShouldNegotiate(_ peerConnection: RTCPeerConnection) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceConnectionState) {
        if newState == .failed || newState == .closed || newState == .disconnected { owner.peerDied(self) }
    }
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceGatheringState) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didGenerate candidate: RTCIceCandidate) {
        guard let conn = conn else { return }
        owner.sendJSON(conn, ["type": "ice", "candidate": candidate.sdp,
                              "sdpMid": candidate.sdpMid ?? "", "sdpMLineIndex": Int(candidate.sdpMLineIndex)])
    }
    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove candidates: [RTCIceCandidate]) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didOpen dataChannel: RTCDataChannel) {}
}

/// H.264 NAL -> CVPixelBuffer (VideoToolbox), feeding libwebrtc.
final class H264Decoder {
    var onFrame: ((CVPixelBuffer) -> Void)?
    private let queue = DispatchQueue(label: "gvr.wrtc.decode")
    private var sps: [UInt8]?, pps: [UInt8]?
    private var fmt: CMVideoFormatDescription?
    private var session: VTDecompressionSession?

    func setSps(_ n: [UInt8]) { queue.async { if self.sps != n { self.sps = n; self.rebuild() } } }
    func setPps(_ n: [UInt8]) { queue.async { if self.pps != n { self.pps = n; self.rebuild() } } }

    func reset() {
        queue.async {
            if let s = self.session { VTDecompressionSessionInvalidate(s) }
            self.session = nil; self.fmt = nil; self.sps = nil; self.pps = nil
        }
    }

    func decode(_ nal: [UInt8]) {
        queue.async {
            guard let s = self.session, let f = self.fmt, let sb = Transcoder.sample(f, nal) else { return }
            VTDecompressionSessionDecodeFrame(s, sampleBuffer: sb, flags: [], infoFlagsOut: nil) { [weak self] st, _, img, _, _ in
                if st == noErr, let img = img { self?.onFrame?(img) }
            }
        }
    }

    private func rebuild() {
        if let s = session { VTDecompressionSessionInvalidate(s); session = nil }
        guard let sps = sps, let pps = pps else { return }
        var f: CMVideoFormatDescription?
        let st = sps.withUnsafeBufferPointer { sp in
            pps.withUnsafeBufferPointer { pp -> OSStatus in
                let ptrs: [UnsafePointer<UInt8>] = [sp.baseAddress!, pp.baseAddress!]
                return CMVideoFormatDescriptionCreateFromH264ParameterSets(
                    allocator: kCFAllocatorDefault, parameterSetCount: 2, parameterSetPointers: ptrs,
                    parameterSetSizes: [sps.count, pps.count], nalUnitHeaderLength: 4, formatDescriptionOut: &f)
            }
        }
        guard st == noErr, let fd = f else { return }
        fmt = fd
        let attrs: [CFString: Any] = [kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
                                      kCVPixelBufferIOSurfacePropertiesKey: [String: Any]()]
        var s: VTDecompressionSession?
        if VTDecompressionSessionCreate(allocator: kCFAllocatorDefault, formatDescription: fd, decoderSpecification: nil,
                                        imageBufferAttributes: attrs as CFDictionary, outputCallback: nil,
                                        decompressionSessionOut: &s) == noErr { session = s }
    }
}

#else

/// Fallback so the project still builds if the WebRTC package is unavailable.
final class WebRtcBroadcaster {
    static let shared = WebRtcBroadcaster()
    var wstate: String { "off" }
    var wstat: String { "0|0|0" }
    var wbr: Int { 0 }
    var parameterSets: (() -> ([UInt8]?, [UInt8]?))?
    func setBitrate(_ k: Int) {}
    func toggle() { GvLog.log("webrtc: WebRTC package not linked in this build") }
    func stop() {}
    func feed(type: Int, nal: [UInt8]) {}
}

#endif
