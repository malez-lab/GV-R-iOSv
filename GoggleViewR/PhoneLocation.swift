import CoreLocation
import Foundation
import UIKit

/// Port of mod.goggleview.PhoneLoc. snapshot() -> "lat,lon,accuracy,heading,n"
/// (empty until a fix exists). Android used the location permission +
/// rotation/GPS bearing; iOS uses CoreLocation (location + compass heading).
final class PhoneLocation: NSObject, CLLocationManagerDelegate {
    static let shared = PhoneLocation()

    private let mgr = CLLocationManager()
    private var started = false
    /// APK `PhoneLoc.want`: the phone position is only used while the map is fullscreen.
    private var wanted = false
    /// Called after every new fix / compass reading, so the map does not wait for the 0.5 s state push.
    var onUpdate: (() -> Void)?
    private var hasFix = false
    private var lat = 0.0, lon = 0.0, acc = 0.0
    private var hdg = -1.0, gpsBrg = -1.0
    private var gpsBrgAt = Date.distantPast
    private var n = 0

    /// APK `PhoneLoc.fsChanged`. Main thread. Asks for permission the first time; leaving the fullscreen map
    /// stops GPS and compass.
    func setWanted(_ on: Bool) {
        guard on != wanted else { return }
        wanted = on
        if on {
            hdg = -1; gpsBrg = -1
            if !started {
                started = true
                mgr.delegate = self
                mgr.desiredAccuracy = kCLLocationAccuracyBest
                mgr.headingFilter = 1
                mgr.requestWhenInUseAuthorization()
            }
            updateHeadingOrientation()
            begin()
        } else {
            mgr.stopUpdatingLocation(); mgr.stopUpdatingHeading()
        }
    }

    /// The compass is measured from the top of the screen as it is held (APK remaps by display rotation).
    private func updateHeadingOrientation() {
        switch GvOrientation.scene?.interfaceOrientation {
        case .landscapeLeft: mgr.headingOrientation = .landscapeRight      // interface and device names are mirrored
        case .landscapeRight: mgr.headingOrientation = .landscapeLeft
        case .portraitUpsideDown: mgr.headingOrientation = .portraitUpsideDown
        default: mgr.headingOrientation = .portrait
        }
    }

    private func begin() {
        guard wanted else { return }
        switch mgr.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways:
            mgr.startUpdatingLocation()
            if CLLocationManager.headingAvailable() { mgr.startUpdatingHeading() }
        default: break
        }
    }

    /// APK `PhoneLoc.clear()`: forget the last fix (exit without a SAVED map).
    func clear() {
        hasFix = false; lat = 0; lon = 0; acc = 0; hdg = -1; gpsBrg = -1; n = 0
        if started { mgr.stopUpdatingLocation(); mgr.stopUpdatingHeading() }
    }

    func snapshot() -> String {
        guard wanted, hasFix else { return "" }
        var h = hdg
        if h < 0, Date().timeIntervalSince(gpsBrgAt) <= 5 { h = gpsBrg }
        return String(format: "%.7f,%.7f,%.1f,%.1f,%d", lat, lon, acc, h, n)
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) { begin() }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard wanted, let l = locations.last, l.horizontalAccuracy >= 0 else { return }
        lat = l.coordinate.latitude; lon = l.coordinate.longitude
        acc = l.horizontalAccuracy; hasFix = true; n += 1
        if l.course >= 0, l.speed >= 1.5 { gpsBrg = l.course; gpsBrgAt = Date() }
        onUpdate?()
    }

    func locationManager(_ manager: CLLocationManager, didUpdateHeading h: CLHeading) {
        hdg = h.trueHeading >= 0 ? h.trueHeading : h.magneticHeading
        updateHeadingOrientation()
        onUpdate?()
    }
}
