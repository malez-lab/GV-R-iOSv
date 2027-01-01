import SwiftUI
import UIKit
import WebKit

/// Web view for the flight map (gvmap.html). Outside split / fullscreen mode it
/// overlays the video, so touches outside the map box are passed through.
final class MapWebView: WKWebView {
    var passAll = false
    var box: CGRect?

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if passAll { return super.hitTest(point, with: event) }
        guard let r = box else { return nil }
        let hit = CGRect(x: r.minX - 8, y: r.minY - 8, width: r.width + 16, height: r.height + 8 + 60)
        return hit.contains(point) ? super.hitTest(point, with: event) : nil
    }
}

/// iOS replacement for GvMapBridge (the `GVMap` JS object). Sync getters read the
/// cached `window.__GVS` that Swift refreshes; async ones (pbf*) use the reply handler.
final class MapHandler: NSObject, WKScriptMessageHandlerWithReply {
    weak var vm: ViewModel?
    /// v0.1.15: this handler belongs to the "flight from the goggles logs" map (no live data, nothing is saved).
    var flightMode = false
    var onFlightBack: (() -> Void)?
    /// "ADD FOR SAVE MAP" on the log map (APK FlightMapActivity.Bridge.addForSave)
    var onAddForSave: (() -> Void)?
    init(_ vm: ViewModel?) { self.vm = vm }

    /// `flightTrack` = the track JSON of a flight from the goggles logs (`{"p":[[lat,lon],...],"h":..,"z":17}`): the log map page
    /// (gvflight.html) reads it through `loadMap()` like the Android app does. Nil = the live map page (gvmap.html).
    static func shimJS(flightTrack: String? = nil) -> String {
        let saved = flightTrack ?? (UserDefaults.standard.string(forKey: "gvmap_saved") ?? "")
        let split = (flightTrack == nil && UserDefaults.standard.bool(forKey: "map_split")) ? "true" : "false"
        let arr = (try? JSONSerialization.data(withJSONObject: [saved])).flatMap { String(data: $0, encoding: .utf8) } ?? "[\"\"]"
        return """
        (function(){
          var S = window.__GVS = {phone:"", pos:"", split:\(split), saved:\(arr)[0], clip:false, live:true, pending:""};
          window.__gvSet = function(o){ for (var k in o) S[k]=o[k]; };
          function post(n,a){ try{ return window.webkit.messageHandlers.GVMap.postMessage({n:n,a:(a===undefined?null:a)}); }catch(e){ return Promise.resolve(null); } }
          window.GVMap = {
            pbfRead:function(p,o,l){ return post('pbfRead',{p:p,o:o,l:l}); },
            pbfSize:function(p){ return post('pbfSize',{p:p}); },
            phone:function(){ return S.phone; },
            pos:function(){ return S.pos; },
            split:function(){ return !!S.split; },
            hasClip:function(){ return !!S.clip; }, live:function(){ return !!S.live; },
            loadMap:function(){ return S.saved; },
            saveMap:function(s){ S.saved=s; post('saveMap',s); },
            unsave:function(){ S.saved=""; post('unsave'); },
            floatOpen:function(){ post('floatOpen'); },
            openMaps:function(lat,lon){ post('openMaps',[lat,lon]); },
            unpin:function(){ post('unpin'); }, replay:function(){ post('replay'); },
            flights:function(){ post('flights'); }, openFlights:function(){ post('flights'); }, flightBack:function(){ post('flightBack'); }, addForSave:function(){ post('addForSave'); },
            takeLog:function(){ var s=S.pending; S.pending=''; return s; },
            log:function(m){ post('log',String(m)); },
            anim:function(k){ post('anim',k); },
            fs:function(on){ post('fs',!!on); },
            boxRect:function(l,t,w,h){ post('boxRect',[l,t,w,h]); }
          };
        })();
        """
    }

    private func resolve(_ name: String) -> URL? {
        let fm = FileManager.default
        if name.hasPrefix("/") { return fm.fileExists(atPath: name) ? URL(fileURLWithPath: name) : nil }
        if let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first {
            let u = docs.appendingPathComponent(name)
            if fm.fileExists(atPath: u.path) { return u }
        }
        if let web = Bundle.main.url(forResource: "Web", withExtension: nil) {
            let u = web.appendingPathComponent(name)
            if fm.fileExists(atPath: u.path) { return u }
        }
        return nil
    }

    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage,
                               replyHandler: @escaping (Any?, String?) -> Void) {
        guard let d = m.body as? [String: Any], let n = d["n"] as? String else { replyHandler(nil, nil); return }
        let a = d["a"]
        if n == "flightBack" {
            DispatchQueue.main.async { [weak self] in self?.onFlightBack?() }
            replyHandler(nil, nil); return
        }
        if n == "addForSave" {
            DispatchQueue.main.async { [weak self] in self?.onAddForSave?() }
            replyHandler(nil, nil); return
        }
        // The flight map shares this handler but must never touch the live map, the saved map or the clip.
        if flightMode, ["saveMap", "unsave", "unpin", "replay", "boxRect", "fs", "flights", "floatOpen"].contains(n) {
            replyHandler(nil, nil); return
        }
        switch n {
        case "pbfSize":
            let p = (a as? [String: Any])?["p"] as? String ?? ""
            let size = resolve(p).flatMap { try? FileManager.default.attributesOfItem(atPath: $0.path)[.size] as? NSNumber }
            replyHandler(size ?? 0, nil); return
        case "pbfRead":
            let x = a as? [String: Any] ?? [:]
            let p = x["p"] as? String ?? ""
            let off = (x["o"] as? NSNumber)?.uint64Value ?? 0
            let len = (x["l"] as? NSNumber)?.intValue ?? 0
            guard len > 0, let url = resolve(p), let fh = try? FileHandle(forReadingFrom: url) else { replyHandler("", nil); return }
            defer { try? fh.close() }
            try? fh.seek(toOffset: off)
            let data = (try? fh.read(upToCount: len)) ?? Data()
            replyHandler(data.base64EncodedString(), nil); return
        case "saveMap":
            if let s = a as? String { UserDefaults.standard.set(s, forKey: "gvmap_saved") }
            ClipRecorder.shared.onSaveMap()            // APK GvMap.saveMap -> GvRec.onMap: also saves the last 28 s of video
        case "unsave":
            UserDefaults.standard.removeObject(forKey: "gvmap_saved")
            ClipRecorder.shared.onUnsave()
            ReplayPopup.closeAll()                      // APK GvRec.discard -> RepPop.cleanup -> closeAll
        case "unpin": ClipRecorder.shared.unpin()
        case "replay":                                  // APK GVMap.replay -> GvRec.replay -> RepPop popup
            if let u = ClipRecorder.shared.currentURL {
                // The replay popup only exists in the fullscreen map (the replay button is only shown there)
                DispatchQueue.main.async { [weak self] in
                    guard self?.vm?.mapFs == true else { return }
                    ReplayPopup.show(url: u)
                }
            }
        case "flights":                                 // v0.1.15: button under Replay -> goggles flight list (fullscreen map only)
            DispatchQueue.main.async { [weak self] in
                guard let vm = self?.vm, vm.mapFs else { return }
                GvAnim.run(.forward) { GogglesFlightStore.shared.open(transport: vm.transport) }
            }
        case "anim":                                    // the page is about to leave / enter the fullscreen map
            if !flightMode, let k = a as? String {
                DispatchQueue.main.async { GvAnim.run(k == "back" ? .back : .zoomIn, settle: 0.25) }
            }
        case "fs":
            let on = (a as? Bool) ?? false
            DispatchQueue.main.async {
                if !on { ReplayPopup.closeAll() }          // APK GvMapBridge.fs(false) -> RepPop.closeAll
                self.vm?.mapFs = on
                if !on { self.vm?.setVideoFs(false) }     // "<" = back to the main menu, not to a fullscreen video
            }
        case "floatOpen":                               // double tap on the floating map: the full map opens, video fullscreen ends
            DispatchQueue.main.async { self.vm?.setVideoFs(false) }
        case "openMaps":                                // button under the zoom buttons: last aircraft position in Apple Maps
            if let c = a as? [NSNumber], c.count == 2,
               let url = URL(string: "https://maps.apple.com/?ll=\(c[0].doubleValue),\(c[1].doubleValue)&q=Drone") {
                DispatchQueue.main.async { [weak self] in
                    guard self?.vm?.mapFs == true else { return }
                    UIApplication.shared.open(url)
                }
            }
        case "boxRect":
            if let r = a as? [NSNumber], r.count == 4 {
                let rect = CGRect(x: r[0].doubleValue, y: r[1].doubleValue, width: r[2].doubleValue, height: r[3].doubleValue)
                DispatchQueue.main.async { self.vm?.mapWeb?.box = rect }
            }
        case "log": if let s = a as? String { GvLog.log("map: " + s) }
        default: break
        }
        replyHandler(nil, nil)
    }
}

struct MapPanel: UIViewRepresentable {
    let vm: ViewModel
    let passAll: Bool        // the whole page takes touches (split / floating / fullscreen map)

    func makeUIView(context: Context) -> MapWebView {
        let cfg = WKWebViewConfiguration()
        let ucc = WKUserContentController()
        ucc.addUserScript(WKUserScript(source: MapHandler.shimJS(), injectionTime: .atDocumentStart, forMainFrameOnly: true))
        ucc.addScriptMessageHandler(MapHandler(vm), contentWorld: .page, name: "GVMap")
        cfg.userContentController = ucc
        let wv = MapWebView(frame: .zero, configuration: cfg)
        wv.isOpaque = false
        wv.backgroundColor = .clear
        wv.scrollView.backgroundColor = .clear
        wv.scrollView.bounces = false
        wv.scrollView.contentInsetAdjustmentBehavior = .never
        if let page = Bundle.main.url(forResource: "gvmap", withExtension: "html", subdirectory: "Web") {
            wv.loadFileURL(page, allowingReadAccessTo: page.deletingLastPathComponent())
        }
        vm.mapWeb = wv
        return wv
    }

    func updateUIView(_ v: MapWebView, context: Context) {
        v.passAll = passAll
    }
}

/// v0.1.15: the log map page (gvflight.html, the page of the Android app plus a "<" back button) for a flight read from the goggles
/// logs. A second web view: the live map underneath keeps its own state.
struct FlightMapPanel: UIViewRepresentable {
    let json: String
    let onBack: () -> Void
    let onAddForSave: () -> Void

    func makeUIView(context: Context) -> MapWebView {
        let cfg = WKWebViewConfiguration()
        let ucc = WKUserContentController()
        ucc.addUserScript(WKUserScript(source: MapHandler.shimJS(flightTrack: json), injectionTime: .atDocumentStart, forMainFrameOnly: true))
        // like the Android activity: open the page fullscreen and fit the track once it has loaded
        ucc.addUserScript(WKUserScript(source: "window.gvOpenFs&&window.gvOpenFs();setTimeout(function(){window.gvFit&&window.gvFit();},150);setTimeout(function(){window.gvFit&&window.gvFit();},600);setTimeout(function(){window.gvFit&&window.gvFit();},1500);", injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        let h = MapHandler(nil)
        h.flightMode = true
        h.onFlightBack = onBack
        h.onAddForSave = onAddForSave
        ucc.addScriptMessageHandler(h, contentWorld: .page, name: "GVMap")
        cfg.userContentController = ucc
        let wv = MapWebView(frame: .zero, configuration: cfg)
        wv.passAll = true
        wv.isOpaque = false
        wv.backgroundColor = .black
        wv.scrollView.backgroundColor = .black
        wv.scrollView.bounces = false
        wv.scrollView.contentInsetAdjustmentBehavior = .never
        if let page = Bundle.main.url(forResource: "gvflight", withExtension: "html", subdirectory: "Web") {
            wv.loadFileURL(page, allowingReadAccessTo: page.deletingLastPathComponent())
        }
        return wv
    }

    func updateUIView(_ v: MapWebView, context: Context) {}
}
