import UIKit

/// Screen transitions. A snapshot of the old screen is laid over (or under) the app while the app switches to the new
/// one, then the two layers are animated. Only CALayer animations are used, so no view is re-laid out by them.
///   forward : the new page slides in from the right        back   : the page slides away to the right
///   zoomIn  : the new screen grows from far away           zoomOut: the screen shrinks away
enum GvAnim {
    enum Kind: String { case forward, back, zoomIn, zoomOut }

    private static var cover: UIView?
    private static var token = 0

    /// Takes the snapshot, runs `change` at once, waits `settle` seconds for the new screen to draw, then animates.
    /// Main thread.
    static func run(_ kind: Kind, settle: TimeInterval = 0.12, change: () -> Void = {}) {
        cover?.removeFromSuperview(); cover = nil
        token += 1
        let mine = token
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap { $0.windows }
        guard !UIAccessibility.isReduceMotionEnabled,
              let win = windows.first(where: { $0.isKeyWindow }),
              var page = win.rootViewController?.view,
              let shot = win.snapshotView(afterScreenUpdates: false) else { change(); return }
        while let s = page.superview, s !== win { page = s }        // the window's direct child

        let size = win.bounds.size
        let holder = UIView(frame: win.bounds)                      // black, so a rotation never shows through
        holder.backgroundColor = .black
        holder.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        shot.frame = holder.bounds
        holder.addSubview(shot)
        win.addSubview(holder)
        cover = holder
        change()
        DispatchQueue.main.asyncAfter(deadline: .now() + settle) {
            guard mine == token else { return }
            play(kind, win: win, page: page, holder: holder, rotated: win.bounds.size != size)
        }
    }

    private static func play(_ kind: Kind, win: UIWindow, page: UIView, holder: UIView, rotated: Bool) {
        let w = win.bounds.width
        CATransaction.begin()
        CATransaction.setCompletionBlock {
            holder.removeFromSuperview()
            if cover === holder { cover = nil }
        }
        // after a rotation the snapshot has the wrong shape: drop it
        if rotated { holder.removeFromSuperview() }
        switch kind {
        case .forward:
            if !rotated { win.insertSubview(holder, belowSubview: page) }
            animate(page.layer, "transform.translation.x", from: w, to: 0)
            animate(holder.layer, "transform.translation.x", from: 0, to: -w * 0.25)
        case .back:
            animate(holder.layer, "transform.translation.x", from: 0, to: w)
            animate(page.layer, "transform.translation.x", from: -w * 0.25, to: 0)
        case .zoomIn:
            if !rotated { win.insertSubview(holder, belowSubview: page) }
            animate(page.layer, "transform.scale", from: 0.3, to: 1)
            animate(page.layer, "opacity", from: 0, to: 1)
        case .zoomOut:
            animate(holder.layer, "transform.scale", from: 1, to: 0.3)
            animate(holder.layer, "opacity", from: 1, to: 0)
            holder.backgroundColor = .clear
        }
        CATransaction.commit()
    }

    private static func animate(_ layer: CALayer, _ key: String, from: CGFloat, to: CGFloat) {
        let a = CABasicAnimation(keyPath: key)
        a.fromValue = from
        a.toValue = to
        a.duration = 0.3
        a.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.8, 0.2, 1)
        a.fillMode = .both
        a.isRemovedOnCompletion = to == 0 && key != "opacity" || to == 1
        layer.add(a, forKey: "gv." + key)
    }

    /// Exit: the whole screen spins down into `point` (window coordinates), then `done` runs. Main thread.
    static func suck(into point: CGPoint?, done: @escaping () -> Void) {
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap { $0.windows }
        guard !UIAccessibility.isReduceMotionEnabled,
              let win = windows.first(where: { $0.isKeyWindow }),
              let shot = win.snapshotView(afterScreenUpdates: false) else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: done)
            return
        }
        cover?.removeFromSuperview(); cover = nil
        token += 1
        let end = point ?? CGPoint(x: win.bounds.midX, y: win.bounds.midY)

        let black = UIView(frame: win.bounds)
        black.backgroundColor = .black
        shot.frame = black.bounds
        shot.clipsToBounds = true
        black.addSubview(shot)
        win.addSubview(black)

        let time = 0.55
        let easeIn = CAMediaTimingFunction(controlPoints: 0.55, 0, 0.85, 0.35)
        func add(_ key: String, _ from: Any, _ to: Any) {
            let a = CABasicAnimation(keyPath: key)
            a.fromValue = from
            a.toValue = to
            a.duration = time
            a.timingFunction = easeIn
            a.fillMode = .forwards
            a.isRemovedOnCompletion = false
            shot.layer.add(a, forKey: "gv." + key)
        }
        add("position", NSValue(cgPoint: shot.layer.position), NSValue(cgPoint: end))
        add("transform.scale", 1, 0.001)
        add("transform.rotation.z", 0, CGFloat.pi / 2)
        add("cornerRadius", 0, min(win.bounds.width, win.bounds.height) / 2)
        DispatchQueue.main.asyncAfter(deadline: .now() + time + 0.08, execute: done)
    }

    /// Grow-from-far-away for a native view that was just added (the replay popup).
    static func pop(_ layer: CALayer) {
        animate(layer, "transform.scale", from: 0.3, to: 1)
        animate(layer, "opacity", from: 0, to: 1)
    }
}
