import ExternalAccessory
import Foundation

/// Port of the APK's `mod.goggleview.i` (goggles model table + detection).
///
/// The APK finds the goggles model in two ways and shows it as `Source: <model>`:
///   1. `i.b`  - accessory identity text (manufacturer + model + description + version, upper-cased)
///               is searched for the model's aliases (`MainActivity.H0`).
///   2. `i.a`  - the DUML bytes coming from the goggles are scanned (case-insensitive) for the same
///               aliases; when a model shows up it replaces the one from step 1 (`h.q` -> `MainActivity.G`).
/// If nothing matches the label stays the generic "DJI Goggles" (`MainActivity.I0` fallback).
enum GogglesModel {
    /// Shown when the model is not known (same string as the APK fallback).
    static let generic = "DJI Goggles"

    /// Row = [display name, alias, alias, ...]. Order and aliases are copied from the APK table `i.a`.
    static let table: [[String]] = [
        ["DJI Goggles 3",           "ZV902", "GOGGLES 3", "GOGGLES3"],
        ["DJI Goggles Integra",     "ZV901", "INTEGRA"],
        ["DJI Goggles 2",           "ZV900", "GOGGLES 2", "GOGGLES2"],
        ["DJI Goggles N3",          "ZV300", "GOGGLES N3", "GOGGLESN3"],
        ["DJI FPV Goggles V2",      "GP150", "FPV GOGGLES V2", "GOGGLES V2"],
        ["DJI FPV Goggles V1",      "GL150", "FPV GOGGLES V1", "GOGGLES V1"],
        ["DJI Goggles FPV Racer",   "GL170", "FPV RACER"],
        ["DJI Goggles Racing Edition", "GL811", "RACING EDITION"],
    ]

    /// APK `i.b`: model name for an identity text, or nil.
    static func fromText(_ text: String) -> String? {
        let t = text.uppercased()
        guard !t.isEmpty else { return nil }
        for row in table {
            for alias in row.dropFirst() where t.contains(alias) { return row[0] }
        }
        return nil
    }

    /// APK `MainActivity.H0` + `i.b`: manufacturer / model / name / revisions of the MFi accessory.
    /// "_" is treated as a space so names like "DJI_GOGGLES_3" still match.
    static func fromAccessory(_ a: EAAccessory) -> String? {
        let text = [a.manufacturer, a.modelNumber, a.name, a.firmwareRevision, a.hardwareRevision]
            .joined(separator: " ")
            .replacingOccurrences(of: "_", with: " ")
        return fromText(text)
    }

    /// APK `i.a`: scans raw bytes (DUML frames) for an alias, case-insensitive, first position wins.
    static func fromBytes(_ bytes: [UInt8]) -> String? {
        guard !bytes.isEmpty else { return nil }
        let aliases = table.map { row in (row[0], row.dropFirst().map { Array($0.utf8) }) }
        for p in 0..<bytes.count {
            for (name, list) in aliases {
                for a in list where p + a.count <= bytes.count {
                    var ok = true
                    for j in 0..<a.count {
                        var c = bytes[p + j]
                        if c >= 0x61 && c <= 0x7A { c -= 0x20 }
                        if c != a[j] { ok = false; break }
                    }
                    if ok { return name }
                }
            }
        }
        return nil
    }
}
