import AVFoundation
import SwiftUI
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
enum GvOrientation {
    static func request(landscape: Bool) {
        guard #available(iOS 16.0, *) else { return }
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return }
        let mask: UIInterfaceOrientationMask = landscape ? .landscape : .allButUpsideDown
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { _ in }
    }
}

final class ViewModel: ObservableObject {
    // UI state (mirrors GvrHome: head / stage / lower, `hid`, `full`)
    @Published var full = false
    @Published var headHidden = false
    @Published var videoFs = false          // double-tap on the live video -> fullscreen video (APK GvrDbl)
    @Published var arrowVisible = false     // chevron that brings the hidden head bar back (APK GvrArrow)
    @Published var landscape = false
    @Published var hasVideo = false
    @Published var mapSplit = UserDefaults.standard.bool(forKey: "map_split")
    @Published var mapFs = false
    @Published var portBtn = false
    @Published var wmode = UserDefaults.standard.bool(forKey: "wmode")
    @Published var sheet: ActiveSheet?
    @Published var alertInfo: AlertInfo?

    // link state
    private(set) var status = "Starting..."
    private(set) var size = ""
    private(set) var mbps = 0.0
    private var duml = DumlStats()
    private var wifiOn = false
    private var wifiBytes = 0
    private var lastUsb = Date.distantPast
    private var tickCount = 0

    let transport = AccessoryTransport()
    let pipeline = H264Pipeline()
    weak var mapWeb: MapWebView?

    private var panels = [WeakWeb]()
    private var lastBytes = 0
    private var lastTick = Date()
    private var timer: Timer?
    private let cache = TextCache()
    private struct WeakWeb { weak var v: WKWebView? }

    init() {
        transport.onStatus = { [weak self] s in self?.status = s; GvLog.log("usb: " + s) }
        transport.onData = { [weak self] data in
            guard let self = self else { return }
            self.lastUsb = Date()
            self.pipeline.feed(data)      // clean H.264 only: StreamDemux already removed DUML / wrapper bytes
        }
        // Complete DUML frames (any channel, wrapped or bare) for camera / GPS parsing.
        transport.onAux = { [weak self] data in
            guard let self = self else { return }
            DumlProbe.scan(data, into: &self.duml)
        }
        // Link dropped: forget SPS/PPS and partial pictures so the next connection starts on a clean IDR.
        transport.onReset = { [weak self] in self?.pipeline.reset() }
        transport.onDiag = { [weak self] in
            guard let self = self else { return }
            GvLog.log("video: " + self.pipeline.summary + " duml crc8=\(self.duml.crc8Ok) crc16=\(self.duml.crc16Ok) cand=\(self.duml.candidates)")
        }
        pipeline.onSize = { [weak self] w, h in self?.size = "\(w)x\(h)" }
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
        let c = cache
        RtmpClient.shared.camProvider = { c.cam }
        RtmpClient.shared.gpsProvider = { c.gps }
    }

    func register(_ w: WKWebView) { panels.append(WeakWeb(v: w)) }

    func start() {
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
        setVideoFs(!videoFs)
    }

    func setVideoFs(_ on: Bool) {
        guard videoFs != on else { return }
        videoFs = on
        arrowWork?.cancel()
        arrowVisible = false
        GvOrientation.request(landscape: on)      // like the APK: fullscreen video turns the phone to landscape
    }

    /// Landscape + head bar hidden: a touch / drag on the stage shows the arrow for a moment.
    func pokeArrow() {
        guard landscape, headHidden, !videoFs, !mapFs else { return }
        if !arrowVisible { arrowVisible = true }
        arrowWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.arrowVisible = false }
        arrowWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: w)
    }

    func showHead() {
        arrowWork?.cancel()
        arrowVisible = false
        headHidden = false
    }

    // MARK: map / dialogs / update check (Bridge actions)

    func toggleMapSplit() {
        mapSplit.toggle()
        UserDefaults.standard.set(mapSplit, forKey: "map_split")
        if !mapSplit { mapFs = false }
        mapWeb?.evaluateJavaScript("window.__gvSet&&window.__gvSet({split:\(mapSplit)});window.gvSplit&&window.gvSplit(\(mapSplit))")
    }

    func setWmode(_ on: Bool) {
        wmode = on
        UserDefaults.standard.set(on, forKey: "wmode")
    }

    func openMapFs() {
        mapWeb?.evaluateJavaScript("window.gvOpenFs&&window.gvOpenFs()")
    }

    func saveLog() {
        if let url = GvLog.shared.save() { sheet = .share(url) }
        else { alertInfo = AlertInfo(title: "Log", message: "Could not write the log file.") }
    }

    func checkUpdate() {
        let cur = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        guard let api = URL(string: "https://api.github.com/repos/K-i-k-i-k/GoggleView-R/releases/latest") else { return }
        var req = URLRequest(url: api, timeoutInterval: 10)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        URLSession.shared.dataTask(with: req) { data, _, _ in
            var info = AlertInfo(title: "Update check failed", message: "Could not reach GitHub.")
            if let data = data,
               let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let tag = j["tag_name"] as? String {
                if Self.isNewer(tag, cur) {
                    info = AlertInfo(title: "Update available", message: "\(tag) is available (you have v\(cur)).",
                                     url: (j["html_url"] as? String).flatMap { URL(string: $0) })
                } else {
                    info = AlertInfo(title: "You're up to date", message: "Version v\(cur) is the latest.")
                }
            }
            DispatchQueue.main.async { self.alertInfo = info }
        }.resume()
    }

    private static func isNewer(_ tag: String, _ cur: String) -> Bool {
        func nums(_ s: String) -> [Int] { s.trimmingCharacters(in: CharacterSet(charactersIn: "vV")).split(separator: ".").map { Int($0.filter { $0.isNumber }) ?? 0 } }
        let a = nums(tag), b = nums(cur)
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0, y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    // MARK: text blocks shown in the panel ("LIVE STREAM" / "CAMERA SETTINGS")

    private func videoText() -> String {
        var lines = [status]
        if !size.isEmpty { lines.append("\(size)  H.264") }
        if hasVideo { lines.append(String(format: "%.2f Mbps in", mbps)) }
        return lines.joined(separator: "\n")
    }

    private func camText() -> String {
        guard duml.crc8Ok > 0 else { return "" }
        var s = "DUML frames: \(duml.crc8Ok)"
        if duml.positions > 0 { s += String(format: "\nGPS %.5f, %.5f", duml.lat, duml.lon) }
        return s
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

        let cam = camText()
        let pos = duml.positions > 0 ? String(format: "%.7f,%.7f,%d", duml.lat, duml.lon, duml.positions) : ""
        cache.cam = cam; cache.gps = pos

        let state: [String: Any] = [
            "source": receiving ? (Date().timeIntervalSince(lastUsb) <= 2 ? "Source: DJI Goggles (USB)" : (wifiOn ? "Source: DJI Goggles 3 (Wi-Fi)" : "Source: DJI Goggles (USB)")) : "Source: None",
            "video": videoText(),
            "cam": cam,
            "land": landscape,
            "port": RtmpClient.shared.port,
            "logOn": UserDefaults.standard.bool(forKey: "log"),
            "info": RtmpClient.shared.info(),
            "portBtn": portBtn,
            "mapSplit": mapSplit,
            "mapSlot": 0,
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
        if let m = mapWeb, let json = jsonString(["phone": PhoneLocation.shared.snapshot(), "pos": pos, "split": mapSplit]) {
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
    func makeUIView(context: Context) -> DisplayView {
        let v = DisplayView()
        v.backgroundColor = .black
        v.displayLayer.videoGravity = .resizeAspect
        pipeline.layer = v.displayLayer
        return v
    }
    func updateUIView(_ uiView: DisplayView, context: Context) {}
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
    @Environment(\.presentationMode) private var pm
    var body: some View {
        VStack(spacing: 16) {
            Text("Support GoggleView").font(.headline)
            if let p = Bundle.main.path(forResource: "donate_qris", ofType: "png", inDirectory: "Web"),
               let img = UIImage(contentsOfFile: p) {
                Image(uiImage: img).resizable().scaledToFit().padding(8).background(Color.white).cornerRadius(10)
            }
            Text("Scan with any QRIS-enabled banking or wallet app.").font(.footnote).foregroundColor(.secondary)
            Button("Close") { pm.wrappedValue.dismiss() }
        }
        .padding()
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

struct ContentView: View {
    @StateObject private var vm = ViewModel()

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let land = w > h
            let base = min(w * 9 / 16, h / 2)
            let stageH = (vm.headHidden && land) ? min(w * 9 / 16, h * 3 / 4) : base
            let vfs = vm.videoFs
            let showHead = !vm.full && !(land && vm.headHidden) && !vfs
            let headH: CGFloat = showHead ? 100 : 0
            let stageShown: CGFloat = vfs ? h : (vm.full ? 0 : stageH)
            // Android GvMap: hidden unless the "Map Overlay" switch is on; when on it is a box on the
            // right 35% of the video stage (portrait: only while a video feed exists).
            let mapShown = vm.mapFs || (vm.mapSplit && !vm.full && !vfs && (land || vm.hasVideo))   // not in fullscreen video
            // Landscape + map box on: the video is split with the map - it lives in the left 65 % and is
            // centred there, instead of being centred on the whole stage with the map covering its right part.
            let splitVideo = land && mapShown && !vm.mapFs
            let videoW: CGFloat = splitVideo ? w * 0.65 : w
            let mapRect: CGRect = vm.mapFs
                ? CGRect(x: 0, y: 0, width: w, height: h)
                : CGRect(x: w * 0.65, y: headH, width: w * 0.35, height: max(stageShown, 1))

            ZStack(alignment: .topLeading) {
                VStack(spacing: 0) {
                    WebPanel(vm: vm, mode: "head")
                        .frame(height: headH).clipped()

                    ZStack {
                        VideoView(pipeline: vm.pipeline)
                        WebPanel(vm: vm, mode: "radar")
                            .opacity(vm.hasVideo ? 0 : 1)
                            .allowsHitTesting(false)
                        // WebRTC mode: the radar page draws nothing, the APK shows this text natively.
                        if vm.wmode && !vm.hasVideo { WaitingFeedView() }
                    }
                    .frame(width: videoW, height: stageShown).clipped()
                    .frame(width: w, height: stageShown, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) { vm.toggleVideoFs() }
                    .simultaneousGesture(DragGesture(minimumDistance: 12).onChanged { _ in vm.pokeArrow() })

                    WebPanel(vm: vm, mode: "lower")
                        .frame(height: vfs ? 0 : nil).clipped()
                }
                .frame(width: w, height: h)

                if land && vm.headHidden && vm.arrowVisible && !vfs && !vm.mapFs {
                    Button { vm.showHead() } label: {
                        Image(systemName: "chevron.compact.down")
                            .font(.system(size: 30, weight: .bold))
                            .foregroundColor(Color(red: 1, green: 0.65, blue: 0))
                            .frame(width: 64, height: 40)
                            .background(Color.black.opacity(0.5))
                            .clipShape(Capsule())
                    }
                    .position(x: w / 2, y: 26)
                    .transition(.opacity)
                }

                MapPanel(vm: vm)
                    .frame(width: mapRect.width, height: mapRect.height)
                    .position(x: mapRect.midX, y: mapRect.midY)
                    .opacity(mapShown ? 1 : 0)
                    .allowsHitTesting(mapShown)
            }
            .frame(width: w, height: h)
            .onAppear { vm.landscape = land }
            .onChange(of: land) { vm.landscape = $0 }
        }
        .ignoresSafeArea(edges: vm.videoFs ? .all : [])
        .statusBarHidden(vm.videoFs)
        .background(Color.black.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            vm.start()
        }
        .sheet(item: $vm.sheet) { s in
            switch s {
            case .donate: DonateView()
            case .qr(let t): QrView(text: t).background(Color.black.ignoresSafeArea())
            case .share(let u): ShareSheet(url: u)
            }
        }
        .alert(item: $vm.alertInfo) { a in
            if let u = a.url {
                return Alert(title: Text(a.title), message: Text(a.message),
                             primaryButton: .default(Text("Open")) { UIApplication.shared.open(u) },
                             secondaryButton: .cancel(Text("Later")))
            }
            return Alert(title: Text(a.title), message: Text(a.message), dismissButton: .default(Text("OK")))
        }
    }
}

@main
struct GoggleViewRApp: App {
    var body: some Scene { WindowGroup { ContentView() } }
}
