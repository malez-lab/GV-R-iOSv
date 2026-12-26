import SwiftUI
import UIKit.UIGestureRecognizerSubclass
import WebKit

/// iOS replacement for the APK's `RtmpCli.Bridge` (the `G` object that
/// rtmpc-panel.html talks to through addJavascriptInterface).
///
/// WKWebView message handlers are async, but the panel calls `G.info()` etc.
/// synchronously. So: getters read a cached state object (`window.__GS`) that
/// Swift refreshes twice a second, and setters post a message to Swift.
enum GShim {
    /// Version text shown on the About page: always the project version (Info.plist CFBundleShortVersionString).
    static var version: String {
        "v" + (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0")
    }

    /// Computed (not cached) so a panel opened after the log button was activated already starts with it on.
    static var js: String {
        let logOn = UserDefaults.standard.bool(forKey: "log") ? "true" : "false"
        return """
    (function(){
      var S = window.__GS = {
        info:"0|Off||0|0|0||0||0|0|", ver:"\(version)", source:"Source: None",
        video:"", cam:"", land:false, port:4321, portBtn:false, logOn:\(logOn),
        mapSlot:0, mapSplit:false, wmode:false, wstate:"off", wstat:"0|0|0", wbr:0
      };
      window.__setGS = function(o){ for (var k in o) S[k]=o[k]; };
      function post(n,a){ try{ window.webkit.messageHandlers.G.postMessage({n:n,a:(a===undefined?null:a)}); }catch(e){} }
      window.G = {
        info:function(){return S.info;}, ver:function(){return S.ver;},
        source:function(){return S.source;}, video:function(){return S.video;},
        cam:function(){return S.cam;}, isLand:function(){return !!S.land;},
        getPort:function(){return S.port;}, portBtn:function(){return !!S.portBtn;},
        logOn:function(){return !!S.logOn;}, mapSlot:function(){return S.mapSlot|0;},
        mapSplit:function(){return !!S.mapSplit;}, wmode:function(){return !!S.wmode;},
        wstate:function(){return S.wstate;}, wstat:function(){return S.wstat;},
        wbr:function(){return S.wbr|0;}, report:function(){return "Log unavailable";},
        toggle:function(){post('toggle');}, rescan:function(){post('rescan');},
        full:function(i){post('full',i);}, hideHead:function(){post('hideHead');},
        menu:function(o){post('menu',o?1:0);},
        setPort:function(i){post('setPort',i);}, setPortBtn:function(){post('setPortBtn');},
        setWmode:function(b){post('setWmode',b);}, setBitrate:function(i){post('setBitrate',i);},
        wsetbr:function(i){post('wsetbr',i);}, wtoggle:function(){post('wtoggle');},
        qr:function(s){post('qr',s);}, donate:function(){post('donate');},
        saveLog:function(){post('saveLog');}, exitApp:function(x,y){post('exitApp',[x,y]);},
        logActivated:function(){post('logActivated');}, mapToggle:function(){post('mapToggle');},
        mapOpen:function(){post('mapOpen');}, anim:function(k){post('anim',k);}, openReleases:function(){post('openReleases');}
      };
    })();
    """
    }
}

final class GHandler: NSObject, WKScriptMessageHandler {
    weak var vm: ViewModel?
    init(_ vm: ViewModel) { self.vm = vm }

    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
        guard let d = m.body as? [String: Any], let n = d["n"] as? String, let vm = vm else { return }
        let rtmp = RtmpClient.shared
        switch n {
        case "full":         vm.full = ((d["a"] as? Int) ?? 0) == 1
        case "menu":         vm.headMenu = ((d["a"] as? Int) ?? 0) == 1 && !vm.headHidden
        case "hideHead":     vm.headMenu = false; vm.headHidden = true; vm.showArrow()
        case "toggle":       rtmp.toggle()
        case "rescan":       rtmp.rescan()
        case "setPort":      if let p = d["a"] as? Int { rtmp.port = p }
        case "setPortBtn":   vm.portBtn = true
        case "setBitrate":   if let k = d["a"] as? Int { rtmp.setBitrate(k) }
        case "mapToggle":    vm.toggleMapSplit()
        case "mapOpen":      vm.openMapFs()
        case "anim":         GvAnim.run((d["a"] as? String) == "back" ? .back : .forward, settle: 0.2)   // About page
        case "qr":           if let s = d["a"] as? String { vm.sheet = .qr(s) }
        case "donate":       vm.sheet = .donate
        case "openReleases":                             // About -> Check updates -> CHECK GITHUB
            if let u = URL(string: "https://github.com/K-i-k-i-k/GoggleView-R/releases") { UIApplication.shared.open(u) }
        case "saveLog":      vm.saveLog()
        case "exitApp":                                  // the screen is sucked into the button that was tapped
            var point: CGPoint?
            if let a = d["a"] as? [NSNumber], a.count == 2, let wv = m.webView {
                point = wv.convert(CGPoint(x: a[0].doubleValue, y: a[1].doubleValue), to: nil)
            }
            vm.exitApp(from: point)
        case "logActivated": UserDefaults.standard.set(true, forKey: "log")
        case "setWmode":     vm.setWmode((d["a"] as? Bool) ?? (((d["a"] as? Int) ?? 0) == 1))
        case "wtoggle":      WebRtcBroadcaster.shared.toggle()
        case "wsetbr":       if let k = d["a"] as? Int { WebRtcBroadcaster.shared.setBitrate(k) }
        default: break
        }
    }
}

/// Watches every touch in the window without ever claiming it: it fails at once, so buttons,
/// scrolling and the other web views behave exactly as before.
private final class TouchWatcher: UIGestureRecognizer {
    var onTouch: ((UIView?) -> Void)?

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        onTouch?(touches.first?.view)
        state = .failed
    }
}

/// The #head web view. Its page only sees touches inside its own frame, so the ▼ list
/// is closed from here when a touch starts anywhere else.
private final class HeadWebView: WKWebView {
    private var watcher: TouchWatcher?

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if let old = watcher { old.view?.removeGestureRecognizer(old) }
        watcher = nil
        guard let window = window else { return }

        let w = TouchWatcher(target: nil, action: nil)
        w.cancelsTouchesInView = false
        w.delaysTouchesBegan = false
        w.delaysTouchesEnded = false
        w.onTouch = { [weak self] view in
            guard let self = self else { return }
            if let view = view, view.isDescendant(of: self) { return }
            self.evaluateJavaScript("var m=document.getElementById('ddm');if(m)m.classList.remove('show')",
                                    completionHandler: nil)
        }
        window.addGestureRecognizer(w)
        watcher = w
    }
}

/// One of the three web views the APK stacks: #head, #radar, #lower.
struct WebPanel: UIViewRepresentable {
    let vm: ViewModel
    let mode: String

    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        let ucc = WKUserContentController()
        ucc.addUserScript(WKUserScript(source: GShim.js, injectionTime: .atDocumentStart,
                                       forMainFrameOnly: true))
        ucc.addUserScript(PressFX.script())
        ucc.add(GHandler(vm), name: "G")
        cfg.userContentController = ucc

        let wv: WKWebView = mode == "head"
            ? HeadWebView(frame: .zero, configuration: cfg)
            : WKWebView(frame: .zero, configuration: cfg)
        wv.isOpaque = false
        wv.backgroundColor = UIColor(red: 0x24 / 255.0, green: 0x1D / 255.0, blue: 0x17 / 255.0, alpha: 1)
        wv.scrollView.backgroundColor = UIColor(red: 0x24 / 255.0, green: 0x1D / 255.0, blue: 0x17 / 255.0, alpha: 1)
        if mode == "head" {                // the page paints the bar; below it the video shows through
            wv.backgroundColor = .clear
            wv.scrollView.backgroundColor = .clear
        }
        wv.scrollView.bounces = false
        wv.scrollView.showsVerticalScrollIndicator = false
        wv.scrollView.contentInsetAdjustmentBehavior = .never
        wv.scrollView.isScrollEnabled = (mode == "lower")
        PressFX.lockZoom(wv)

        if let page = Bundle.main.url(forResource: "rtmpc-panel", withExtension: "html",
                                      subdirectory: "Web"),
           let url = URL(string: page.absoluteString + "#" + mode) {
            wv.loadFileURL(url, allowingReadAccessTo: page.deletingLastPathComponent())
        }
        vm.register(wv)
        if mode == "lower" { vm.attachLower(wv) }
        return wv
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
