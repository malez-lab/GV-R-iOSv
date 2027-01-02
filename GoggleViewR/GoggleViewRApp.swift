import AVFoundation
import CoreImage
import CoreImage.CIFilterBuiltins
import SwiftUI
import CoreMotion
import UIKit
import UIKit.UIGestureRecognizerSubclass
import WebKit

enum ActiveSheet: Identifiable {
    case donate, qr(String), share(URL)
    var id: String {
        switch self {
        case .donate: return "donate"
        case .qr(let s): return "qr:\(s)"
        case .share(let u): return "share:\(u.path)"
        }
    }
}

struct AlertInfo: Identifiable {
    let id = UUID()
    let title: String, message: String
    var url: URL?
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil
}

/// Thread-safe text cache read by the RTMP sender thread.
private final class TextCache {
    private let l = NSLock()
    private var _cam = "", _gps = ""
    var cam: String { get { l.lock(); defer { l.unlock() }; return _cam } set { l.lock(); _cam = newValue; l.unlock() } }
    var gps: String { get { l.lock(); defer { l.unlock() }; return _gps } set { l.lock(); _gps = newValue; l.unlock() } }
}

/// Fullscreen video asks for landscape (APK: SCREEN_ORIENTATION_SENSOR_LANDSCAPE), leaving frees it again.
/// Needs iOS 16+ (requestGeometryUpdate); on iOS 15 the video still goes fullscreen, rotate the phone by hand.
/// Orientation control. The mask is what `GvAppDelegate` reports to UIKit, so while the video is fullscreen the phone
/// can only be landscape, also on iOS 15 (where `requestGeometryUpdate` does not exist) and when it is held upright.
/// APK `GvrDbl.toggle`: fullscreen -> `setRequestedOrientation(6)` (sensor landscape); `GvrFsBtn.ori()`: lock -> 14 (locked
/// to the current orientation); leaving fullscreen -> -1 (unspecified).
enum GvOrientation {
    static var mask: UIInterfaceOrientationMask = .allButUpsideDown
    private static var inFullscreen = false
    private static var before: UIInterfaceOrientation = .portrait   // what the screen showed before fullscreen video
    private static var unlock: DispatchWorkItem?                    // pending "free again" after turning back to portrait

    private static let motion = CMMotionManager()
    private static var side: UIInterfaceOrientation = .landscapeRight   // landscape side of the fullscreen video

    static var scene: UIWindowScene? {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
    }

    /// `fullscreen` true = landscape only, turning between the two sides by the motion sensor (`followSensor`), or
    /// (lock) only the side it is in right now.
    /// false = back to what the screen showed before fullscreen, then free again. Allowing portrait is not enough: iOS
    /// keeps the forced landscape as long as it is still allowed, so portrait needs portrait-only for a moment.
    /// `UIDevice.current.orientation` is not asked here: forcing the rotation can overwrite it with landscape.
    static func update(fullscreen: Bool, lock: Bool) {
        var target: UIInterfaceOrientation = .portrait
        unlock?.cancel()
        unlock = nil
        let entering = fullscreen && !inFullscreen
        if entering { before = scene?.interfaceOrientation ?? .portrait }
        inFullscreen = fullscreen
        if !fullscreen {
            mask = before.isLandscape ? .allButUpsideDown : .portrait
            GvLog.log("rotate: leave fullscreen, before=\(before.rawValue) now=\(scene?.interfaceOrientation.rawValue ?? 0) device=\(UIDevice.current.orientation.rawValue)")
        } else {
            let cur = scene?.interfaceOrientation ?? .portrait
            if cur.isLandscape && (lock || entering) { side = cur }
            mask = UIInterfaceOrientationMask(rawValue: 1 << UInt(side.rawValue))   // one side: we do the turning
            target = side
        }
        if fullscreen && !lock { followSensor() } else { motion.stopAccelerometerUpdates() }
        if #available(iOS 16.0, *) {
            scene?.windows.first?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
            scene?.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { error in
                GvLog.log("rotate: refused, \(error.localizedDescription)")
            }
        } else {
            let cur = scene?.interfaceOrientation ?? .portrait
            if !mask.contains(UIInterfaceOrientationMask(rawValue: 1 << UInt(cur.rawValue))) {      // only turn when the current side is not allowed
                // setting the value it already has does nothing, so clear it first
                UIDevice.current.setValue(UIInterfaceOrientation.unknown.rawValue, forKey: "orientation")
                UIDevice.current.setValue(target.rawValue, forKey: "orientation")
            }
            UIViewController.attemptRotationToDeviceOrientation()
        }
        if !fullscreen && mask == .portrait { unlockLater() }
    }

    /// iOS does not auto-rotate while Portrait Orientation Lock is on, so fullscreen video reads gravity itself.
    /// Only the two landscape sides; held upright or lying flat keeps the current one.
    private static func followSensor() {
        guard motion.isAccelerometerAvailable, !motion.isAccelerometerActive else { return }
        motion.accelerometerUpdateInterval = 0.2
        motion.startAccelerometerUpdates(to: .main) { data, _ in
            guard inFullscreen, motion.isAccelerometerActive, let g = data?.acceleration,
                  abs(g.x) > 0.6, abs(g.x) > abs(g.y) else { return }
            // gravity towards the phone's left edge = device landscapeLeft = interface landscapeRight
            let want: UIInterfaceOrientation = g.x < 0 ? .landscapeRight : .landscapeLeft
            guard want != side else { return }
            side = want
            update(fullscreen: true, lock: false)
        }
    }

    /// The turn back to portrait is done: allow landscape again, so turning the phone works as usual.
    private static func unlockLater() {
        let w = DispatchWorkItem {
            GvLog.log("rotate: after 1 s now=\(scene?.interfaceOrientation.rawValue ?? 0)")
            mask = .allButUpsideDown
            if #available(iOS 16.0, *) {
                scene?.windows.first?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
            } else {
                UIViewController.attemptRotationToDeviceOrientation()
            }
        }
        unlock = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0, execute: w)
    }

    static var safeInsets: UIEdgeInsets {
        scene?.windows.first(where: { $0.isKeyWindow })?.safeAreaInsets ?? .zero
    }
}

final class GvAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        GvOrientation.mask
    }

    /// v0.1.15: logs pulled from the goggles are erased when the app is closed.
    func applicationWillTerminate(_ application: UIApplication) {
        GogglesFlightStore.eraseAll()
    }
}

final class ViewModel: ObservableObject {
    // UI state (mirrors GvrHome: head / stage / lower, `hid`, `full`)
    @Published var full = false
    @Published var headHidden = false
    @Published var mapIn = false           // false = map still outside (app start, rotation), it then slides in
    private var launchHold = Date.distantPast   // app start in WebRTC mode: the map waits for the TV power-on

    private(set) var rotating = false      // between the start and the end of a screen rotation
    private var mapInWork: DispatchWorkItem?

    /// The screen starts to turn. UIKit animates every view from its old frame and opacity to the new ones, so the map
    /// was seen crossing the screen for a moment. It is taken off at once (UIKit `isHidden`, which is not animated).
    func rotationBegan(toPortrait: Bool, coordinator: UIViewControllerTransitionCoordinator) {
        rotating = true
        mapInWork?.cancel()
        // landscape -> portrait without a video feed: a picture of the map box stays on screen, turns with the phone
        // into the feed area, then slides out to the right. With a feed there is no slide out: the portrait map slides in, and only one map may move.
        mapGhost?.removeFromSuperview(); mapGhost = nil
        leavingMap?.removeFromSuperview()
        if toPortrait, !hasVideo, landscape, mapSplit, wmode, mapIn, !mapFs, !videoFs, !full,
           let web = mapWeb, !web.isHidden, let win = web.window, let shot = web.snapshotView(afterScreenUpdates: false) {
            shot.frame = web.convert(web.bounds, to: win)
            shot.isUserInteractionEnabled = false
            mapGhost = shot
            leavingMap = shot
            win.addSubview(shot)                   // on top of the real map before that one is hidden: no gap
            let target = portraitMapFrame(shot.frame.size, in: win)
            coordinator.animate(alongsideTransition: { _ in shot.frame = target }, completion: nil)
        }
        guard !mapFs else { return }               // the fullscreen map simply turns with the screen
        mapWeb?.isHidden = true
        var still = Transaction(); still.disablesAnimations = true
        withTransaction(still) { mapIn = false }
    }

    /// The turn is done: the map is put back outside its place and slides in (portrait and landscape).
    func rotationEnded() {
        rotating = false
        mapWeb?.isHidden = false
        let leaving = mapGhost != nil
        slideMapOut()
        slideMapIn(after: leaving ? 0.85 : 0.05)
        nudgeMap()
    }

    private var mapGhost: UIView?
    private weak var leavingMap: UIView?  // the picture of the map that is leaving (turning or sliding out)
    private var portraitStage = CGRect.zero   // last video feed area seen in portrait
    var stageFrame = CGRect.zero {            // video feed area in window coordinates
        didSet {
            guard let win = mapWeb?.window, win.bounds.height > win.bounds.width,
                  stageFrame.width == win.bounds.width, stageFrame.height > 0, !videoFs, !full else { return }
            portraitStage = stageFrame
        }
    }

    /// Where the leaving map ends the turn: same top and height as the portrait video feed area, against its right edge.
    private func portraitMapFrame(_ box: CGSize, in win: UIWindow) -> CGRect {
        let w = min(win.bounds.width, win.bounds.height), h = max(win.bounds.width, win.bounds.height)
        var area = portraitStage
        if area.width != w {                   // not seen in portrait yet (app opened in landscape): work it out
            let i = win.safeAreaInsets
            let top = max(i.top, i.left, i.right, 20)      // the notch side becomes the top
            area = CGRect(x: 0, y: top + 64, width: w, height: min(w * 9 / 16, (h - top) / 2))
        }
        guard box.height > 0 else { return area }
        let width = min(area.width, box.width * area.height / box.height)
        return CGRect(x: area.maxX - width, y: area.minY, width: width, height: area.height)
    }

    private func slideMapOut() {
        guard let shot = mapGhost, let win = shot.window else { mapGhost?.removeFromSuperview(); mapGhost = nil; return }
        mapGhost = nil
        // the move is a transform, so the picture is not laid out again while it glides
        let distance = win.bounds.width - shot.frame.minX
        UIView.animate(withDuration: 0.7, delay: 0.1, options: .curveEaseInOut,
                       animations: { shot.transform = CGAffineTransform(translationX: distance, y: 0) },
                       completion: { _ in shot.removeFromSuperview() })
    }

    private func slideMapIn(after delay: Double) {
        mapInWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            withAnimation(.easeInOut(duration: 0.45)) { self?.mapIn = true }
            self?.nudgeMap()
        }
        mapInWork = work
        // whoever asks during the app start (rotation, orientation change), the TV power-on finishes first
        let wait = max(delay, launchHold.timeIntervalSinceNow)
        DispatchQueue.main.asyncAfter(deadline: .now() + wait, execute: work)
    }

    /// App start: the video area is 100 % first, then the map slides in (after the TV in WebRTC mode). Does not
    /// depend on the orientation being known yet.
    func launchMap() {
        if wmode { playTv(true); launchHold = Date().addingTimeInterval(1.4) }
        slideMapIn(after: 0.05)
    }

    /// Map Overlay already on: replay its slide-in (switch to WebRTC, app start).
    func replayMap(after delay: Double = 0.05) {
        // Landscape only: in portrait the stacked map slides with the video feed, a second slide would show it twice.
        guard mapSplit, landscape else { return }
        var still = Transaction(); still.disablesAnimations = true
        withTransaction(still) { mapIn = false }        // no slide out: it is simply not there yet
        slideMapIn(after: delay)
    }
    @Published var headMenu = false        // mode option open: the head view overlaps the video
    @Published var videoFs = false          // double-tap on the live video -> fullscreen video (APK GvrDbl)
    @Published var arrowState = 0           // chevron that brings the hidden head bar back (APK GvrArrow.state): 0 gone, 1 sliding in / holding, 2 sliding out
    @Published var arrowAtRest = false      // false = parked above the screen edge and transparent, true = in place (APK translationY / alpha)
    @Published var landscape = false
    // fullscreen video buttons (APK GvrFsBtn / GvrFsIcon / a.a.mode)
    @Published var fsCrop = 0               // APK a.a.mode: 0 = whole picture, 1 = 4:3 filled to 16:9, 2 = 16:9 forced + 4/3 zoom
    @Published var fsLock = false           // APK GvrFsBtn.lock: orientation locked to the current landscape side
    @Published var fsFloat = false          // floating map over the fullscreen video (APK GvMap.floatOn)
    @Published var fsBar = false            // the two-button bar is shown (hides 3 s after the last button press)
    var videoSize = CGSize.zero             // APK a.a.a / b: size of the live picture
    private var barWork: DispatchWorkItem?
    private var cropTaps = 0
    private var cropTapT = Date.distantPast
    @Published var hasVideo = false {
        didSet { if hasVideo { leavingMap?.removeFromSuperview() } }   // feed arrives mid slide: drop the leaving map
    }
    @Published var mapSplit = UserDefaults.standard.bool(forKey: "map_split") {
        didSet { ClipRecorder.shared.active = mapSplit || mapFs }     // 28 s clip is recorded while the map is on
    }
    @Published var mapFs = false {
        didSet {
            ClipRecorder.shared.active = mapSplit || mapFs
            if !mapFs { ReplayPopup.closeAll() }          // the replay popup only lives in the fullscreen map
            PhoneLocation.shared.setWanted(mapFs)         // APK `PhoneLoc.fsChanged`
        }
    }
    @Published var toast: String?
    @Published var portBtn = false
    @Published var wmode = UserDefaults.standard.bool(forKey: "wmode")
    @Published var tv: TvFx?                // TV power on / off running over the live feed area
    @Published var sheet: ActiveSheet?
    @Published var alertInfo: AlertInfo?

    // link state
    private(set) var status = "Starting..."
    private(set) var size = ""
    private(set) var mbps = 0.0
    private(set) var fps = 0.0
    private var picSamples = [(t: Date, n: Int)]()
    private var duml = DumlStats()
    private var wifiOn = false
    private var wifiBytes = 0
    private var lastUsb = Date.distantPast
    /// Goggles model (APK `MainActivity.K`): from the accessory identity, then from DUML bytes. nil = unknown.
    private var gogglesModel: String?
    private var tickCount = 0

    let transport = AccessoryTransport()
    let pipeline = H264Pipeline()
    weak var mapWeb: MapWebView?

    // Portrait map slot (APK `GvrStack` / `GvMap.sync`): the map sits under the video, scrolls with the lower panel.
    weak var lowerWeb: WKWebView?
    @Published var lowerScrollY: CGFloat = 0
    @Published var slotTop: CGFloat = 16        // top of the panel's #mapslot spacer inside the lower page (CSS px)
    var mapSlotPts = 0
    private var scrollObs: NSKeyValueObservation?

    func attachLower(_ wv: WKWebView) {
        lowerWeb = wv
        scrollObs = wv.scrollView.observe(\.contentOffset, options: [.new]) { [weak self] sv, _ in
            let y = max(0, sv.contentOffset.y)
            DispatchQueue.main.async { if self?.lowerScrollY != y { self?.lowerScrollY = y } }
        }
    }

    /// Height (pt) of the spacer the lower panel keeps free for the map (APK `GvrStack.slot` -> `G.mapSlot()`).
    func setMapSlot(_ n: Int) {
        guard n != mapSlotPts else { return }
        mapSlotPts = n
        let js = "window.__setGS&&window.__setGS({mapSlot:\(n)});window.gvSlotUpd&&window.gvSlotUpd()"
        for p in panels { p.v?.evaluateJavaScript(js) }
        refreshSlotTop()
    }

    func refreshSlotTop() {
        let js = "(function(){var e=document.getElementById('mapslot');if(!e||e.style.display==='none')return -1;return e.getBoundingClientRect().top+(window.pageYOffset||0);})()"
        for d in [0.1, 0.6] {
            DispatchQueue.main.asyncAfter(deadline: .now() + d) { [weak self] in
                self?.lowerWeb?.evaluateJavaScript(js) { r, _ in
                    if let t = (r as? NSNumber)?.doubleValue, t >= 0 { self?.slotTop = CGFloat(t) }
                }
            }
        }
    }

    private var panels = [WeakWeb]()
    private var lastBytes = 0
    private var lastTick = Date()
    private var timer: Timer?
    private let cache = TextCache()
    private struct WeakWeb { weak var v: WKWebView? }

    init() {
        transport.onStatus = { [weak self] s in
            // The "No MFi accessory connected...", "Opened <protocols> on <name> (<model>)" and
            // "USB rx[...] ... trigger sent=... failed=..." lines are not shown (still logged).
            self?.status = (s.hasPrefix("No MFi accessory connected") || s.hasPrefix("Opened ") || s.hasPrefix("USB rx[")) ? "" : s
            GvLog.log("usb: " + s)
        }
        transport.onData = { [weak self] data in
            guard let self = self else { return }
            self.lastUsb = Date()
            self.pipeline.feed(data)      // clean H.264 only: StreamDemux already removed DUML / wrapper bytes
        }
        // Complete DUML frames (any channel, wrapped or bare) for camera / GPS parsing.
        transport.onModel = { [weak self] m in self?.gogglesModel = m }
        transport.onAux = { [weak self] data in
            guard let self = self else { return }
            // Same as APK `h.k` -> `i.a` -> `h.q`: a model name found in the DUML bytes replaces the current one.
            if let m = GogglesModel.fromBytes([UInt8](data)), m != self.gogglesModel {
                self.gogglesModel = m
                GvLog.log("usb: goggles model from DUML = \(m)")
            }
            DumlProbe.scan(data, into: &self.duml)
        }
        // Link dropped: forget SPS/PPS and partial pictures so the next connection starts on a clean IDR.
        // The APK also clears its camera state here (h.o()).
        transport.onReset = { [weak self] in self?.pipeline.reset(); self?.duml.camera = CameraState(); self?.gogglesModel = nil }
        transport.onDiag = { [weak self] in
            guard let self = self else { return }
            GvLog.log("video: " + self.pipeline.summary + " duml crc8=\(self.duml.crc8Ok) crc16=\(self.duml.crc16Ok) cand=\(self.duml.candidates)")
        }
        pipeline.onSize = { [weak self] w, h in self?.size = "\(w)x\(h)"; self?.videoSize = CGSize(width: w, height: h) }
        // SAVE MAP also saves the last 28 s of video (APK GvRec): every picture goes to the recorder while the map is on.
        pipeline.onPicture = { sb, key in ClipRecorder.shared.feed(sb, key: key) }
        ClipRecorder.shared.onMessage = { [weak self] m in self?.showToast(m) }
        // Goggles 3 Wi-Fi link (WifiRx). USB wins when both are present so the streams never interleave.
        WifiRx.shared.onFrame = { [weak self] frame in
            guard let self = self, Date().timeIntervalSince(self.lastUsb) > 2 else { return }
            self.wifiBytes += frame.count
            self.pipeline.feed(frame)
        }
        WifiRx.shared.onStatus = { [weak self] ok in
            DispatchQueue.main.async { self?.wifiOn = ok }
            GvLog.log("wifi: link \(ok ? "receiving video" : "lost")")
        }
        pipeline.onNal = { type, nal in
            RtmpClient.shared.feed(type: type, nal: nal)
            WebRtcBroadcaster.shared.feed(type: type, nal: nal)
        }
        WebRtcBroadcaster.shared.parameterSets = { [weak self] in self?.pipeline.parameterSets() ?? (nil, nil) }
        let c = cache
        RtmpClient.shared.camProvider = { c.cam }
        RtmpClient.shared.gpsProvider = { c.gps }
    }

    func register(_ w: WKWebView) { panels.append(WeakWeb(v: w)) }

    func start() {
        GogglesFlightStore.eraseAll()          // v0.1.15: leftovers of a run that was killed instead of closed
        ClipRecorder.shared.active = mapSplit || mapFs
        // compass / GPS go to the map as they arrive (the page turns the dot every 60 ms)
        PhoneLocation.shared.onUpdate = { [weak self] in
            guard let self = self, let m = self.mapWeb,
                  let json = self.jsonString(["phone": PhoneLocation.shared.snapshot()]) else { return }
            m.evaluateJavaScript("window.__gvSet&&window.__gvSet(\(json))")
        }
        KeepAlive.shared.start()
        transport.start()
        WifiRx.shared.start()
        RtmpClient.shared.restore()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            self?.tick()
        }
    }

    // MARK: fullscreen video (APK GvrDbl) / head-bar arrow (APK GvrArrow)

    private var arrowWork: DispatchWorkItem?

    /// Double-tap on the live video: fullscreen <-> main menu.
    func toggleVideoFs() {
        guard !mapFs else { return }
        let on = !videoFs
        // from portrait the screen also rotates, so wait for that before animating
        if on {
            GvAnim.run(.zoomIn, settle: landscape ? 0.15 : 0.5) { setVideoFs(true) }
        } else {
            GvAnim.degrow { [weak self] in self?.setVideoFs(false) }   // shrinks first, then the screen turns back
        }
    }

    /// Swipe left to right over the fullscreen video (also over the floating map) = back to the main menu.
    func swipeBack() {
        guard videoFs, !mapFs, alertInfo == nil, GogglesFlightStore.shared.page == .closed else { return }
        toggleVideoFs()
    }

    func setVideoFs(_ on: Bool) {
        guard videoFs != on else { return }
        videoFs = on
        hideArrowNow()
        if on {
            fsBar = true; armFsBar()
        } else {                                  // APK GvrFsBtn.show(false): bar hidden, crop and lock reset
            barWork?.cancel(); setFloat(false); fsBar = false; fsCrop = 0; fsLock = false; cropTaps = 0
        }
        GvOrientation.update(fullscreen: on, lock: fsLock)   // like the APK: fullscreen video = landscape only
    }

    /// APK `GvrFsBtn.arm`: the bar hides 3 s after the last press.
    func armFsBar() {
        barWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.fsBar = false }
        barWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0, execute: w)
    }

    /// APK `GvrFsBtn.poke`: a touch while the bar is hidden brings it back.
    func pokeFsBar() {
        guard videoFs, !fsBar else { return }
        fsBar = true
        armFsBar()
    }

    /// APK `GvrFsBtn.crop` ("4:3 to 16:9" button).
    func tapCrop() {
        armFsBar()
        if fsCrop != 0 { fsCrop = 0; cropTaps = 0; return }
        // APK a.a.kind(): 1 when the picture is wider than 14:9, i.e. it already is 16:9
        let wide = videoSize.width * 9 > videoSize.height * 14
        if !wide { fsCrop = 1; cropTaps = 0; return }
        let now = Date()
        if now.timeIntervalSince(cropTapT) > 2 { cropTaps = 0 }
        cropTapT = now
        cropTaps += 1
        if cropTaps >= 3 {
            cropTaps = 0
            alertInfo = AlertInfo(title: "Warning",
                                  message: "Live feed already in 16:9 ratio, turn off the Camera View Recording\nSettings > Camera > Advanced Camera Settings",
                                  actionTitle: "FORCE IT", action: { [weak self] in self?.fsCrop = 2 })
        }
    }

    /// APK `GvMap.toggleFloat`: the floating map button.
    func tapFloat() {
        armFsBar()
        setFloat(!fsFloat)
    }

    func setFloat(_ on: Bool) {
        guard fsFloat != on else { return }
        fsFloat = on
        mapWeb?.evaluateJavaScript("window.gvFloat&&window.gvFloat(\(on))")
    }

    /// APK `GvrFsBtn` lock icon.
    func tapLock() {
        armFsBar()
        fsLock.toggle()
        GvOrientation.update(fullscreen: videoFs, lock: fsLock)
    }

    /// APK `GvrArrow.show`: landscape + head bar hidden -> the down chevron slides in from the top edge
    /// (0.9 s, decelerate), stays 2.5 s, then slides back up and fades (0.9 s, accelerate).
    /// Called when the head bar is hidden and on a finger drag of more than 20 pt anywhere on the screen (`GvTouchWatch`).
    func showArrow() {
        guard landscape, headHidden, !full, !videoFs, !mapFs else { hideArrowNow(); return }
        if arrowState == 1 { return }                       // APK: already sliding in / holding
        arrowWork?.cancel()
        arrowState = 1
        var t = Transaction(); t.disablesAnimations = true  // start from the parked position, also when it was sliding out
        withTransaction(t) { arrowAtRest = false }
        DispatchQueue.main.async { [weak self] in
            withAnimation(.easeOut(duration: 0.9)) { self?.arrowAtRest = true }
        }
        let hold = DispatchWorkItem { [weak self] in self?.slideArrowOut() }
        arrowWork = hold
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9 + 2.5, execute: hold)
    }

    private func slideArrowOut() {
        guard arrowState == 1 else { return }
        arrowState = 2
        withAnimation(.easeIn(duration: 0.9)) { arrowAtRest = false }
        let end = DispatchWorkItem { [weak self] in
            guard let self = self, self.arrowState == 2 else { return }
            self.arrowState = 0
        }
        arrowWork = end
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9, execute: end)
    }

    /// APK `GvrArrow.hideNow`.
    func hideArrowNow() {
        arrowWork?.cancel()
        arrowState = 0
        var t = Transaction(); t.disablesAnimations = true
        withTransaction(t) { arrowAtRest = false }
    }

    /// The map web view is 1 pt high and transparent while the map is off (portrait slot), and WebKit does not always
    /// re-layout / repaint it when it grows. Without this the portrait map stayed black until fullscreen and back.
    /// Called when the map's size or visibility changes: layout pass + `gvRelayout()` in the page, a few times.
    func nudgeMap() {
        for d in [0.05, 0.3, 0.8] {
            DispatchQueue.main.asyncAfter(deadline: .now() + d) { [weak self] in
                guard let m = self?.mapWeb else { return }
                m.setNeedsLayout(); m.layoutIfNeeded()
                m.evaluateJavaScript("window.dispatchEvent(new Event('resize'));window.gvRelayout&&window.gvRelayout()")
            }
        }
    }

    /// The stage height changes when the head bar is hidden / shown. SwiftUI resizes the video view and the web views,
    /// but they do not always pick the new size up until the next rotation, so nudge them: a layout pass and a
    /// `resize` event for the pages (map box, radar, lower panel), now and once more shortly after.
    func relayoutSoon() {
        for d in [0.05, 0.35, 0.55] {
            DispatchQueue.main.asyncAfter(deadline: .now() + d) { [weak self] in
                guard let self = self else { return }
                let js = "window.dispatchEvent(new Event('resize'))"
                for p in self.panels { p.v?.setNeedsLayout(); p.v?.evaluateJavaScript(js) }
                self.mapWeb?.setNeedsLayout()
                self.mapWeb?.evaluateJavaScript(js)
                for sc in UIApplication.shared.connectedScenes {
                    for w in (sc as? UIWindowScene)?.windows ?? [] { w.setNeedsLayout(); w.layoutIfNeeded() }
                }
            }
        }
    }

    /// Tells the panel pages the orientation right away.
    func pushLand() {
        let js = "window.__setGS&&window.__setGS({land:\(landscape)});window.dispatchEvent(new Event('resize'))"
        for p in panels { p.v?.evaluateJavaScript(js) }
    }

    private var toastWork: DispatchWorkItem?

    /// Short message at the bottom (APK Toast).
    func showToast(_ m: String) {
        toast = m
        toastWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.toast = nil }
        toastWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: w)
    }

    /// APK `addForSave` + `takeLog`: close the flight pages and hand the track to the live map, which holds it on screen
    /// (fullscreen) until SAVE MAP or DISCARD.
    func addFlightForSave(_ json: String) {
        GvAnim.run(.forward, settle: 0.3) { GogglesFlightStore.shared.closeAll() }
        guard !json.isEmpty, let d = try? JSONSerialization.data(withJSONObject: [json]),
              let arr = String(data: d, encoding: .utf8) else { return }
        mapWeb?.evaluateJavaScript("window.__gvSet&&window.__gvSet({pending:\(arr)[0]})")
    }

    /// APK `GvrArrow.click`: the chevron was tapped -> head bar back, stage back to its normal height.
    func showHead() {
        hideArrowNow()
        headHidden = false
    }

    // MARK: map / dialogs / update check (Bridge actions)

    func toggleMapSplit() {
        mapSplit.toggle()
        UserDefaults.standard.set(mapSplit, forKey: "map_split")
        if !mapSplit { mapFs = false }
        // APK `GvMap.toggle`: a map that is switched on jumps to the newest position recorded while it was hidden
        let snap = mapSplit ? "window.gvSnapTR&&window.gvSnapTR();" : ""
        mapWeb?.evaluateJavaScript("window.__gvSet&&window.__gvSet({split:\(mapSplit)});\(snap)window.gvSplit&&window.gvSplit(\(mapSplit))")
    }

    /// WebRTC mode switches on like a TV, leaving it switches off.
    func playTv(_ on: Bool) {
        let fx = TvFx(on: on, start: Date())
        tv = fx
        DispatchQueue.main.asyncAfter(deadline: .now() + fx.duration) { [weak self] in
            if self?.tv?.start == fx.start { self?.tv = nil }
        }
    }

    func setWmode(_ on: Bool) {
        if wmode != on { playTv(on) }
        if on && !wmode { replayMap(after: 1.4) }      // once the TV has powered on
        wmode = on
        UserDefaults.standard.set(on, forKey: "wmode")
        // Leaving WebRTC mode turns WebRTC completely off (server, viewers, decoder, libwebrtc), it must not keep
        // running behind the RTMP scanner page.
        if !on { WebRtcBroadcaster.shared.stop() }
    }

    func openMapFs() {
        GvAnim.run(.forward, settle: 0.3) {
            mapWeb?.evaluateJavaScript("window.gvOpenFs&&window.gvOpenFs()")
        }
    }

    private var exiting = false

    /// Exit button (left of About). APK `RepPop.exitClean`: while the map is SAVED nothing is deleted. Otherwise the
    /// GPS position (goggles `DumlProbe` and phone `PhoneLoc`) and the 28 s clip are wiped before the app closes.
    func exitApp(from point: CGPoint? = nil) {
        guard !exiting else { return }
        exiting = true
        let saved = !(UserDefaults.standard.string(forKey: "gvmap_saved") ?? "").isEmpty
        if saved {
            GvLog.log("exit: map is SAVED, GPS position and 28 s clip kept")
        } else {
            duml = DumlStats()
            PhoneLocation.shared.clear()
            mapWeb?.evaluateJavaScript("window.__gvSet&&window.__gvSet({pos:'',phone:''})")
            ClipRecorder.shared.purgeOnExit()
            GvLog.log("exit: map not SAVED, GPS position and 28 s clip deleted")
        }
        GogglesFlightStore.shared.closeAll()
        GogglesFlightStore.eraseAll()          // v0.1.15: pulled goggles logs are always erased on exit
        transport.stop()
        WebRtcBroadcaster.shared.stop()
        GvAnim.suck(into: point) { exit(0) }
    }

    func saveLog() {
        if let url = GvLog.shared.save() { sheet = .share(url) }
        else { alertInfo = AlertInfo(title: "Log", message: "Could not write the log file.") }
    }

    // MARK: text blocks shown in the panel ("LIVE STREAM" / "CAMERA SETTINGS")

    /// APK MainActivity.gvrText(0): status, `V1()` ("Stream: WxH" / "Bitrate: x.x Mbps") and `x0()` ("FPS: x.x fps").
    private func videoText() -> String {
        let sz = size.isEmpty ? "--" : size
        let br = mbps > 0 ? String(format: "Bitrate: %.1f Mbps", mbps) : "Bitrate: --"
        let fp = hasVideo ? String(format: "FPS: %.1f fps", fps) : "FPS: --"
        return [status, "Stream: " + sz, br, fp].filter { !$0.isEmpty }.joined(separator: "\n")
    }

    /// APK GvrHome.camText(): Resolution / ISO / Shutter lines decoded from the goggles' camera messages.
    private func camText() -> String { duml.camera.text }

    /// Pictures per second over the last ~1 s (APK c$a.b(), the display frame counter).
    private func updateFps(now: Date) {
        let n = pipeline.pictureCount
        picSamples.append((now, n))
        while picSamples.count > 2, now.timeIntervalSince(picSamples[1].t) >= 1.0 { picSamples.removeFirst() }
        if let f = picSamples.first, now.timeIntervalSince(f.t) >= 0.5 {
            fps = max(0, Double(n - f.n) / now.timeIntervalSince(f.t))
        }
    }

    private func jsonString(_ o: [String: Any]) -> String? {
        guard let data = try? JSONSerialization.data(withJSONObject: o) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private func tick() {
        let now = Date()
        let dt = now.timeIntervalSince(lastTick)
        let total = transport.totalBytes + wifiBytes
        let delta = total - lastBytes
        lastBytes = total; lastTick = now
        mbps = dt > 0 ? Double(delta) * 8 / dt / 1_000_000 : 0
        let receiving = delta > 0 && !size.isEmpty
        if receiving != hasVideo { hasVideo = receiving }
        updateFps(now: now)
        if !receiving { fps = 0 }

        let cam = camText()
        let pos = duml.positions > 0 ? String(format: "%.7f,%.7f,%d", duml.lat, duml.lon, duml.positions) : ""
        cache.cam = cam; cache.gps = pos

        // APK `MainActivity.I0`: "Source: " + detected model, or "DJI Goggles" when unknown.
        let usbSource = "Source: " + (gogglesModel ?? GogglesModel.generic)
        // v0.1.15: the model is shown as soon as the goggles are detected (accessory open or model known), even with no live video.
        let detected = gogglesModel != nil || transport.hasLink
        let state: [String: Any] = [
            "source": receiving ? (Date().timeIntervalSince(lastUsb) <= 2 ? usbSource : (wifiOn ? "Source: DJI Goggles 3 (Wi-Fi)" : usbSource)) : (detected ? usbSource : "Source: None"),
            "video": videoText(),
            "cam": CameraState.displayText(cam),
            "land": landscape,
            "port": RtmpClient.shared.port,
            "logOn": UserDefaults.standard.bool(forKey: "log"),
            "info": RtmpClient.shared.info(),
            "portBtn": portBtn,
            "mapSplit": mapSplit,
            "mapSlot": mapSlotPts,
            "wmode": wmode,
            "wstate": WebRtcBroadcaster.shared.wstate,
            "wstat": WebRtcBroadcaster.shared.wstat,
            "wbr": WebRtcBroadcaster.shared.wbr,
        ]
        panels.removeAll { $0.v == nil }
        if let json = jsonString(state) {
            for p in panels { p.v?.evaluateJavaScript("window.__setGS&&window.__setGS(\(json))") }
        }
        tickCount += 1
        if tickCount % 4 == 0 {
            mapWeb?.evaluateJavaScript("window.gvSplit&&window.gvSplit(\(mapSplit))")
        }
        if let m = mapWeb, let json = jsonString(["phone": PhoneLocation.shared.snapshot(), "pos": pos, "split": mapSplit,
                                         "clip": ClipRecorder.shared.hasClip, "live": ClipRecorder.shared.isLive]) {
            m.evaluateJavaScript("window.__gvSet&&window.__gvSet(\(json))")
        }
    }
}

final class DisplayView: UIView {
    override class var layerClass: AnyClass { AVSampleBufferDisplayLayer.self }
    var displayLayer: AVSampleBufferDisplayLayer { layer as! AVSampleBufferDisplayLayer }
}

struct VideoView: UIViewRepresentable {
    let pipeline: H264Pipeline
    var fill = false        // APK a.a.mode != 0: the picture covers the 16:9 box (edges cropped)
    func makeUIView(context: Context) -> DisplayView {
        let v = DisplayView()
        v.clipsToBounds = true
        v.backgroundColor = .black
        v.displayLayer.videoGravity = .resizeAspect
        pipeline.layer = v.displayLayer
        return v
    }
    func updateUIView(_ uiView: DisplayView, context: Context) {
        uiView.displayLayer.videoGravity = fill ? .resizeAspectFill : .resizeAspect
        uiView.setNeedsLayout()
    }
}

struct ShareSheet: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }
    func updateUIViewController(_ c: UIActivityViewController, context: Context) {}
}

/// DonateDialog: shows the QRIS code bundled with the APK.
struct DonateView: View {
    var onClose: () -> Void
    var body: some View {
        VStack(spacing: 16) {
            Text("Support GoggleView R").font(.headline)
            if let p = Bundle.main.path(forResource: "donate_qris", ofType: "png", inDirectory: "Web"),
               let img = UIImage(contentsOfFile: p) {
                Image(uiImage: img).resizable().scaledToFit().padding(8).background(Color.white).cornerRadius(18)
            }
            Button("Close") { onClose() }
        }
        .padding()
    }
}

/// The WebRTC address QR pop up, built exactly like DonateView: title, QR on a white rounded card, Close.
struct QrDialog: View {
    let text: String
    var onClose: () -> Void
    var body: some View {
        VStack(spacing: 16) {
            Text("WebRTC Address").font(.headline)
            if let img = Self.qrImage(text) {
                Image(uiImage: img).interpolation(.none).resizable().scaledToFit().padding(8).background(Color.white).cornerRadius(18)
            }
            Text(text).font(.footnote).foregroundColor(.secondary).multilineTextAlignment(.center)
            Text("Scan on the same Wi-Fi").font(.footnote).foregroundColor(.secondary)
            Button("Close") { onClose() }
        }
        .padding()
    }

    /// QR code of `s` as a crisp bitmap (CoreImage), 10 pixels per module.
    static func qrImage(_ s: String) -> UIImage? {
        let f = CIFilter.qrCodeGenerator()
        f.message = Data(s.utf8)
        f.correctionLevel = "M"
        guard let out = f.outputImage else { return nil }
        let big = out.transformed(by: CGAffineTransform(scaleX: 10, y: 10))
        guard let cg = CIContext().createCGImage(big, from: big.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}

/// GvrQr: qr-popup.html renders the QR for `?u=<text>`.
struct QrView: UIViewRepresentable {
    let text: String
    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        let ucc = WKUserContentController()
        ucc.addUserScript(PressFX.script())
        cfg.userContentController = ucc
        let wv = WKWebView(frame: .zero, configuration: cfg)
        wv.isOpaque = false
        wv.backgroundColor = .black
        PressFX.lockZoom(wv)
        if let page = Bundle.main.url(forResource: "qr-popup", withExtension: "html", subdirectory: "Web"),
           var c = URLComponents(url: page, resolvingAgainstBaseURL: false) {
            c.queryItems = [URLQueryItem(name: "u", value: text)]
            if let url = c.url { wv.loadFileURL(url, allowingReadAccessTo: page.deletingLastPathComponent()) }
        }
        return wv
    }
    func updateUIView(_ v: WKWebView, context: Context) {}
}

/// Same stacking as GvrHome.wrap(): head panel (100), 16:9 stage with the radar
/// over the video, then the scrolling lower panel. The map (gvmap.html) floats
/// over the stage; "split" gives it its own band above the lower panel and
/// "open" makes it fullscreen.
/// "Waiting for Video Feed..." with the dots running every 400 ms (same look as `#wfeed` in rtmpc-panel.html:
/// 20 px, bold, centred, in the radar's orange). Shown in WebRTC mode while there is no video.
struct WaitingFeedView: View {
    // Mirrors the APK's native TextView: "Waiting for Video Feed..." orange (0xFFFFA400),
    // bold 28, centered, max 2 lines, 16 padding, black background + black shadow.
    // The three dots blink (transparent, so the text never shifts) every 400 ms.
    var body: some View {
        TimelineView(.periodic(from: Date(), by: 0.4)) { ctx in
            let n = Int(ctx.date.timeIntervalSinceReferenceDate / 0.4) % 4
            let org = Color(red: 1, green: 164.0 / 255.0, blue: 0)
            let dots = Text(".").foregroundColor(org.opacity(n >= 1 ? 1 : 0))
                + Text(".").foregroundColor(org.opacity(n >= 2 ? 1 : 0))
                + Text(".").foregroundColor(org.opacity(n >= 3 ? 1 : 0))
            ZStack {
                Color.black
                (Text("Waiting for Video Feed").foregroundColor(org) + dots)
                    .font(.system(size: 28, weight: .bold))
                    .shadow(color: .black, radius: 8)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.5)
                    .padding(16)
            }
        }
        .allowsHitTesting(false)
    }
}

struct TvFx {
    let on: Bool
    let start: Date
    var duration: Double { on ? 1.4 : 0.9 }
}

/// Old TV tube. On: a dot stretches to a line, the line opens into the picture, the white glow fades.
/// Off: the picture squeezes to a line, the line to a dot, the dot fades.
struct TvTube: View {
    let fx: TvFx

    var body: some View {
        GeometryReader { geo in
            TimelineView(.animation) { ctx in
                let t = min(1, max(0, ctx.date.timeIntervalSince(fx.start) / fx.duration))
                let s = shape(t)
                ZStack {
                    Color.black
                    WaitingFeedView().scaleEffect(x: s.x, y: s.y)
                    Rectangle()
                        .fill(Color.white.opacity(s.glow))
                        .frame(width: geo.size.width * s.x, height: max(3, geo.size.height * s.y))
                        .shadow(color: Color.white.opacity(s.glow), radius: 12)
                }
            }
        }
        .allowsHitTesting(false)
    }

    private func shape(_ t: Double) -> (x: CGFloat, y: CGFloat, glow: Double) {
        func part(_ a: Double, _ b: Double) -> Double { min(1, max(0, (t - a) / (b - a))) }
        if fx.on {
            let w = part(0.05, 0.3), h = part(0.3, 0.6)
            return (CGFloat(max(0.01, w)), CGFloat(max(0.008, h * h)), t < 0.05 ? 0 : 1 - part(0.35, 1))
        }
        let h = 1 - part(0, 0.4), w = 1 - part(0.4, 0.7)
        return (CGFloat(max(0.01, w)), CGFloat(max(0.008, h * h)), part(0, 0.3) * (1 - part(0.7, 1)))
    }
}

/// APK `GvrArrow.make`: three points (18,15.45) (32,29.46) (46,15.45) in a 64x44 box, an orange (#FFA400) round-capped
/// stroke of 6.1 with a 2.1 wide transparent line cut out of its middle, so the chevron looks hollow.
struct ArrowDownShape: View {
    private var path: Path {
        var p = Path()
        p.move(to: CGPoint(x: 18, y: 15.45))
        p.addLine(to: CGPoint(x: 32, y: 29.46))
        p.addLine(to: CGPoint(x: 46, y: 15.45))
        return p
    }
    var body: some View {
        ZStack {
            path.stroke(Color(red: 1, green: 164.0 / 255.0, blue: 0),
                        style: StrokeStyle(lineWidth: 6.1, lineCap: .round, lineJoin: .round))
            path.stroke(Color.black, style: StrokeStyle(lineWidth: 2.1, lineCap: .round, lineJoin: .round))
                .blendMode(.destinationOut)
        }
        .compositingGroup()
    }
}

/// APK `GvrDbl` hands every touch of the activity to `GvrArrow.touch`: finger down arms it, and the first move that
/// travels more than 20 dp (|dx| + |dy|) calls `show`. This is the iOS equivalent: a recognizer on the window that
/// never takes over a touch (it only watches), so it also sees drags over the web views and the video.
final class GvTouchWatcher: UIGestureRecognizer, UIGestureRecognizerDelegate {
    private let onDrag: () -> Void
    private let onTouch: (() -> Void)?
    private let onSwipeRight: (() -> Void)?
    private var swipeArmed = false              // one finger, so far a candidate for "swipe right = back"
    private var began: TimeInterval = 0
    private var start = CGPoint.zero
    private var armed = false

    init(onDrag: @escaping () -> Void, onTouch: (() -> Void)? = nil, onSwipeRight: (() -> Void)? = nil) {
        self.onDrag = onDrag
        self.onTouch = onTouch
        self.onSwipeRight = onSwipeRight
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
        delegate = self
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        onTouch?()
        if let t = touches.first {
            start = t.location(in: nil); armed = true
            began = t.timestamp
            swipeArmed = (event.allTouches?.count ?? 1) == 1     // a pinch is never a swipe
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard armed, let t = touches.first else { return }
        let p = t.location(in: nil)
        if abs(p.x - start.x) + abs(p.y - start.y) > 20 {
            armed = false
            onDrag()
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        if swipeArmed, let t = touches.first {
            let p = t.location(in: nil)
            let dx = p.x - start.x, dy = p.y - start.y
            // left to right, clearly sideways, and quick: a slow drag does nothing
            if dx > 100 && dx > 2 * abs(dy) && t.timestamp - began < 0.8 { onSwipeRight?() }
        }
        armed = false; swipeArmed = false; state = .failed
    }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { armed = false; swipeArmed = false; state = .failed }

    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
}

enum GvTouchWatch {
    private static var installed = false

    static func install(_ onDrag: @escaping () -> Void, onTouch: (() -> Void)? = nil, onSwipeRight: (() -> Void)? = nil) {
        guard !installed else { return }
        DispatchQueue.main.async {
            let win = UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .flatMap { $0.windows }
                .first { $0.isKeyWindow }
            guard let w = win else { return }
            w.addGestureRecognizer(GvTouchWatcher(onDrag: onDrag, onTouch: onTouch, onSwipeRight: onSwipeRight))
            installed = true
        }
    }
}

/// Reports the start and the end of a screen rotation. SwiftUI only shows the new size, which is too late to hide
/// something before UIKit's rotation animation.
struct RotationWatch: UIViewControllerRepresentable {
    let onBegin: (Bool, UIViewControllerTransitionCoordinator) -> Void          // true = turning to portrait
    let onEnd: () -> Void

    final class Controller: UIViewController {
        var onBegin: ((Bool, UIViewControllerTransitionCoordinator) -> Void)?
        var onEnd: (() -> Void)?
        override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
            super.viewWillTransition(to: size, with: coordinator)
            onBegin?(size.height > size.width, coordinator)
            let end = onEnd
            coordinator.animate(alongsideTransition: nil) { _ in end?() }
        }
    }

    func makeUIViewController(context: Context) -> Controller {
        let c = Controller()
        c.view.isUserInteractionEnabled = false
        c.view.backgroundColor = .clear
        return c
    }
    func updateUIViewController(_ c: Controller, context: Context) {
        c.onBegin = onBegin
        c.onEnd = onEnd
    }
}

/// A shape that is just a fixed rectangle in the parent's coordinate space (used to clip the stacked map).
struct RectShape: Shape {
    let rect: CGRect
    func path(in _: CGRect) -> Path { Path(rect) }
}

/// APK `GvrFsBtn` bar: pill "4:3 to 16:9" (13 sp bold white, 44 dp high) and the 44 dp round lock icon, 8 dp apart.
/// Colours: idle 0xCCFF9800, active (crop on / locked) 0xFFE65100.
struct FsBar: View {
    @ObservedObject var vm: ViewModel
    private static let idle = Color(red: 1.0, green: 0x98 / 255.0, blue: 0, opacity: 0xCC / 255.0)
    private static let active = Color(red: 0xE6 / 255.0, green: 0x51 / 255.0, blue: 0)

    private func icon(_ on: Bool) -> UIImage? {
        Bundle.main.path(forResource: on ? "lock_on" : "lock_off", ofType: "png", inDirectory: "Web")
            .flatMap { UIImage(contentsOfFile: $0) }
    }

    var body: some View {
        HStack(spacing: 8) {
            Button { vm.tapCrop() } label: {
                Text("4:3 to 16:9")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(.white)
                    .lineLimit(1)
                    .padding(.horizontal, 12)
                    .frame(height: 44)
                    .background(Capsule().fill(vm.fsCrop != 0 ? Self.active : Self.idle))
            }
            .buttonStyle(.plain)
            Button { vm.tapFloat() } label: {
                Group {
                    if let img = Bundle.main.path(forResource: "gv_map", ofType: "png", inDirectory: "Web")
                        .flatMap({ UIImage(contentsOfFile: $0) }) {
                        Image(uiImage: img).renderingMode(.template).resizable().scaledToFit().padding(8)
                    } else { Image(systemName: "mappin.and.ellipse") }
                }
                .foregroundColor(.white)
                .frame(width: 44, height: 44)
                .background(Circle().fill(vm.fsFloat ? Self.active : Self.idle))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Map Overlay")
            Button { vm.tapLock() } label: {
                Group {
                    if let img = icon(vm.fsLock) { Image(uiImage: img).resizable().scaledToFit().padding(8) }
                    else { Image(systemName: vm.fsLock ? "lock.fill" : "lock.open.fill").foregroundColor(.white) }
                }
                .frame(width: 44, height: 44)
                .background(Circle().fill(vm.fsLock ? Self.active : Self.idle))
            }
            .buttonStyle(.plain)
        }
    }
}

struct ContentView: View {
    @StateObject private var vm = ViewModel()
    @ObservedObject private var flights = GogglesFlightStore.shared

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let land = w > h
            let base = min(w * 9 / 16, h / 2)
            let stageH = (vm.headHidden && land) ? min(w * 9 / 16, h * 3 / 4) : base
            let vfs = vm.videoFs
            let showHead = !vm.full && !(land && vm.headHidden) && !vfs
            let headH: CGFloat = showHead ? 64 : 0
            let stageShown: CGFloat = vfs ? h : (vm.full ? 0 : stageH)
            let cropOn = vfs && vm.fsCrop != 0
            let fsBw = min(w, h * 16 / 9)
            let fsBox = CGSize(width: fsBw, height: fsBw * 9 / 16)
            // APK 0.1.20: the zoomed picture may use the whole screen width, not only the 16:9 box
            let cropW: CGFloat = min(fsBox.width * (vm.fsCrop == 2 ? 4.0 / 3.0 : 1.0), w)
            // Android GvMap: hidden unless the "Map Overlay" switch is on; when on it is a box on the
            // right 35% of the video stage (portrait: only while a video feed exists). WebRTC mode only: the RTMP
            // scanner never shows the box (the fullscreen map from OPEN works in both modes).
            let floating = vfs && vm.fsFloat && !vm.mapFs      // floating map over the fullscreen video
            let mapShown = vm.mapFs || floating || (vm.mapSplit && vm.wmode && !vm.full && !vfs && (land || vm.hasVideo))   // not in fullscreen video
            // Landscape + map box on: the video is split with the map - it lives in the left 65 % and is
            // centred there; nothing of it is covered.
            let mapHere = vm.mapFs || (mapShown && vm.mapIn && (!land || vm.landscape))   // no one-frame flash on turning      // false = still outside, about to slide in
            let videoW: CGFloat = (land && mapHere && !vm.mapFs && !vfs) ? w * 0.65 : w
            // Portrait + Map Overlay: like the APK (`GvrStack`) the map is NOT split with the video. It is a full-width box
            // right under the video, min(video height, 30 % of the screen) high, inside the lower panel (which keeps a
            // spacer of that height free) and it scrolls with that panel.
            let stacked = !land && !vm.mapFs && !floating
            let fullSlot = min(stageH, h * 0.3)
            let slotH: CGFloat = (stacked && mapShown) ? fullSlot : 0
            let lowerTop = headH + stageShown
            // floating map: the web view is exactly the box (top left), the video around it keeps its taps
            let floatW: CGFloat = max(150, (max(w, h) * 417 / 1920).rounded())
            let floatH: CGFloat = max(130, (min(w, h) * 379 / 1200).rounded())
            let mapRect: CGRect = floating ? CGRect(x: 0, y: 0, width: floatW, height: floatH) : vm.mapFs
                ? CGRect(x: 0, y: 0, width: w, height: h)
                : (stacked
                    ? CGRect(x: 0, y: lowerTop + vm.slotTop - vm.lowerScrollY - (mapHere ? 0 : fullSlot), width: w, height: max(fullSlot, 1))   // hidden = above its slot, under the feed
                    : CGRect(x: mapHere ? w * 0.65 : w, y: headH, width: w * 0.35, height: max(stageShown, 1)))
            // the stacked map must never draw over the video / head bar when the panel is scrolled
            let mapClip: CGRect = stacked ? CGRect(x: 0, y: lowerTop, width: w, height: max(h - lowerTop, 0))
                                          : CGRect(x: 0, y: 0, width: w, height: h)
            let mapTouch = mapShown && (!stacked || mapRect.maxY > lowerTop + 24)

            ZStack(alignment: .topLeading) {
                VStack(spacing: 0) {
                    WebPanel(vm: vm, mode: "head")
                        .frame(height: vm.headMenu ? 110 : 64)                   // keeps its size and slides up
                        .frame(height: headH, alignment: vm.headMenu ? .top : .bottom)
                        .clipShape(RectShape(rect: CGRect(x: 0, y: 0, width: w, height: vm.headMenu ? 110 : headH)))
                        .zIndex(1)

                    ZStack {
                        // APK a.a.onMeasure: crop mode = a 16:9 box (as large as fits) filled by the picture, mode 2 zoomed 4/3
                        VideoView(pipeline: vm.pipeline, fill: cropOn)
                            .frame(width: cropOn ? fsBox.width : videoW, height: cropOn ? fsBox.height : stageShown)
                            .scaleEffect(cropOn && vm.fsCrop == 2 ? 4.0 / 3.0 : 1)
                            .frame(width: cropOn ? cropW : videoW,
                                   height: cropOn ? fsBox.height : stageShown)
                            .clipped()
                        WebPanel(vm: vm, mode: "radar")
                            .opacity(vm.hasVideo ? 0 : 1)
                            .allowsHitTesting(false)
                        // WebRTC mode: the radar page draws nothing, the APK shows this text natively.
                        if vm.wmode && !vm.hasVideo { WaitingFeedView().transition(.identity) }
                        if let fx = vm.tv, !vm.hasVideo { TvTube(fx: fx).transition(.identity) }   // no extra fade
                    }
                    .frame(width: videoW, height: stageShown).clipped()
                    .frame(width: w, height: stageShown, alignment: .leading)
                    .background(GeometryReader { g in
                        Color.clear
                            .onAppear { vm.stageFrame = g.frame(in: .global) }
                            .onChange(of: g.frame(in: .global)) { vm.stageFrame = $0 }
                    })
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) { vm.toggleVideoFs() }

                    WebPanel(vm: vm, mode: "lower")
                        .frame(height: vfs ? 0 : nil).clipped()
                }
                .frame(width: w, height: h)

                MapPanel(vm: vm, passAll: floating || vm.mapFs || (vm.mapSplit && !vfs))
                    .frame(width: mapRect.width, height: mapRect.height)
                    .position(x: mapRect.midX, y: mapRect.midY)
                    .clipShape(RectShape(rect: mapClip))
                    .opacity(mapShown ? 1 : 0)
                    .allowsHitTesting(mapTouch && flights.page == .closed)
                    // APK `GvrSlide`: the portrait map slides down when the feed appears and back up when it is lost.
                    .animation(.easeInOut(duration: 0.45), value: vm.hasVideo)
                    .onChange(of: mapShown) { _ in vm.nudgeMap() }
                    .onChange(of: mapRect.size) { _ in vm.nudgeMap() }

                if vfs {
                    // APK GvrFsBtn bar: top right of the video, 12 dp margin (+ the side bar of the 16:9 box in crop mode)
                    let ins = GvOrientation.safeInsets
                    let side = cropOn ? max(0, (w - h * 16 / 9) / 2) : 0
                    FsBar(vm: vm)
                        .padding(.top, 12 + ins.top)
                        .padding(.trailing, 12 + max(ins.right, side))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                        .opacity(vm.fsBar ? 1 : 0)
                        .allowsHitTesting(vm.fsBar)
                }

                // v0.1.15: goggles flight list / flight map, fullscreen above everything else
                if flights.page != .closed {
                    GogglesFlightsRoot(store: flights, transport: vm.transport, onAddForSave: { vm.addFlightForSave($0) })
                        .frame(width: w, height: h)
                }

                if let t = vm.toast {
                    Text(t)
                        .font(.system(size: 13))
                        .foregroundColor(.white)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(Color.black.opacity(0.85))
                        .cornerRadius(10)
                        .frame(maxWidth: w * 0.9)
                        .position(x: w / 2, y: h - 56)
                        .allowsHitTesting(false)
                }

                // APK GvrArrow: 64x44 dp hollow orange chevron, top centre, 11.5 dp below the top of the stage,
                // slides 36 dp down while fading in, and back up while fading out. Tap = show the head bar.
                if land && vm.headHidden && vm.arrowState != 0 && !vm.full && !vfs && !vm.mapFs {
                    Button { vm.showHead() } label: {
                        ArrowDownShape()
                            .frame(width: 64, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Show bar")
                    .position(x: w / 2, y: 11.5 + 22)
                    .offset(y: vm.arrowAtRest ? 0 : -36)
                    .opacity(vm.arrowAtRest ? 1 : 0)
                }
            }
            .frame(width: w, height: h)
            .animation(.easeInOut(duration: 0.45), value: vm.headHidden)
            .animation(.easeInOut(duration: 0.45), value: vm.mapSplit)   // Map Overlay switch
            .animation(.easeInOut(duration: 0.45), value: vm.wmode)      // to RTMP scanner: the map slides out
            .onAppear { vm.landscape = land; vm.setMapSlot(Int(slotH)) }
            .onChange(of: Int(slotH)) { vm.setMapSlot($0) }
            .onChange(of: land) { isLand in
                vm.landscape = isLand
                vm.pushLand()                                    // the up arrow reacts at once, not at the next tick
                // Back to portrait cancels the hidden head bar (the up arrow has to be tapped again in landscape).
                if !isLand { vm.showHead() }
                if isLand && !vm.rotating { vm.replayMap(after: 0.5) }   // normally done by RotationWatch
                vm.relayoutSoon()
            }
            .onChange(of: vm.headHidden) { _ in vm.relayoutSoon() }
            .onChange(of: vm.full) { if $0 { vm.hideArrowNow() } }
        }
        .background(RotationWatch(onBegin: { [weak vm] portrait, coordinator in vm?.rotationBegan(toPortrait: portrait, coordinator: coordinator) },
                                  onEnd: { [weak vm] in vm?.rotationEnded() }))
        .ignoresSafeArea(edges: vm.videoFs ? .all : [])
        .statusBarHidden(vm.videoFs || flights.page != .closed)
        .background((vm.videoFs ? Color.black : Color(red: 0x24 / 255.0, green: 0x1D / 255.0, blue: 0x17 / 255.0)).ignoresSafeArea())
        .preferredColorScheme(.dark)
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            vm.start()
            vm.launchMap()                                   // TV power-on (WebRTC mode), then the map slides in
            GvTouchWatch.install({ [weak vm] in vm?.showArrow() }, onTouch: { [weak vm] in vm?.pokeFsBar() },
                                 onSwipeRight: { [weak vm] in vm?.swipeBack() })
        }
        // only the system share sheet is a sheet; the other pop ups are drawn by GvPopups
        .sheet(item: Binding<ActiveSheet?>(
            get: { if case .share? = vm.sheet { return vm.sheet }; return nil },
            set: { vm.sheet = $0 })) { s in
            if case .share(let u) = s { ShareSheet(url: u) }
        }
        .overlay(GvPopups(vm: vm))
    }
}

@main
struct GoggleViewRApp: App {
    @UIApplicationDelegateAdaptor(GvAppDelegate.self) private var appDelegate
    var body: some Scene { WindowGroup { ContentView() } }
}
