import Foundation

/// Port of the APK's camera-state parser (`a.g`, fed by `mod.goggleview.h.l`).
///
/// The goggles answer the camera requests of `LiveviewTrigger` with DUML frames of command set 0x02.
/// Each message carries a part of the camera state that the APK shows in the "CAMERA SETTINGS" box:
///
///   id 0x19 (25)  resolution code + fps code (2 or 3 bytes)
///   id 0x1f (31)  shutter mode (auto / manual)
///   id 0x29 (41)  shutter speed (denominator of 1/x)
///   id 0x2b (43)  ISO index (0 = auto)
///   id 0x81       full status block (>= 0x5b bytes), carries all of the above
///   id 0x80       two flags the APK keeps but never shows (not ported)
///
/// Missing / unknown values stay `nil` and print as "--", exactly like the APK. The payload starts at
/// byte 11 of the DUML frame and ends 2 bytes before the frame end (CRC16).
struct CameraState: Equatable {
    var resCode: Int?       // APK a.g field c
    var fpsCode: Int?       // field d
    var shutterMode: Int?   // field e: 0 or 1 = auto, 4 = manual
    var isoMode: Int?       // field f: 0 = auto (raw ISO index from the goggles)
    var isoValue: Int?      // field g
    var shutterDen: Int?    // field h: shutter is 1/shutterDen s

    var isEmpty: Bool {
        resCode == nil && fpsCode == nil && shutterMode == nil && isoMode == nil && isoValue == nil && shutterDen == nil
    }

    // MARK: tables (a.g$a, a.g.g, a.g.l)

    /// resolution code -> (width, height)
    static let resolutions: [Int: (w: Int, h: Int)] = [
        4: (1280, 720),     // 720p
        10: (1920, 1080),   // FHD 16:9
        45: (2688, 1512),   // 2.7K 16:9
        16: (3840, 2160),   // 4K 16:9
        98: (1440, 1080),   // FHD 4:3
        95: (2688, 2016),   // 2.7K 4:3
        103: (3840, 2880),  // 4K 4:3
    ]
    /// fps code -> frames per second
    static let fpsCodes: [Int: Int] = [3: 30, 5: 50, 6: 60, 7: 120, 10: 100]
    /// ISO index -> ISO value
    static let isoIndex: [Int: Int] = [
        1: 25, 2: 50, 3: 100, 4: 200, 5: 400, 6: 800, 7: 1600, 8: 3200, 9: 6400, 10: 12800, 11: 25600,
    ]

    // MARK: helpers (a.g.k / d / n / o / r / t)

    private static func validPair(_ res: Int, _ fps: Int) -> Bool { resolutions[res] != nil && fpsCodes[fps] != nil }

    private static func u16(_ p: [UInt8], _ o: Int) -> Int { Int(p[o]) | (Int(p[o + 1]) << 8) }

    /// 0x8000 flags a valid value in the low 15 bits, otherwise 0.
    private static func flagged(_ v: Int) -> Int { (v & 0x8000) != 0 ? (v & 0x7fff) : 0 }

    private static func positive(_ v: Int) -> Int? { flagged(v) > 0 ? flagged(v) : nil }

    /// Shutter denominator out of the 0x29 payload: four known layouts, tried in the APK's order.
    private static func shutterFromPayload(_ p: [UInt8]) -> Int? {
        let n = p.count
        if n >= 5, p[0] == 0, p[1] == 1 { return positive(u16(p, 2)) }
        if n >= 5, p[0] == 0, p[3] == 0, p[4] == 0 { return positive(u16(p, 1)) }
        if n >= 4, p[0] == 1 { return positive(u16(p, 1)) }
        if n >= 2 { return positive(u16(p, n - 2)) }
        return nil
    }

    /// Shutter mode out of the 0x1f payload: a 4 anywhere wins, else the first 0 / 1 byte.
    private static func shutterModeFromPayload(_ p: [UInt8]) -> Int? {
        var found: Int?
        var i = p.count - 1
        while i >= 0 {
            let b = Int(p[i])
            if b == 4 { return 4 }
            if b == 0 || b == 1 { found = b }
            i -= 1
        }
        return found
    }

    // MARK: feeding

    /// Feeds one command-set-2 message. `id` is the DUML command id, `p` the payload.
    /// Returns the updated state (unchanged when the payload is too short or has no usable value).
    func feeding(id: Int, payload p: [UInt8]) -> CameraState {
        var s = self
        switch id {
        case 0x19:                                   // resolution + fps
            guard p.count >= 2 else { return self }
            var pair: (Int, Int)?
            if p.count >= 3, Self.validPair(Int(p[1]), Int(p[2])) { pair = (Int(p[1]), Int(p[2])) }
            if pair == nil, Self.validPair(Int(p[0]), Int(p[1])) { pair = (Int(p[0]), Int(p[1])) }
            guard let pr = pair else { return self }
            s.resCode = pr.0; s.fpsCode = pr.1
        case 0x1f:                                   // shutter mode
            guard p.count >= 1, let m = Self.shutterModeFromPayload(p) else { return self }
            s.shutterMode = m
        case 0x29:                                   // shutter speed
            guard p.count >= 1 else { return self }
            if let d = Self.shutterFromPayload(p) { s.shutterDen = d }
        case 0x2b:                                   // ISO index
            guard p.count >= 1 else { return self }
            let idx = Int(p[p.count - 1])
            s.isoMode = idx
            if let v = Self.isoIndex[idx] { s.isoValue = v }
        case 0x81:                                   // full status block
            guard p.count >= 0x5b else { return self }
            let b28 = Int(p[0x28])
            let alt = Self.flagged(Self.u16(p, 2))
            if b28 > 0 { s.shutterDen = b28 } else if alt > 0 { s.shutterDen = alt }
            let idx = Int(p[5])
            let raw = Self.u16(p, 0x2b)
            if raw > 0 {
                s.isoValue = raw
            } else if let v = Self.isoIndex[idx] ?? isoValue {
                s.isoValue = v
            } else {
                return self                          // the APK throws here and keeps the old state
            }
            var rf = (Int(p[0xd]), Int(p[0xe]))
            if !Self.validPair(rf.0, rf.1) { rf = (Int(p[0xe]), Int(p[0xf])) }
            if Self.validPair(rf.0, rf.1) { s.resCode = rf.0; s.fpsCode = rf.1 }
            let mode = Int(p[0x14])
            if shutterMode == nil, mode == 0 || mode == 1 || mode == 4 { s.shutterMode = mode }   // sticky, like the APK
            s.isoMode = idx
        default:
            return self
        }
        return s
    }

    // MARK: text (a.g.s / m / u), same strings as the APK

    /// Short names for the panel only. The text sent over RTMP keeps WxH: the receiver reads the aspect ratio from it.
    static func displayText(_ s: String) -> String {
        [("1920x1080", "1080p"), ("1440x1080", "1080p"), ("2688x1512", "2.7K"), ("2688x2016", "2.7K"), ("3840x2160", "4K"), ("3840x2880", "4K"), ("1280x720", "720p")]
            .reduce(s) { $0.replacingOccurrences(of: $1.0, with: $1.1) }
    }

    var resolutionText: String {
        guard let r = resCode, let res = Self.resolutions[r] else { return "Resolution: --" }
        var t = "\(res.w)x\(res.h)"
        if let f = fpsCode, let fps = Self.fpsCodes[f] { t += " \(fps)fps" }
        return "Resolution: " + t
    }

    var isoText: String {
        let v = isoValue ?? 0
        if isoMode == 0 { return v > 0 ? "ISO: Auto (\(v))" : "ISO: Auto" }
        return v > 0 ? "ISO: \(v)" : "ISO: --"
    }

    var shutterText: String {
        let d = shutterDen ?? 0
        if shutterMode == 0 || shutterMode == 1 { return d > 0 ? "Shutter: Auto (1/\(d))" : "Shutter: Auto" }
        return d > 0 ? "Shutter: 1/\(d)" : "Shutter: --"
    }

    /// The three lines of the panel's "CAMERA SETTINGS" box (APK `GvrHome.camText`); empty until the goggles answered.
    var text: String { isEmpty ? "" : [resolutionText, isoText, shutterText].joined(separator: "\n") }
}
