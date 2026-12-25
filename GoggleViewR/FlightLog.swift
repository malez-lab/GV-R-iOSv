import CommonCrypto
import Foundation
import CryptoKit

// v0.1.15 - reads a DJI flight record (DJIFlightRecord_*.txt, format version 13 / 14) pulled from the goggles.
// Port of the log reader of the Android app (mod.gvflights.FlightLog / DjiApi). The records are scrambled (XOR) and the
// ones that carry the GPS track are AES-256-CBC encrypted; DJI hands out the keys through its Open API
// (POST https://dev.dji.com/openapi/v1/flight-records/keychains, header "Api-Key") when it is given the encrypted key blobs
// found in the record.
//
// Every read is bounds-checked: a damaged file gives an error, never a crash.

enum DjiApiKey {
    /// The DJI Open API (SDK) key of the app. Only sent to dev.dji.com.
    static let builtin = "71199ba0077867e7449b195dfda2483"
}

struct FlightLogError: Error, LocalizedError {
    let message: String
    init(_ m: String) { message = m }
    var errorDescription: String? { message }
}

final class FlightLog {
    /// feature point -> (iv, key)
    final class Keychain {
        var m = [Int: (iv: [UInt8], key: [UInt8])]()
    }

    let d: [UInt8]
    var version = 0
    var auxVersion = 0
    var department = 3
    var recordsOffset = 0
    // summary shown on the Flight Data cards (APK FlightLog, "details" block of the header)
    var startMs: UInt64 = 0
    var distanceM = 0.0
    var totalS = 0.0
    var maxH = 0.0
    var aircraft = ""

    private init(_ bytes: [UInt8]) { d = bytes }

    // MARK: byte readers (zero when out of range)

    static func u8(_ b: [UInt8], _ i: Int) -> Int { (i >= 0 && i < b.count) ? Int(b[i]) : 0 }
    static func u16(_ b: [UInt8], _ i: Int) -> Int { u8(b, i) | (u8(b, i + 1) << 8) }
    static func u32(_ b: [UInt8], _ i: Int) -> UInt64 { UInt64(u16(b, i)) | (UInt64(u16(b, i + 2)) << 16) }
    static func i16(_ b: [UInt8], _ i: Int) -> Int { Int(Int16(truncatingIfNeeded: u16(b, i))) }
    static func i64(_ b: [UInt8], _ i: Int) -> UInt64 { u32(b, i) | (u32(b, i + 4) << 32) }
    static func f64(_ b: [UInt8], _ i: Int) -> Double { Double(bitPattern: i64(b, i)) }
    static func f32(_ b: [UInt8], _ i: Int) -> Double { Double(Float(bitPattern: UInt32(truncatingIfNeeded: u32(b, i)))) }

    /// Java's Arrays.copyOfRange: the part past the end is zero filled.
    static func copyRange(_ b: [UInt8], _ from: Int, _ to: Int) -> [UInt8] {
        guard from >= 0, to >= from, to - from < 1 << 24 else { return [] }
        var out = [UInt8](repeating: 0, count: to - from)
        var k = from
        while k < to && k < b.count { out[k - from] = b[k]; k += 1 }
        return out
    }

    // MARK: record scrambling

    static let crcTable: [UInt64] = {
        var t = [UInt64](repeating: 0, count: 256)
        for i in 0..<256 {
            var j = UInt64(i)
            for _ in 0..<8 { j = (j & 1) != 0 ? (j >> 1) ^ 0x95AC9329AC4BC9B5 : j >> 1 }
            t[i] = j
        }
        return t
    }()

    static func crc64(_ start: UInt64, _ bytes: [UInt8]) -> UInt64 {
        var j = start
        for b in bytes { j = crcTable[Int((UInt64(b) ^ j) & 255)] ^ (j >> 8) }
        return j
    }

    /// The first byte of a record is the XOR key seed; the rest is XORed with a CRC-64 derived keystream.
    static func xorDecode(_ b: [UInt8], _ type: Int) -> [UInt8] {
        guard b.count >= 1 else { return b }
        let seed = Int(b[0])
        let start = UInt64((seed + type) & 255)
        let mul = UInt64(0x123456789ABCDEF0) &* UInt64(seed)
        var k8 = [UInt8](repeating: 0, count: 8)
        for i in 0..<8 { k8[i] = UInt8(truncatingIfNeeded: mul >> UInt64(i * 8)) }
        let crc = crc64(start, k8)
        var key = [UInt8](repeating: 0, count: 8)
        for i in 0..<8 { key[i] = UInt8(truncatingIfNeeded: crc >> UInt64(i * 8)) }
        var out = [UInt8](repeating: 0, count: b.count - 1)
        for i in 0..<out.count { out[i] = b[i + 1] ^ key[i % 8] }
        return out
    }

    /// Which DJI key set protects a record type.
    static func featurePoint(_ t: Int, _ ver: Int) -> Int {
        if t == 50 || t == 56 { return 8 }
        if t == 55 { return 15 }
        if t == 17 || t == 18 { return 2 }
        if [31, 32, 34, 35, 36, 38, 39].contains(t) { return 3 }
        if t == 21 { return 4 }
        if t >= 41 && t <= 48 { return 4 }
        if t == 49 { return 5 }
        if t == 62 { return 11 }
        if [5, 9, 10, 20, 24, 30, 54].contains(t) { return 7 }
        if ver >= 14 {
            if t == 3 { return 10 }
            if [4, 11, 29, 33].contains(t) { return 11 }
            if t == 25 { return 12 }
            if [7, 8, 22].contains(t) { return 13 }
            if [28, 51, 52].contains(t) { return 14 }
        }
        if t == 53 { return 9 }
        if [12, 16, 19, 22, 23, 26, 27, 28, 51, 52, 93, 102, 103, 113].contains(t) { return 6 }
        if [1, 2, 3, 4, 6, 7, 8, 11, 13, 14, 15, 25, 29, 33, 40, 58, 59, 63].contains(t) { return 1 }
        return 8
    }

    static func aesCbcDecrypt(_ data: [UInt8], key: [UInt8], iv: [UInt8]) -> [UInt8]? {
        guard key.count == 32, iv.count == 16, data.count >= 16, data.count % 16 == 0 else { return nil }
        var out = [UInt8](repeating: 0, count: data.count + 16)
        var moved = 0
        let status = out.withUnsafeMutableBytes { outPtr in
            data.withUnsafeBytes { inPtr in
                key.withUnsafeBytes { keyPtr in
                    iv.withUnsafeBytes { ivPtr in
                        CCCrypt(CCOperation(kCCDecrypt), CCAlgorithm(kCCAlgorithmAES), 0,
                                keyPtr.baseAddress, key.count, ivPtr.baseAddress,
                                inPtr.baseAddress, data.count, outPtr.baseAddress, outPtr.count, &moved)
                    }
                }
            }
        }
        guard status == Int32(kCCSuccess), moved == data.count else { return nil }
        return Array(out[0..<moved])
    }

    static func recordDecode(_ bytes: [UInt8], _ type: Int, _ ver: Int, _ kc: Keychain) -> [UInt8] {
        let x = xorDecode(bytes, type)
        let fp = featurePoint(type, ver)
        guard !kc.m.isEmpty, fp != 8, let kv = kc.m[fp] else { return x }
        let ct = x.isEmpty ? x : Array(x[0..<(x.count - 1)])
        guard ct.count >= 16, ct.count % 16 == 0, let plain = aesCbcDecrypt(ct, key: kv.key, iv: kv.iv) else { return x }
        // the next record of this feature point continues the CBC chain
        kc.m[fp] = (iv: Array(ct[(ct.count - 16)...]), key: kv.key)
        let n = Int(plain.last ?? 0)
        if n >= 1, n <= 16, n <= plain.count, plain[(plain.count - n)...].allSatisfy({ Int($0) == n }) {
            return Array(plain[0..<(plain.count - n)])
        }
        return plain
    }

    static func apiName(_ i: Int) -> String {
        let names = ["", "Base_1", "Vision_2", "Waypoint_3", "Agriculture_4", "AirLink_5", "AfterSales_6", "DJIFlyCustom_7",
                     "Plaintext_8", "FlightHub_9", "Gimbal_10", "RC_11", "Camera_12", "Battery_13", "FlySafe_14", "Security_15"]
        return "FR_Standardization_Feature_" + ((i < 1 || i > 15) ? "Unknown_\(i)" : names[i])
    }

    // MARK: header

    static func parse(_ bytes: [UInt8]) throws -> FlightLog {
        guard bytes.count >= 200 else { throw FlightLogError("file too small") }
        let f = FlightLog(bytes)
        f.version = u8(bytes, 10)
        if f.version < 13 { throw FlightLogError("flight record version \(f.version) is not supported (needs 13 or newer)") }
        let off = i64(bytes, 0)
        guard off < UInt64(bytes.count) else { throw FlightLogError("damaged flight record (records start past the end)") }
        f.recordsOffset = Int(off)
        let blockType = u8(bytes, 100)
        let blockLen = u16(bytes, 101)
        guard blockType == 0 else { throw FlightLogError("unexpected header block") }
        guard 103 + blockLen <= bytes.count else { throw FlightLogError("damaged flight record header") }
        let x = xorDecode(copyRange(bytes, 103, 103 + blockLen), 0)
        var info = copyRange(x, 3, max(3, u16(x, 1) + 3))
        if info.count < 400 { info += [UInt8](repeating: 0, count: 400 - info.count) }
        f.startMs = i64(info, 91)
        f.distanceM = f32(info, 115) * 1000.0
        f.totalS = Double(Int32(truncatingIfNeeded: u32(info, 119))) / 1000.0
        f.maxH = f32(info, 123)
        f.aircraft = String(decoding: info[280..<312].prefix(while: { $0 != 0 }), as: UTF8.self)
        let i = 100 + blockLen + 3
        if u8(bytes, i) == 1 {
            f.auxVersion = u16(bytes, i + 3)
            let dep = u8(bytes, i + 5)
            f.department = (dep < 1 || dep > 8) ? 3 : dep
        }
        return f
    }

    // MARK: the request for DJI: the encrypted key blobs of the record

    /// Walks the records; a record is `type | len16 | data | 0xFF`.
    private func forEachRecord(_ body: (Int, [UInt8]) -> Bool) {
        var i = recordsOffset
        let n = d.count
        while i + 4 <= n {
            let type = FlightLog.u8(d, i)
            let len = FlightLog.u16(d, i + 1)
            guard i + 3 + len <= n else { break }
            let rec = Array(d[(i + 3)..<min(n, i + 3 + len)])
            let marker = (i + 3 + len < n) ? FlightLog.u8(d, i + 3 + len) : 0
            i = i + 3 + len + 1
            if marker != 255 { break }
            if !body(type, rec) { break }
        }
    }

    func keychainRequestJson() -> String {
        var groups = [[String]]()
        var cur = [String]()
        forEachRecord { type, rec in
            if type == 56 {
                let x = FlightLog.xorDecode(rec, 56)
                let ct = FlightLog.copyRange(x, 4, FlightLog.u16(x, 2) + 4)
                cur.append("{\"featurePoint\":\"" + FlightLog.apiName(FlightLog.u16(x, 0)) + "\",\"aesCiphertext\":\""
                           + Data(ct).base64EncodedString() + "\"}")
            } else if type == 50 {
                groups.append(cur)
                cur = []
            }
            return true
        }
        groups.append(cur)
        let inner = groups.map { "[" + $0.joined(separator: ",") + "]" }.joined(separator: ",")
        return "{\"version\":\(auxVersion),\"department\":\(department),\"keychainsArray\":[\(inner)]}"
    }

    // MARK: the track

    /// GPS positions [lat, lon, altitude m, flight time s] of the flight. Positions with a good GPS fix are used when there are
    /// at least two of them, otherwise all positions.
    func track(_ keychains: [Keychain]) -> [[Double]] {
        var queue = keychains
        func nextChain() -> Keychain { queue.isEmpty ? Keychain() : queue.removeFirst() }
        var kc = nextChain()
        var all = [[Double]]()
        var good = [[Double]]()
        forEachRecord { type, rec in
            let r = FlightLog.recordDecode(rec, type, version, kc)
            if type == 1, r.count >= 44 {
                let lon = FlightLog.f64(r, 0) * 180.0 / Double.pi
                let lat = FlightLog.f64(r, 8) * 180.0 / Double.pi
                if lat.isFinite, lon.isFinite, !(lat == 0 && lon == 0), lat >= -90, lat <= 90, lon >= -180, lon <= 180 {
                    let p = [lat, lon, Double(FlightLog.i16(r, 16)) / 10.0, Double(FlightLog.u16(r, 42)) / 10.0]
                    all.append(p)
                    if (r[33] & 128) != 0 && ((Int(r[34]) & 60) >> 2) >= 3 { good.append(p) }
                }
            }
            if type == 50 { kc = nextChain() }
            return true
        }
        return good.count >= 2 ? good : all
    }

    /// `{"p":[[lat,lon],...],"h":<heading deg>,"z":17,"t":[s,...]}` - what the log map page (gvflight.html) loads.
    /// "t" (APK `TrackTime`) = the time of every position, used by the replay slider: epoch seconds when the record has a
    /// start time, otherwise the flight time.
    static func trackJSON(_ pts: [[Double]], startMs: UInt64 = 0) -> String {
        guard pts.count >= 2 else { return "" }
        let a = pts[max(0, pts.count - 4)]
        let b = pts[pts.count - 1]
        func rad(_ x: Double) -> Double { x * Double.pi / 180.0 }
        let dLon = rad(b[1] - a[1])
        let y = sin(dLon) * cos(rad(b[0]))
        let x = cos(rad(a[0])) * sin(rad(b[0])) - cos(dLon) * (sin(rad(a[0])) * cos(rad(b[0])))
        let heading = (atan2(y, x) * 180.0 / Double.pi + 360.0).truncatingRemainder(dividingBy: 360.0)
        let p = pts.map { "[\($0[0]),\($0[1])]" }.joined(separator: ",")
        let first = pts[0][3]
        let t = pts.map { startMs > 0 ? "\(Double(startMs) / 1000.0 + ($0[3] - first))" : "\($0[3])" }.joined(separator: ",")
        return "{\"p\":[\(p)],\"h\":\(heading),\"z\":17,\"t\":[\(t)]}"
    }
}

// MARK: - DJI Open API

enum DjiApi {
    static let url = URL(string: "https://dev.dji.com/openapi/v1/flight-records/keychains")!

    static func fetchKeychains(apiKey: String, body: String,
                               completion: @escaping (Result<[FlightLog.Keychain], Error>) -> Void) {
        // keys of a record never change: use the saved answer, so a record seen before opens without internet
        let saved = cacheURL(body)
        if let f = saved, let data = try? Data(contentsOf: f), let chains = try? parseKeychains(data) {
            DispatchQueue.main.async { completion(.success(chains)) }
            return
        }
        var req = URLRequest(url: url, timeoutInterval: 30)
        req.httpMethod = "POST"
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\"", with: "").replacingOccurrences(of: "'", with: "")
        req.setValue(key, forHTTPHeaderField: "Api-Key")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = Data(body.utf8)
        URLSession.shared.dataTask(with: req) { data, resp, err in
            func done(_ r: Result<[FlightLog.Keychain], Error>) { DispatchQueue.main.async { completion(r) } }
            if let e = err as NSError? {
                if e.domain == NSURLErrorDomain, [NSURLErrorNotConnectedToInternet, NSURLErrorTimedOut, NSURLErrorCannotFindHost,
                                                 NSURLErrorCannotConnectToHost, NSURLErrorNetworkConnectionLost].contains(e.code) {
                    done(.failure(FlightLogError("no internet connection to dev.dji.com")))
                } else {
                    done(.failure(FlightLogError(e.localizedDescription)))
                }
                return
            }
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if code == 403 { done(.failure(FlightLogError("DJI rejected the API key (403)"))); return }
            let bytes = data ?? Data()
            guard code == 200 else {
                let txt = String(decoding: bytes.prefix(160), as: UTF8.self)
                done(.failure(FlightLogError("DJI server answered \(code): \(txt)")))
                return
            }
            do {
                let out = try parseKeychains(bytes)
                // only an answer that really holds keys is worth keeping
                if let f = saved, out.contains(where: { !$0.m.isEmpty }) { try? bytes.write(to: f, options: .atomic) }
                done(.success(out))
            } catch {
                done(.failure(error))
            }
        }.resume()
    }

    /// Application Support/dji_keys/<SHA-256 of the request>. Not part of the "erased on exit" flight logs.
    private static func cacheURL(_ body: String) -> URL? {
        let fm = FileManager.default
        guard let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        let dir = base.appendingPathComponent("dji_keys", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let name = SHA256.hash(data: Data(body.utf8)).map { String(format: "%02x", $0) }.joined()
        return dir.appendingPathComponent(name + ".json")
    }

    private static func parseKeychains(_ bytes: Data) throws -> [FlightLog.Keychain] {
        guard let root = (try? JSONSerialization.jsonObject(with: bytes)) as? [String: Any] else {
            throw FlightLogError("DJI answered with something that is not JSON")
        }
        if let res = root["result"] as? [String: Any], let c = (res["code"] as? NSNumber)?.intValue, c != 0 {
            throw FlightLogError("DJI: " + ((res["msg"] as? String) ?? "error"))
        }
        var out = [FlightLog.Keychain]()
        for group in (root["data"] as? [[[String: Any]]]) ?? [] {
            let kc = FlightLog.Keychain()
            for e in group {
                let fpName = (e["featurePoint"] as? String) ?? ""
                let fp = Int(fpName.split(separator: "_").last ?? "") ?? 8
                let iv = Data(base64Encoded: (e["aesIv"] as? String) ?? "", options: .ignoreUnknownCharacters) ?? Data()
                let key = Data(base64Encoded: (e["aesKey"] as? String) ?? "", options: .ignoreUnknownCharacters) ?? Data()
                if iv.count == 16, key.count == 32 { kc.m[fp] = (iv: [UInt8](iv), key: [UInt8](key)) }
            }
            out.append(kc)
        }
        return out
    }
}
