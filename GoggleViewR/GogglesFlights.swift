import CryptoKit
import Foundation

// v0.1.15 - "Goggles flights": list of the last 3 flights stored on the goggles, pulled over the DUML file
// service. Protocol notes (decoded from a USB capture of DJI Fly exporting the goggles' logs) are in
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
///   0xEA  export control   : payload 0A 01 01 = enter export mode (the answer carries the path of export_list.json),
///                            payload 0A 01 05 once a second while files are being read
///   0x2A  file service     : 08 <len> <path> 09 01 <flag>  read a file (flag 04 = the encrypted export DJI Fly asks for,
///                            flag 00 = the plain info JSON); the goggles answer with 01 <size> <name> (file info),
///                            then 04 <idx> <976 B> chunks, the phone acks progress with 00 <idx>, and the goggles end
///                            with 03 <md5 of the data>.
final class GogglesFileClient {
    static let phone: UInt8 = 0x0A
    static let goggles: UInt8 = 0x5D
    static let chunkSize = 976

    private let transport: AccessoryTransport
    private var seq: UInt16 = 0x2700
    private var tick: Timer?
    private var keepalive = false
    private var ownsTap = false
    private var lastKeepalive = Date.distantPast

    // enter-export state
    private var enterDone: ((Result<String, Error>) -> Void)?
    private var enterDeadline = Date.distantPast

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
        transport.onDumlTap = { [weak self] d in self?.handle(d) }
        ownsTap = true
        tick?.invalidate()
        tick = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in self?.onTick() }
    }

    func stop() {
        tick?.invalidate()
        tick = nil
        if ownsTap { transport.onDumlTap = nil; ownsTap = false }     // a newer client may own the tap by now
        keepalive = false
        if let o = op { op = nil; finish(o, .failure(GogglesFileError.cancelled)) }
        if let d = enterDone { enterDone = nil; d(.failure(GogglesFileError.cancelled)) }
    }

    func setKeepalive(_ on: Bool) { keepalive = on }

    // MARK: send helpers

    private func nextSeq() -> UInt16 { seq = seq &+ 1; return seq }

    @discardableResult
    private func send(type: UInt8, id: UInt8, payload: [UInt8], seq s: UInt16? = nil) -> Bool {
        let f = DumlBuilder.frame(src: Self.phone, dst: Self.goggles, seq: s ?? nextSeq(),
                                  type: type, set: 0, id: id, payload: payload)
        return transport.sendDuml(f)
    }

    // MARK: 1) enter export mode

    func enterExport(_ done: @escaping (Result<String, Error>) -> Void) {
        guard transport.hasLink else { done(.failure(GogglesFileError.noLink)); return }
        enterDone = done
        enterDeadline = Date().addingTimeInterval(6)
        if !send(type: 0x40, id: 0xEA, payload: [0x0A, 0x01, 0x01]) {
            enterDone = nil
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

    private func handle(_ data: Data) {
        guard let m = DumlMsg(data), m.src == Self.goggles, m.set == 0 else { return }

        if m.id == 0xEA {
            if m.type == 0xC0, let d = enterDone {
                enterDone = nil
                if let code = m.payload.first, code != 0 { d(.failure(GogglesFileError.refused(Int(code)))); return }
                var path = ""
                if m.payload.count > 5 {
                    let raw = m.payload[5...].prefix(while: { $0 != 0 })
                    path = String(decoding: raw, as: UTF8.self)
                }
                d(.success(path))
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
        if let d = enterDone, now > enterDeadline { enterDone = nil; d(.failure(GogglesFileError.timeout)) }
        if let o = op {
            if now.timeIntervalSince(o.lastRx) > 10 { fail(o, GogglesFileError.timeout); return }
            if o.phase == .data { ackProgress(o, force: false) }
        }
        if keepalive, now.timeIntervalSince(lastKeepalive) >= 1.0 {
            lastKeepalive = now
            send(type: 0x00, id: 0xEA, payload: [0x0A, 0x01, 0x05])
        }
    }
}

// MARK: - flight list (export_list.json)

struct GogglesFlight: Identifiable, Equatable {
    let id: String              // "0639-02"
    let path: String            // /blackbox/flight0639/flyctrl/FLY-0639-02.DAT
    let size: Int               // size on the goggles (the exported copy is a little bigger)
    let end: Date               // last write of the log = landing / power-off
    let start: Date?            // estimate: previous log of the same power-on, or the power-on time
    let isSession: Bool         // true = goggles session log (no per-flight log was available)

    var duration: TimeInterval? {
        guard let s = start, end > s else { return nil }
        return end.timeIntervalSince(s)
    }
}

enum GogglesFlightList {
    /// The newest `count` flights, newest first. `FLY-*.DAT` (module flyctrl) are the per-flight logs; when the goggles
    /// have none, the session logs (`GFLY-*.DAT`, module gls_flyctrl) are used instead.
    static func parse(_ data: Data, count: Int = 3) -> [GogglesFlight] {
        var d = data
        while let last = d.last, last == 0 { d.removeLast() }
        guard let root = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any],
              let logs = root["log_list"] as? [[String: Any]] else { return [] }

        var boots = [Int: Double]()
        for b in (root["boot_list"] as? [[String: Any]]) ?? [] {
            if let i = (b["boot_index"] as? NSNumber)?.intValue, let c = (b["ctime"] as? NSNumber)?.doubleValue {
                boots[i] = c
            }
        }

        struct Raw { let path: String; let size: Int; let mtime: Double; let boot: Int }
        func collect(_ module: String) -> [Raw] {
            var out = [Raw]()
            for e in logs {
                guard (e["module"] as? String) == module,
                      let path = e["path"] as? String,
                      let mtime = (e["mtime"] as? NSNumber)?.doubleValue,
                      mtime > 86400.0 * 366 else { continue }            // 1970 = clock not set yet
                out.append(Raw(path: path, size: (e["size"] as? NSNumber)?.intValue ?? 0, mtime: mtime,
                               boot: (e["boot_index"] as? NSNumber)?.intValue ?? -1))
            }
            return out.sorted { $0.mtime < $1.mtime }
        }

        var raws = collect("flyctrl")
        var session = false
        if raws.isEmpty { raws = collect("gls_flyctrl"); session = true }

        var flights = [GogglesFlight]()
        for (i, r) in raws.enumerated() {
            var start: Double? = nil
            if i > 0, raws[i - 1].boot == r.boot { start = raws[i - 1].mtime }
            else if let c = boots[r.boot] { start = c }
            let name = ((r.path as NSString).lastPathComponent as NSString).deletingPathExtension
            let id = name.split(separator: "-").dropFirst().joined(separator: "-")
            flights.append(GogglesFlight(id: id.isEmpty ? name : id, path: r.path, size: r.size,
                                         end: Date(timeIntervalSince1970: r.mtime),
                                         start: start.map { Date(timeIntervalSince1970: $0) },
                                         isSession: session))
        }
        return Array(flights.suffix(count).reversed())
    }
}

// MARK: - track decoder

struct GogglesFlightTrack {
    var points: [[Double]] = []        // [lat, lon]
    var note = ""
}

enum GogglesFlightTrackDecoder {
    /// Reads the coordinates of a pulled flight log.
    /// The goggles hand the logs out in DJI's encrypted export container ("LOGH" header, request flag 04, file names
    /// ending in .enc): there is nothing readable inside, so no coordinates can be taken from it. The map page then shows
    /// the note instead of a track. A decoder for a readable format would go here.
    static func decode(_ url: URL) -> GogglesFlightTrack {
        guard let h = try? FileHandle(forReadingFrom: url) else {
            return GogglesFlightTrack(points: [], note: "This flight has not been pulled from the goggles.")
        }
        defer { try? h.close() }
        let head = (try? h.read(upToCount: 4)) ?? Data()
        if head == Data("LOGH".utf8) {
            return GogglesFlightTrack(points: [], note: "The goggles export this log encrypted (DJI support format), so it holds no readable flight track.")
        }
        return GogglesFlightTrack(points: [], note: "This log format is not supported yet.")
    }
}

// MARK: - store (state of the list page)

final class GogglesFlightStore: ObservableObject {
    static let shared = GogglesFlightStore()

    enum Page: Equatable { case closed, list, map(String) }
    enum Phase: Equatable { case idle, working(String), done, failed(String) }
    enum RowState: Equatable { case waiting, pulling(Double), ready, failed(String) }

    struct Row: Identifiable, Equatable {
        let flight: GogglesFlight
        var state: RowState = .waiting
        var id: String { flight.id }
    }

    @Published var page: Page = .closed
    @Published var phase: Phase = .idle
    @Published var rows: [Row] = []

    private var client: GogglesFileClient?
    private var generation = 0

    /// Pulled logs live here until the app is closed.
    static var directory: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("GogglesFlights", isDirectory: true)
    }

    /// Deletes every pulled log (app exit, app start, Exit button).
    static func eraseAll() {
        try? FileManager.default.removeItem(at: directory)
    }

    func localURL(_ f: GogglesFlight) -> URL {
        Self.directory.appendingPathComponent(f.id + ".DAT.enc")
    }

    // MARK: pages

    func open(transport: AccessoryTransport) {
        page = .list
        sync(transport: transport)
    }

    func closeAll() {
        generation += 1
        client?.stop()
        client = nil
        page = .closed
    }

    func openMap(_ id: String) {
        guard let r = rows.first(where: { $0.id == id }), r.state == .ready else { return }
        page = .map(id)
    }

    func backToList() { page = .list }

    // MARK: sync

    func sync(transport: AccessoryTransport) {
        if case .working = phase { return }
        generation += 1
        let gen = generation
        client?.stop()
        Self.eraseAll()
        rows = []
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
            case .success(let path):
                GvLog.log("flights: export mode on, list at \(path)")
                self.phase = .working("Reading the flight list...")
                let listPath = path.isEmpty ? "/blackbox/info/export_list.json" : path
                c.read(path: listPath, flag: 0x00, padTo: 128, done: { [weak self] r2 in
                    guard let self = self, gen == self.generation else { return }
                    switch r2 {
                    case .failure(let e): self.fail(e, gen)
                    case .success(let data):
                        let flights = GogglesFlightList.parse(data, count: 3)
                        GvLog.log("flights: \(flights.count) flight(s) in export_list.json (\(data.count) B)")
                        if flights.isEmpty { self.phase = .failed("No flights stored on the goggles."); c.stop(); return }
                        self.rows = flights.map { Row(flight: $0) }
                        c.setKeepalive(true)
                        self.pull(0, c, gen)
                    }
                })
            }
        }
    }

    private func pull(_ i: Int, _ c: GogglesFileClient, _ gen: Int) {
        guard gen == generation else { return }
        guard i < rows.count else {
            phase = .done
            c.setKeepalive(false)
            c.stop()
            GvLog.log("flights: sync done")
            return
        }
        let f = rows[i].flight
        phase = .working("Pulling flight \(i + 1) of \(rows.count)...")
        rows[i].state = .pulling(0)
        c.read(path: f.path, flag: 0x04, to: localURL(f), progress: { [weak self] got, total in
            guard let self = self, gen == self.generation, i < self.rows.count, total > 0 else { return }
            self.rows[i].state = .pulling(Double(got) / Double(total))
        }, done: { [weak self] r in
            guard let self = self, gen == self.generation, i < self.rows.count else { return }
            switch r {
            case .success:
                self.rows[i].state = .ready
                GvLog.log("flights: pulled \(f.id)")
            case .failure(let e):
                self.rows[i].state = .failed(e.localizedDescription)
                GvLog.log("flights: \(f.id) failed: \(e.localizedDescription)")
            }
            self.pull(i + 1, c, gen)
        })
    }

    private func fail(_ e: Error, _ gen: Int) {
        guard gen == generation else { return }
        phase = .failed(e.localizedDescription)
        GvLog.log("flights: sync failed: \(e.localizedDescription)")
        client?.stop()
    }

    // MARK: map data

    func title(for f: GogglesFlight) -> String {
        let df = DateFormatter()
        df.dateStyle = .medium
        df.timeStyle = .short
        return df.string(from: f.end)
    }

    func trackJSON(_ id: String) -> String {
        guard let r = rows.first(where: { $0.id == id }) else { return "null" }
        let t = GogglesFlightTrackDecoder.decode(localURL(r.flight))
        let obj: [String: Any] = ["title": title(for: r.flight), "p": t.points, "h": NSNull(), "note": t.note]
        guard let d = try? JSONSerialization.data(withJSONObject: obj),
              let s = String(data: d, encoding: .utf8) else { return "null" }
        return s
    }
}
