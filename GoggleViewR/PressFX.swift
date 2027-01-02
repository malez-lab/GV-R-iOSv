import UIKit
import WebKit

/// Web-view behaviour shared by the menu / about / QR pages so they feel like the APK (Android WebView):
///
///  * PRESS HIGHLIGHT. Android's WebView flashes every tappable element with `rgba(51,181,229,.4)` (the same colour
///    gvmap.html uses). iOS shows nothing for `div`s with click listeners and ignores `:active` unless a touch listener
///    exists, so the buttons of the menu looked dead. The script below records every element that gets a `click`
///    listener (it runs before the page's own scripts), and tints the pressed one for the duration of the touch.
///  * NO ZOOM. Pinch zoom and double-tap zoom are switched off (`touch-action`, viewport, and natively below).
enum PressFX {
    static let js = #"""
    (function(){
      if (window.__gvPressFX) return; window.__gvPressFX = true;
      var COLOR = 'rgba(51,181,229,.4)';

      // remember which elements are clickable (every addEventListener('click') made by the page)
      var orig = EventTarget.prototype.addEventListener;
      EventTarget.prototype.addEventListener = function(t, l, o){
        try { if (t === 'click' && this && this.nodeType === 1) this.__gvClk = true; } catch(e){}
        return orig.call(this, t, l, o);
      };

      var st = document.createElement('style');
      st.textContent =
        'html,body{-webkit-tap-highlight-color:transparent;-webkit-touch-callout:none}' +
        'html,body,div,span,svg,button,a,label{touch-action:pan-x pan-y}' +
        '.gv-pr{box-shadow:inset 0 0 0 999px ' + COLOR + '!important}';
      // at document start neither <head> nor <html> may exist yet
      function addStyle(){
        var t = document.head || document.documentElement;
        if (t) t.appendChild(st); else document.addEventListener('DOMContentLoaded', addStyle);
      }
      addStyle();

      function tooBig(el){
        var r = el.getBoundingClientRect();
        return r.width * r.height > 0.6 * window.innerWidth * window.innerHeight;
      }
      function pressable(x){
        for (var i = 0; x && x !== document && i < 8; i++, x = x.parentNode) {
          if (x.nodeType !== 1 || x === document.body || x === document.documentElement) continue;
          if (x.id === 'aboutver' || x.id === 'lbl' || x.id === 'lwrap' || x.id === 'ddm' || x.id === 'stonesub' || x.id === 'stoneip' || x.id === 'aboutback') return null;   // version text, title / server text (5-tap mode switch): no highlight; "< Back" only changes its text colour
          var tag = x.tagName;
          var yes = x.__gvClk || x.onclick || x.hasAttribute('onclick') || x.getAttribute('role') === 'button' ||
                    tag === 'A' || tag === 'BUTTON' || tag === 'SUMMARY' || tag === 'LABEL' ||
                    (tag === 'INPUT' && x.type !== 'text' && x.type !== 'range');
          if (yes) {
            if (x.classList.contains('dis') || x.classList.contains('off') || x.disabled) return null;
            return tooBig(x) ? null : x;
          }
        }
        return null;
      }

      var cur = null, tm = 0;
      function down(e){
        var el = pressable(e.target);
        if (!el) return;
        clearTimeout(tm);
        if (cur && cur !== el) cur.classList.remove('gv-pr');
        cur = el; el.classList.add('gv-pr');
      }
      function up(){
        var el = cur; if (!el) return;
        clearTimeout(tm);
        tm = setTimeout(function(){ el.classList.remove('gv-pr'); if (cur === el) cur = null; }, 160);
      }
      ['touchstart', 'pointerdown', 'mousedown'].forEach(function(n){ document.addEventListener(n, down, {capture:true, passive:true}); });
      ['touchend', 'touchcancel', 'pointerup', 'pointercancel', 'mouseup'].forEach(function(n){ document.addEventListener(n, up, {capture:true, passive:true}); });
      // scrolling cancels the press
      document.addEventListener('touchmove', function(){ if (cur) { cur.classList.remove('gv-pr'); cur = null; } }, {capture:true, passive:true});

      // no pinch / double-tap zoom
      ['gesturestart', 'gesturechange', 'gestureend'].forEach(function(n){
        document.addEventListener(n, function(e){ e.preventDefault(); }, {capture:true, passive:false});
      });
    })();
    """#

    static func script() -> WKUserScript {
        WKUserScript(source: js, injectionTime: .atDocumentStart, forMainFrameOnly: false)
    }

    /// Native side of "no zoom".
    static func lockZoom(_ wv: WKWebView) {
        wv.scrollView.minimumZoomScale = 1
        wv.scrollView.maximumZoomScale = 1
        wv.scrollView.bouncesZoom = false
        wv.scrollView.pinchGestureRecognizer?.isEnabled = false
    }
}
