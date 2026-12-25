import CryptoKit
import Foundation

// v0.1.15 - "Goggles flights": list of the last 3 flight records (/blackbox/flight_record/DJIFlightRecord_*.txt) stored
// on the goggles, pulled over the DUML file service. Protocol notes (decoded from a USB capture of DJI Fly exporting the goggles' logs) are in
// docs/GOGGLES-FLIGHTS.md. Everything here runs on the main thread (the EA streams live on the main run loop).

// MARK: - DUML frames

/// One DUML frame received from the goggles.
struct DumlMsg {
    let src: UInt8, dst: UInt8
    let seq: UInt16
    let type: UInt8, set: UInt8, id: UInt8
    let payload: [UInt8]

    init?(_ data: Data) {
        let b = [UInt8](data)
        guard b.count >= 13, b[0] == 0x55 else { return nil }
        let len = Int(b[1]) | (Int(b[2] & 3) << 8)
        guard len >= 13, len <= b.count else { return nil }
        src = b[4]
        dst = b[5]
        seq = UInt16(b[6]) | (UInt16(b[7]) << 8)
        type = b[8]
        set = b[9]
        id = b[10]
        payload = Array(b[11..<(len - 2)])
    }

    /// The goggles' second message layout, seen on the iPhone link as a wrapper payload (answers of the file service): a
    /// 24-byte container around one or more complete DUML frames laid end to end.
    ///   21 12 AD DE | 00 00 <dst idx> <dst type> | <src idx> <src type> 00 00 | seq lo hi | type | set | id (u32) | len (u32) | DUML frames
    /// (the header repeats the addresses / seq / type / set / id of the first frame; `len` is the total length of all frames,
    /// 6553 for a 7-chunk file). The container can be longer than one wrapper frame: StreamDemux reassembles it.
    static func altFrames(_ data: Data) -> [DumlMsg] {
        let b = [UInt8](data)
        guard b.count >= 24 + 13, b[0] == 0x21, b[1] == 0x12, b[2] == 0xAD, b[3] == 0xDE else { return [] }
        let end = min(b.count, 24 + gvReadLE32(b, 20))
        var out = [DumlMsg]()
        var i = 24
        while i + 13 <= end, b[i] == 0x55 {
            let len = Int(b[i + 1]) | (Int(b[i + 2] & 3) << 8)
            guard len >= 13, i + len <= end else { break }
            if let m = DumlMsg(Data(b[i..<(i + len)])) { out.append(m) }
            i += len
        }
        return out
    }
}

enum DumlBuilder {
    /// 55 | len | 04|len>>8 | crc8 | src | dst | seq lo | seq hi | type | set | id | payload | crc16 (LE)
    static func frame(src: UInt8, dst: UInt8, seq: UInt16, type: UInt8, set: UInt8, id: UInt8,
                      payload: [UInt8]) -> [UInt8] {
        let n = 13 + payload.count
        var d = [UInt8](repeating: 0, count: n)
        d[0] = 0x55
        d[1] = UInt8(n & 0xFF)
        d[2] = UInt8(((n >> 8) & 3) | 4)
        d[3] = UInt8(DumlProbe.crc8(d, 0, 3))
        d[4] = src
        d[5] = dst
        d[6] = UInt8(seq & 0xFF)
        d[7] = UInt8(seq >> 8)
        d[8] = type
        d[9] = set
        d[10] = id
        for (i, v) in payload.enumerated() { d[11 + i] = v }
        let c = DumlProbe.crc16(d, 0, n - 2)
        d[n - 2] = UInt8(c & 0xFF)
        d[n - 1] = UInt8((c >> 8) & 0xFF)
        return d
    }
}

func gvLE32(_ v: Int) -> [UInt8] {
    let x = UInt32(truncatingIfNeeded: v)
    return [UInt8(x & 0xFF), UInt8((x >> 8) & 0xFF), UInt8((x >> 16) & 0xFF), UInt8((x >> 24) & 0xFF)]
}

func gvReadLE32(_ b: [UInt8], _ o: Int) -> Int {
    guard o + 4 <= b.count else { return 0 }
    return Int(b[o]) | (Int(b[o + 1]) << 8) | (Int(b[o + 2]) << 16) | (Int(b[o + 3]) << 24)
}

// MARK: - file service client

enum GogglesFileError: Error, LocalizedError {
    case noLink, timeout, cancelled
    case refused(Int)
    case bad(String)

    var errorDescription: String? {
        switch self {
        case .noLink: return "Goggles not connected"
        case .timeout: return "The goggles stopped answering"
        case .cancelled: return "Cancelled"
        case .refused(let c): return "The goggles refused the request (code \(c))"
        case .bad(let s): return s
        }
    }
}

/// Export-mode + file-read part of the goggles' DUML service (phone 0x0A -> goggles 0x5D, command set 0x00).
///   0xEA  export control   : payload 0A 01 01 = enter export mode (the answer carries the path of export_list.json, not used any more),
///                            payload 0A 01 05 once a second while files are being read
///   0x2A  file service     : 08 <len> <path> 09 01 <flag>  read a file (flag 04 = the encrypted export DJI Fly asks for,
///                            flag 00 = the plain info JSON); the goggles answer with 01 <size> <name> (file info),
///                            then 04 <idx> <976 B> chunks, the phone acks progress with 00 <idx>, and the goggles end
///                            with 03 <md5 of the data>.
final class GogglesFileClient {
    /// Receiver of the export / file service inside the goggles.
    static let goggles: UInt8 = 0x5D
    /// Sender address. On the iPhone's MFi link every packet that works (the liveview trigger) is sent as 0x02 (mobile app);
    /// the Mac / Android USB captures used 0x0A (PC) on the raw USB interface. 0x02 is tried first, then 0x0A.
    private var srcAddr: UInt8 = 0x02
    private var enterCandidates: [UInt8] = []
    private var seen = [String: Int]()
    private var rxLogged = 0
    static let chunkSize = 976

    let transport: AccessoryTransport
    private var seq: UInt16 = 0x2700
    private var tick: Timer?
    private var keepalive = false
    private var ownsTap = false
    private var lastKeepalive = Date.distantPast

    // enter-export state
    private var enterDone: ((Result<String, Error>) -> Void)?
    private var enterDeadline = Date.distantPast
    // directory-scan state
    private var scanDone: ((Result<String, Error>) -> Void)?
    private var scanDeadline = Date.distantPast

    private final class Op {
        enum Phase { case request, info, data, digest }
        var phase = Phase.request
        let path: String
        let flag: UInt8
        let padTo: Int
        let url: URL?
        var handle: FileHandle?
        var mem = Data()
        var size = 0
        var received = 0
        var nextIdx = 0
        var acked = -1
        var md5 = Insecure.MD5()
        var lastRx = Date()
        var lastNudge = Date.distantPast
        let progress: ((Int, Int) -> Void)?
        let done: (Result<Data, Error>) -> Void
        init(path: String, flag: UInt8, padTo: Int, url: URL?,
             progress: ((Int, Int) -> Void)?, done: @escaping (Result<Data, Error>) -> Void) {
            self.path = path; self.flag = flag; self.padTo = padTo; self.url = url
            self.progress = progress; self.done = done
        }
    }
    private var op: Op?

    init(transport: AccessoryTransport) {
        self.transport = transport
    }

    deinit { stop() }

    // MARK: lifecycle

    func start() {
        transport.onDumlTap = { [weak self] d in
            guard let m = DumlMsg(d) else { return }
            self?.handle(m, alt: false)
        }
        transport.onDussTap = { [weak self] d in self?.handleAlt(d) }
        ownsTap = true
        tick?.invalidate()
        tick = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in self?.onTick() }
    }

    func stop() {
        tick?.invalidate()
        tick = nil
        if ownsTap { transport.onDumlTap = nil; transport.onDussTap = nil; ownsTap = false }     // a newer client may own the tap by now
        keepalive = false
        if let o = op { op = nil; finish(o, .failure(GogglesFileError.cancelled)) }
        if let d = enterDone { enterDone = nil; d(.failure(GogglesFileError.cancelled)) }
        if let d = scanDone { scanDone = nil; d(.failure(GogglesFileError.cancelled)) }
    }

    func setKeepalive(_ on: Bool) { keepalive = on }

    // MARK: send helpers

    private func nextSeq() -> UInt16 { seq = seq &+ 1; return seq }

    @discardableResult
    private func send(type: UInt8, id: UInt8, payload: [UInt8], seq s: UInt16? = nil) -> Bool {
        let f = DumlBuilder.frame(src: srcAddr, dst: Self.goggles, seq: s ?? nextSeq(),
                                  type: type, set: 0, id: id, payload: payload)
        return transport.sendDuml(f)
    }

    // MARK: 1) enter export mode

    func enterExport(_ done: @escaping (Result<String, Error>) -> Void) {
        guard transport.hasLink else { done(.failure(GogglesFileError.noLink)); return }
        enterDone = done
        enterCandidates = [0x02, 0x0A]
        seen.removeAll()
        rxLogged = 0
        altLogged = 0
        tryEnter()
    }

    private func tryEnter() {
        guard let d = enterDone else { return }
        guard !enterCandidates.isEmpty else {
            enterDone = nil
            GvLog.log("flights: no answer to the export command. DUML frames seen: \(seenSummary())")
            d(.failure(GogglesFileError.timeout))
            return
        }
        srcAddr = enterCandidates.removeFirst()
        enterDeadline = Date().addingTimeInterval(3)
        GvLog.log(String(format: "flights: export enter, src=0x%02X dst=0x%02X", srcAddr, Self.goggles))
        if !send(type: 0x40, id: 0xEA, payload: [0x0A, 0x01, 0x01]) {
            enterDone = nil
            d(.failure(GogglesFileError.noLink))
        }
    }

    private func seenSummary() -> String {
        let top = seen.sorted { $0.value > $1.value }.prefix(12)
        return top.isEmpty ? "none" : top.map { "\($0.key) x\($0.value)" }.joined(separator: ", ")
    }

    // MARK: 1b) list a directory: 06 <n> <dir>  ->  C0 00 <n> <path of the JSON file holding the listing>

    func scan(dir: String, done: @escaping (Result<String, Error>) -> Void) {
        guard transport.hasLink else { done(.failure(GogglesFileError.noLink)); return }
        guard scanDone == nil else { done(.failure(GogglesFileError.bad("busy"))); return }
        let name = [UInt8](dir.utf8)
        guard name.count < 256 else { done(.failure(GogglesFileError.bad("path too long"))); return }
        scanDone = done
        scanDeadline = Date().addingTimeInterval(10)
        if !send(type: 0x40, id: 0x2A, payload: [0x06, UInt8(name.count)] + name) {
            scanDone = nil
            done(.failure(GogglesFileError.noLink))
        }
    }

    // MARK: 2) read a file (into memory when `url` is nil)

    func read(path: String, flag: UInt8, padTo: Int = 0, to url: URL? = nil,
              progress: ((Int, Int) -> Void)? = nil, done: @escaping (Result<Data, Error>) -> Void) {
        guard transport.hasLink else { done(.failure(GogglesFileError.noLink)); return }
        guard op == nil else { done(.failure(GogglesFileError.bad("busy"))); return }
        let o = Op(path: path, flag: flag, padTo: padTo, url: url, progress: progress, done: done)
        op = o
        var name = [UInt8](path.utf8)
        if padTo > name.count { name += [UInt8](repeating: 0, count: padTo - name.count) }
        guard name.count < 256 else { op = nil; done(.failure(GogglesFileError.bad("path too long"))); return }
        let payload: [UInt8] = [0x08, UInt8(name.count)] + name + [0x09, 0x01, flag]
        if !send(type: 0x40, id: 0x2A, payload: payload) { fail(o, GogglesFileError.noLink) }
    }

    // MARK: incoming frames

    private var altLogged = 0

    private func handleAlt(_ data: Data) {
        if altLogged < 12 {
            altLogged += 1
            GvLog.log("flights: rx alt layout (\(data.count) B) \(GogglesFlightTrackDecoder.hex(Array(data.prefix(96))))")
        }
        let frames = DumlMsg.altFrames(data)
        if frames.isEmpty { GvLog.log("flights: alt layout message not understood (\(data.count) B)"); return }
        for m in frames { handle(m, alt: true) }
    }

    private func handle(_ m: DumlMsg, alt: Bool) {
        seen[String(format: "%@%02X>%02X s%02X i%02X", alt ? "alt " : "", m.src, m.dst, m.set, m.id), default: 0] += 1
        // first frames of the export / file service (or from the service address): shown in the log to learn the addressing
        if rxLogged < 30, m.src == Self.goggles || m.id == 0xEA || (m.id == 0x2A && m.set == 0) {
            rxLogged += 1
            GvLog.log(String(format: "flights: rx%@ %02X>%02X type=%02X set=%02X id=%02X seq=%04X len=%d %@", alt ? "(alt)" : "", m.src, m.dst, m.type, m.set, m.id,
                             m.seq, m.payload.count, GogglesFlightTrackDecoder.hex(Array(m.payload.prefix(24)))))
        }
        guard m.src == Self.goggles, m.set == 0 else { return }

        if m.id == 0xEA {
            if m.type == 0xC0, let d = enterDone {
                enterDone = nil
                if let code = m.payload.first, code != 0 { d(.failure(GogglesFileError.refused(Int(code)))); return }
                var path = ""
                if m.payload.count > 5 {
                    let raw = m.payload[5...].prefix(while: { $0 != 0 })
                    path = String(decoding: raw, as: UTF8.self)
                }
                GvLog.log(String(format: "flights: export mode answered (src=0x%02X)", srcAddr))
                d(.success(path))
            }
            return
        }
        if m.id == 0x2A, m.type == 0xC0, let d = scanDone {
            scanDone = nil
            let p = m.payload
            if let code = p.first, code != 0 { d(.failure(GogglesFileError.refused(Int(code)))); return }
            // normal layout: 00 <n> <path>; otherwise the first "/..." string in the payload
            if p.count >= 3, p[2] == 0x2F, p.count >= 2 + Int(p[1]) {
                d(.success(String(decoding: p[2..<(2 + Int(p[1]))], as: UTF8.self)))
            } else if let at = p.firstIndex(of: 0x2F) {
                d(.success(String(decoding: p[at...].prefix(while: { $0 != 0 }), as: UTF8.self)))
            } else {
                d(.failure(GogglesFileError.bad("bad scan answer")))
            }
            return
        }
        guard m.id == 0x2A, let o = op else { return }
        o.lastRx = Date()
        let p = m.payload
        guard let kind = p.first else { return }

        switch o.phase {
        case .request:
            if m.type == 0xC0 {
                if kind != 0 { fail(o, GogglesFileError.refused(Int(kind))) } else { o.phase = .info }
            } else if m.type == 0x40, kind == 1 {
                onInfo(o, m)
            }
        case .info:
            if m.type == 0x40, kind == 1 { onInfo(o, m) }
        case .data:
            if kind == 4 { onChunk(o, p) }
            else if m.type == 0x40, kind == 3 { onDigest(o, m) }
        case .digest:
            if m.type == 0x40, kind == 3 { onDigest(o, m) }
            else if kind == 4 { onChunk(o, p) }
        }
    }

    private func onInfo(_ o: Op, _ m: DumlMsg) {
        let p = m.payload
        guard p.count >= 6 else { fail(o, GogglesFileError.bad("short file info")); return }
        o.size = gvReadLE32(p, 1)
        // ack: status 0, chunk size 976, window 4000, 01 01  (same bytes DJI Fly sends)
        send(type: 0x80, id: 0x2A, payload: [0x00, 0xD0, 0x03, 0xA0, 0x0F, 0x01, 0x01], seq: m.seq)
        if let u = o.url {
            try? FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: u.path, contents: nil)
            guard let h = try? FileHandle(forWritingTo: u) else { fail(o, GogglesFileError.bad("cannot write the file")); return }
            o.handle = h
        }
        o.phase = o.size == 0 ? .digest : .data
        o.progress?(0, o.size)
    }

    private func onChunk(_ o: Op, _ p: [UInt8]) {
        guard o.phase == .data || o.phase == .digest, p.count >= 5 else { return }
        let idx = gvReadLE32(p, 1)
        if idx < o.nextIdx { return }                                     // repeated chunk
        if idx > o.nextIdx { fail(o, GogglesFileError.bad("missing data block \(o.nextIdx)")); return }
        let body = Data(p[5...])
        if let h = o.handle {
            do { try h.write(contentsOf: body) } catch { fail(o, GogglesFileError.bad("cannot write the file")); return }
        } else {
            o.mem.append(body)
        }
        o.md5.update(data: body)
        o.received += body.count
        o.nextIdx += 1
        if o.nextIdx % 16 == 0 || o.received >= o.size { o.progress?(min(o.received, o.size), o.size) }
        if o.received >= o.size {
            o.phase = .digest
            ackProgress(o, force: true)
        } else if o.nextIdx - 1 - o.acked >= 128 {
            ackProgress(o, force: false)
        }
    }

    private func ackProgress(_ o: Op, force: Bool) {
        let last = o.nextIdx - 1
        guard last >= 0, force || last > o.acked else { return }
        o.acked = last
        send(type: 0x80, id: 0x2A, payload: [0x00] + gvLE32(last), seq: 0)
    }

    private func onDigest(_ o: Op, _ m: DumlMsg) {
        let p = m.payload
        send(type: 0x80, id: 0x2A, payload: [0x00], seq: m.seq)
        guard p.count >= 17 else { fail(o, GogglesFileError.bad("short checksum")); return }
        guard o.received >= o.size else { fail(o, GogglesFileError.bad("file incomplete (\(o.received) of \(o.size) bytes)")); return }
        let calc = Array(o.md5.finalize())
        let want = Array(p[1..<17])
        if calc != want {
            fail(o, GogglesFileError.bad("checksum mismatch"))
            return
        }
        let mem = o.mem
        op = nil
        finish(o, .success(mem))
    }

    // MARK: failure / completion

    private func fail(_ o: Op, _ e: Error) {
        if op === o { op = nil }
        finish(o, .failure(e))
    }

    private func finish(_ o: Op, _ r: Result<Data, Error>) {
        try? o.handle?.close()
        o.handle = nil
        if case .failure = r, let u = o.url { try? FileManager.default.removeItem(at: u) }
        o.done(r)
    }

    // MARK: timers

    private func onTick() {
        let now = Date()
        if enterDone != nil, now > enterDeadline { tryEnter() }
        if let d = scanDone, now > scanDeadline { scanDone = nil; d(.failure(GogglesFileError.timeout)) }
        if let o = op {
            if now.timeIntervalSince(o.lastRx) > 10 {
                GvLog.log("flights: transfer stalled (phase \(o.phase), \(o.received) of \(o.size) B, next block \(o.nextIdx))")
                fail(o, GogglesFileError.timeout)
                return
            }
            // v0.1.16: quiet for a second -> repeat the last ack, in case the goggles missed it (also after the last block,
            // while waiting for the checksum)
            if (o.phase == .data || o.phase == .digest), now.timeIntervalSince(o.lastRx) >= 1, now.timeIntervalSince(o.lastNudge) >= 1 {
                o.lastNudge = now
                ackProgress(o, force: true)
            } else if o.phase == .data {
                ackProgress(o, force: false)
            }
        }
        if keepalive, now.timeIntervalSince(lastKeepalive) >= 1.0 {
            lastKeepalive = now
            send(type: 0x00, id: 0xEA, payload: [0x0A, 0x01, 0x05])
        }
    }
}

// MARK: - flight list (directory listing JSON)

struct GogglesFlight: Identifiable, Equatable {
    let id: String              // "2026-12-19 06-25-15" (from the file name)
    let path: String            // /blackbox//flight_record/DJIFlightRecord_2026-12-19_[06-25-15].txt (as listed)
    let size: Int
    let end: Date               // last write of the file = end of the flight
    let start: Date?            // start time from the file name (goggles clock, read in the phone's time zone)

    var date: Date { start ?? end }

    var duration: TimeInterval? {
        guard let s = start else { return nil }
        let d = end.timeIntervalSince(s)
        return (d > 0 && d < 12 * 3600) ? d : nil
    }
}

enum GogglesFlightList {
    static let prefix = "DJIFlightRecord_"

    /// The newest `count` flight records of a goggles directory listing (`target_path_list`), newest first (by file name).
    /// Listing times are UTC ("2026-12-17 03:14:22"); the start time in the file name is the goggles' local clock.
    static func parse(_ data: Data, count: Int = 3) -> [GogglesFlight] {
        var d = data
        while let last = d.last, last == 0 { d.removeLast() }
        guard let root = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any],
              let list = root["target_path_list"] as? [[String: Any]] else { return [] }

        let utc = DateFormatter()
        utc.locale = Locale(identifier: "en_US_POSIX")
        utc.timeZone = TimeZone(identifier: "UTC")
        utc.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let local = DateFormatter()
        local.locale = Locale(identifier: "en_US_POSIX")
        local.timeZone = TimeZone.current
        local.dateFormat = "yyyy-MM-dd_HH-mm-ss"

        var out = [GogglesFlight]()
        var seen = Set<String>()
        for e in list {
            guard let path = e["path"] as? String else { continue }
            let name = (e["name"] as? String) ?? (path as NSString).lastPathComponent
            guard name.hasPrefix(prefix), name.hasSuffix(".txt"), !seen.contains(path) else { continue }
            guard let ts = e["time"] as? String, let end = utc.date(from: ts) else { continue }
            seen.insert(path)
            var stem = String(name.dropFirst(prefix.count).dropLast(4))        // 2026-12-19_[06-25-15]
            stem = stem.replacingOccurrences(of: "[", with: "").replacingOccurrences(of: "]", with: "")
            let size = Int((e["size"] as? String) ?? "") ?? (e["size"] as? NSNumber)?.intValue ?? 0
            // the Android app requests the path with "//" folded to "/" (proven on a real goggles)
            out.append(GogglesFlight(id: stem.replacingOccurrences(of: "_", with: " "), path: path.replacingOccurrences(of: "//", with: "/"), size: size,
                                     end: end, start: local.date(from: stem)))
        }
        // newest first by file name (= start time on the goggles' clock), like the Android app
        out.sort { $0.id > $1.id }
        return Array(out.prefix(count))
    }
}

// MARK: - helpers for the pulled files

enum GogglesFlightTrackDecoder {
    /// First bytes of a pulled file (empty when the file is not there).
    static func header(_ url: URL, count: Int = 64) -> [UInt8] {
        guard let h = try? FileHandle(forReadingFrom: url) else { return [] }
        defer { try? h.close() }
        return [UInt8]((try? h.read(upToCount: count)) ?? Data())
    }

    static func hex(_ b: [UInt8]) -> String { b.map { String(format: "%02x", $0) }.joined() }
}

// MARK: - store (state of the list page)

final class GogglesFlightStore: ObservableObject {
    static let shared = GogglesFlightStore()

    enum Page: Equatable { case closed, list, map(String) }
    enum Phase: Equatable { case idle, working(String), done, failed(String) }
    enum RowState: Equatable { case waiting, pulling(Double), ready, failed(String) }

    struct Row: Identifiable, Equatable {
        static func == (a: Row, b: Row) -> Bool { a.id == b.id && a.state == b.state }
        let flight: GogglesFlight
        var state: RowState = .waiting
        var log: FlightLog? = nil                 // header summary for the card
        var parseError: String? = nil             // shown on the card when the record cannot be read
        var id: String { flight.id }
    }

    @Published var page: Page = .closed
    @Published var phase: Phase = .idle { didSet { scheduleResync() } }
    @Published var rows: [Row] = []
    /// Status line while a flight record is being opened (reading, asking DJI for the key, decoding) or why it could not be.
    @Published var openMsg: String? = nil
    @Published var opening = false
    private var tracks = [String: String]()          // flight id -> track JSON for the log map page

    private var client: GogglesFileClient?
    private weak var lastTransport: AccessoryTransport?
    private var resync: DispatchWorkItem?
    private var generation = 0
    private var attempt = 1
    private static let maxAttempts = 5

    /// false while a flight of the list is still missing: the next sync then keeps what was already pulled.
    private var complete: Bool { rows.allSatisfy { $0.state == .ready } }

    /// Pulled files live here until the app is closed.
    static var directory: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("GogglesFlights", isDirectory: true)
    }

    /// Deletes every pulled file (app exit, app start, Exit button).
    static func eraseAll() {
        try? FileManager.default.removeItem(at: directory)
    }

    func localURL(_ f: GogglesFlight) -> URL {
        let safe = String(f.id.map { $0.isLetter || $0.isNumber ? $0 : "_" })
        return Self.directory.appendingPathComponent(safe + ".txt")
    }

    // MARK: pages

    func open(transport: AccessoryTransport) {
        page = .list
        sync(transport: transport)
    }

    func closeAll() {
        generation += 1
        resync?.cancel()
        client?.stop()
        client = nil
        opening = false
        openMsg = nil
        phase = .idle           // a sync cancelled here must not stay "working", or SYNC never runs again
        page = .closed
        resync?.cancel()
    }

    /// Tap on a flight: read the pulled record, get its key from DJI, decode the GPS track, open the log map.
    func openFlight(_ id: String) {
        guard !opening, let r = rows.first(where: { $0.id == id }), r.state == .ready else { return }
        if tracks[id] != nil { GvAnim.run(.forward, settle: 0.45) { page = .map(id) }; return }
        opening = true
        openMsg = "Reading the flight record..."
        let url = localURL(r.flight)
        let gen = generation
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let log: FlightLog
            let request: String
            do {
                let data = try Data(contentsOf: url)
                log = try FlightLog.parse([UInt8](data))
                request = log.keychainRequestJson()
            } catch {
                DispatchQueue.main.async { self?.openFailed(error.localizedDescription, gen) }
                return
            }
            DispatchQueue.main.async {
                guard let self = self, gen == self.generation else { return }
                GvLog.log("flights: record \(id) version \(log.version) aux \(log.auxVersion) dept \(log.department), asking DJI for the key")
                self.openMsg = "Getting the flight key from DJI..."
                DjiApi.fetchKeychains(apiKey: DjiApiKey.builtin, body: request) { [weak self] result in
                    guard let self = self, gen == self.generation else { return }
                    switch result {
                    case .failure(let e):
                        self.openFailed(e.localizedDescription, gen)
                    case .success(let chains):
                        // without keys the encrypted position records are just noise: never draw that as a track
                        if chains.isEmpty || chains.allSatisfy({ $0.m.isEmpty }) {
                            self.openFailed("DJI returned no keys for this flight record.", gen)
                            return
                        }
                        self.openMsg = "Decoding the track..."
                        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                            let pts = log.track(chains)
                            let json = FlightLog.trackJSON(pts, startMs: log.startMs)
                            DispatchQueue.main.async {
                                guard let self = self, gen == self.generation else { return }
                                GvLog.log("flights: record \(id): \(chains.count) keychain(s), \(pts.count) GPS position(s)")
                                if json.isEmpty { self.openFailed("No GPS positions were recorded in this flight.", gen); return }
                                self.tracks[id] = json
                                self.opening = false
                                self.openMsg = nil
                                GvAnim.run(.forward, settle: 0.45) { self.page = .map(id) }
                            }
                        }
                    }
                }
            }
        }
    }

    private func openFailed(_ msg: String, _ gen: Int) {
        guard gen == generation else { return }
        GvLog.log("flights: could not open the record: \(msg)")
        opening = false
        openMsg = "Could not open this flight: " + msg
    }

    func backToList() { page = .list; scheduleResync() }

    /// APK `mod.gvflights.SyncGate`: while the list is incomplete (goggles not connected, a failed or partial sync) it
    /// syncs again by itself 4 s later.
    private func scheduleResync() {
        resync?.cancel()
        resync = nil
        let needed: Bool
        switch phase {
        case .failed(let m): needed = !m.contains("No flight records stored")
        case .done: needed = !complete
        default: needed = false
        }
        guard needed, page == .list else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self = self, self.page == .list, let t = self.lastTransport else { return }
            if self.opening { self.scheduleResync(); return }
            self.sync(transport: t)
        }
        resync = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: work)
    }

    // MARK: sync

    func sync(transport: AccessoryTransport) {
        if case .working = phase { return }
        lastTransport = transport
        resync?.cancel()
        generation += 1
        let gen = generation
        client?.stop()
        attempt = 1
        // only a complete set is thrown away; after an incomplete sync the pulled records are kept and the rest is fetched
        if complete {
            Self.eraseAll()
            rows = []
            tracks.removeAll()
        }
        opening = false
        openMsg = nil
        guard transport.hasLink else {
            phase = .failed("Goggles not connected. Plug the phone into the goggles.")
            return
        }
        phase = .working("Connecting to the goggles...")
        let c = GogglesFileClient(transport: transport)
        client = c
        c.start()
        c.enterExport { [weak self] r in
            guard let self = self, gen == self.generation else { return }
            switch r {
            case .failure(let e): self.fail(e, gen)
            case .success:
                GvLog.log("flights: export mode on")
                self.phase = .working("Reading the flight list...")
                self.list(c, gen, dirs: ["/blackbox/flight_record/", "/blackbox/"])
            }
        }
    }

    /// Scans the first directory, falls back to the next one (the whole /blackbox/ tree) when nothing usable comes back.
    private func list(_ c: GogglesFileClient, _ gen: Int, dirs: [String]) {
        guard let dir = dirs.first else {
            fail(GogglesFileError.bad("No flight records stored on the goggles."), gen)
            return
        }
        let rest = Array(dirs.dropFirst())
        c.scan(dir: dir) { [weak self] r in
            guard let self = self, gen == self.generation else { return }
            switch r {
            case .failure(let e):
                GvLog.log("flights: scan \(dir) failed: \(e.localizedDescription)")
                self.list(c, gen, dirs: rest)
            case .success(let listPath):
                GvLog.log("flights: scan \(dir) -> \(listPath)")
                c.read(path: listPath, flag: 0x00, done: { [weak self] r2 in
                    guard let self = self, gen == self.generation else { return }
                    switch r2 {
                    case .failure(let e):
                        GvLog.log("flights: reading \(listPath) failed: \(e.localizedDescription)")
                        self.list(c, gen, dirs: rest)
                    case .success(let data):
                        let flights = GogglesFlightList.parse(data, count: 3)
                        GvLog.log("flights: \(flights.count) flight record(s) in \(dir) (\(data.count) B listing)")
                        if flights.isEmpty { self.list(c, gen, dirs: rest); return }
                        let old = self.rows
                        self.rows = flights.map { f in
                            if let r = old.first(where: { $0.flight == f && $0.state == .ready }),
                               FileManager.default.fileExists(atPath: self.localURL(f).path) { return r }
                            return Row(flight: f)
                        }
                        c.setKeepalive(true)
                        self.pull(0, c, gen, flag: 0x00)
                    }
                })
            }
        }
    }

    /// Pulls row `i`. Flag 00 asks for the file as it is stored; when the goggles refuse that, flag 04 (the encrypted export
    /// DJI Fly uses for the other logs) is tried once.
    private func pull(_ i: Int, _ c: GogglesFileClient, _ gen: Int, flag: UInt8) {
        guard gen == generation else { return }
        guard i < rows.count else { endPass(c, gen); return }
        if rows[i].state == .ready { pull(i + 1, c, gen, flag: 0x00); return }
        let f = rows[i].flight
        phase = .working("Pulling flight \(i + 1) of \(rows.count)...")
        rows[i].state = .pulling(0)
        c.read(path: f.path, flag: flag, to: localURL(f), progress: { [weak self] got, total in
            guard let self = self, gen == self.generation, i < self.rows.count, total > 0 else { return }
            self.rows[i].state = .pulling(Double(got) / Double(total))
        }, done: { [weak self] r in
            guard let self = self, gen == self.generation, i < self.rows.count else { return }
            switch r {
            case .success:
                do { self.rows[i].log = try FlightLog.parse([UInt8](Data(contentsOf: self.localURL(f)))) }
                catch { self.rows[i].parseError = error.localizedDescription }
                self.rows[i].state = .ready
                let h = GogglesFlightTrackDecoder.header(self.localURL(f))
                GvLog.log("flights: pulled \(f.id) flag=\(String(format: "%02x", flag)) \(f.size) B listed, header[\(h.count)]=\(GogglesFlightTrackDecoder.hex(h))")
                self.pull(i + 1, c, gen, flag: 0x00)
            case .failure(let e):
                GvLog.log("flights: \(f.id) flag=\(String(format: "%02x", flag)) failed: \(e.localizedDescription)")
                if flag == 0x00, let ge = e as? GogglesFileError, case .refused = ge {
                    self.pull(i, c, gen, flag: 0x04)
                    return
                }
                self.rows[i].state = .failed(e.localizedDescription)
                self.pull(i + 1, c, gen, flag: 0x00)
            }
        })
    }

    /// All rows were tried once. Missing ones are retried in a new export session, up to `maxAttempts` passes.
    private func endPass(_ c: GogglesFileClient, _ gen: Int) {
        guard gen == generation else { return }
        c.setKeepalive(false)
        c.stop()
        let got = rows.filter { $0.state == .ready }.count
        guard got < rows.count, attempt < Self.maxAttempts else {
            phase = .done
            GvLog.log("flights: sync done, \(got) of \(rows.count) after \(attempt) attempt(s)")
            prefetchKeys()
            return
        }
        attempt += 1
        GvLog.log("flights: \(got) of \(rows.count) pulled, attempt \(attempt) of \(Self.maxAttempts)")
        phase = .working("Got \(got) of \(rows.count), trying again (\(attempt)/\(Self.maxAttempts))...")
        let transport = c.transport
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self = self, gen == self.generation else { return }
            guard transport.hasLink else { self.fail(GogglesFileError.noLink, gen); return }
            let next = GogglesFileClient(transport: transport)
            self.client = next
            next.start()
            next.enterExport { [weak self] r in
                guard let self = self, gen == self.generation else { return }
                switch r {
                case .success:
                    next.setKeepalive(true)
                    self.pull(0, next, gen, flag: 0x00)
                case .failure(let e):
                    GvLog.log("flights: retry failed: \(e.localizedDescription)")
                    self.endPass(next, gen)
                }
            }
        }
    }

    /// Right after a sync, get and save the key of every pulled record (if there is internet), so it can be opened offline later.
    private func prefetchKeys() {
        let urls = rows.filter { $0.state == .ready && $0.log != nil }.map { localURL($0.flight) }
        DispatchQueue.global(qos: .utility).async {
            for u in urls {
                guard let data = try? Data(contentsOf: u), let log = try? FlightLog.parse([UInt8](data)) else { continue }
                DjiApi.fetchKeychains(apiKey: DjiApiKey.builtin, body: log.keychainRequestJson()) { result in
                    if case .failure(let e) = result { GvLog.log("flights: key not saved yet: \(e.localizedDescription)") }
                }
            }
        }
    }

    private func fail(_ e: Error, _ gen: Int) {
        guard gen == generation else { return }
        phase = .failed(e.localizedDescription)
        GvLog.log("flights: sync failed: \(e.localizedDescription)")
        client?.stop()
    }

    // MARK: map data

    func trackJSON(_ id: String) -> String { tracks[id] ?? "" }
}
