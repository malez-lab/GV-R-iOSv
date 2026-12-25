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

    /// Shrinks the current screen away into black, then runs `change` (which may rotate the screen) and fades in the
    /// result. The shrink happens first so that a rotation cannot cut it off. Main thread.
    static func degrow(change: @escaping () -> Void) {
        cover?.removeFromSuperview(); cover = nil
        token += 1
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap { $0.windows }
        guard !UIAccessibility.isReduceMotionEnabled,
              let win = windows.first(where: { $0.isKeyWindow }),
              let shot = win.snapshotView(afterScreenUpdates: false) else { change(); return }
        let holder = UIView(frame: win.bounds)
        holder.backgroundColor = .black
        holder.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        shot.frame = holder.bounds
        holder.addSubview(shot)
        win.addSubview(holder)
        cover = holder
        UIView.animate(withDuration: 0.3, delay: 0, options: .curveEaseIn, animations: {
            shot.transform = CGAffineTransform(scaleX: 0.3, y: 0.3)
            shot.alpha = 0
        }, completion: { _ in
            change()
            UIView.animate(withDuration: 0.2, delay: 0.45, options: [], animations: { holder.alpha = 0 }, completion: { _ in
                holder.removeFromSuperview()
                if cover === holder { cover = nil }
            })
        })
    }

    /// Exit: the screen is pulled into `point` (window coordinates) like a piece of cloth, then `done` runs.
    /// The picture of the screen is cut into a grid; the corners nearest `point` move first and the far ones follow,
    /// so the sheet stretches towards it. Main thread.
    static func suck(into point: CGPoint?, done: @escaping () -> Void) {
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap { $0.windows }
        guard !UIAccessibility.isReduceMotionEnabled, let win = windows.first(where: { $0.isKeyWindow }) else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: done)
            return
        }
        let size = win.bounds.size
        let image = UIGraphicsImageRenderer(size: size).image { _ in
            win.drawHierarchy(in: win.bounds, afterScreenUpdates: false)
        }
        guard let cg = image.cgImage else { done(); return }
        cover?.removeFromSuperview(); cover = nil
        token += 1

        let end = point ?? CGPoint(x: size.width / 2, y: size.height / 2)
        let black = UIView(frame: win.bounds)
        black.backgroundColor = .black
        win.addSubview(black)

        let cols = 12, rows = 24, frames = 48
        let time = 0.8
        let cw = size.width / CGFloat(cols), ch = size.height / CGFloat(rows)
        // distance to the farthest screen corner
        let dx: CGFloat = max(end.x, size.width - end.x)
        let dy: CGFloat = max(end.y, size.height - end.y)
        let far: CGFloat = max(1, hypot(dx, dy))

        // where the grid corner `v` is at time t (0...1), and how far it has been pulled (0...1)
        func pulled(_ v: CGPoint, _ t: CGFloat) -> (CGPoint, CGFloat) {
            let n = hypot(v.x - end.x, v.y - end.y) / far
            let s = min(1, max(0, (t - n * 0.45) / 0.55))
            let e = s * s
            return (CGPoint(x: end.x + (v.x - end.x) * (1 - e), y: end.y + (v.y - end.y) * (1 - e)), e)
        }

        for r in 0..<rows {
            for c in 0..<cols {
                let x = CGFloat(c) * cw, y = CGFloat(r) * ch
                let corners = [CGPoint(x: x, y: y), CGPoint(x: x + cw, y: y),
                               CGPoint(x: x + cw, y: y + ch), CGPoint(x: x, y: y + ch)]
                var moves = [NSValue](), shades = [NSNumber]()
                for f in 0...frames {
                    let t = CGFloat(f) / CGFloat(frames)
                    let q = corners.map { pulled($0, t) }
                    if let m = warp(cw, ch, q.map { $0.0 }) {
                        moves.append(NSValue(caTransform3D: m))
                        shades.append(NSNumber(value: Double(1 - 0.5 * q[0].1)))     // darker as it folds in
                    } else {                                                        // squeezed to nothing
                        moves.append(NSValue(caTransform3D: CATransform3DIdentity))
                        shades.append(0)
                    }
                }
                let cell = CALayer()
                cell.anchorPoint = .zero
                cell.bounds = CGRect(x: 0, y: 0, width: cw, height: ch)
                cell.position = .zero
                cell.contents = cg
                cell.contentsRect = CGRect(x: x / size.width, y: y / size.height,
                                           width: cw / size.width, height: ch / size.height)
                cell.transform = CATransform3DMakeTranslation(x, y, 0)
                black.layer.addSublayer(cell)
                for (key, values) in [("transform", moves as [Any]), ("opacity", shades as [Any])] {
                    let a = CAKeyframeAnimation(keyPath: key)
                    a.values = values
                    a.calculationMode = .discrete       // every frame is computed: no matrix interpolation
                    a.duration = time
                    a.fillMode = .forwards
                    a.isRemovedOnCompletion = false
                    cell.add(a, forKey: "gv." + key)
                }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + time + 0.08, execute: done)
    }

    /// The projective transform that puts a `w` x `h` layer (anchored at 0,0) on the four corners
    /// `q` = top left, top right, bottom right, bottom left. nil when the corners have collapsed.
    private static func warp(_ w: CGFloat, _ h: CGFloat, _ q: [CGPoint]) -> CATransform3D? {
        let dx1 = q[1].x - q[2].x, dx2 = q[3].x - q[2].x, dx3 = q[0].x - q[1].x + q[2].x - q[3].x
        let dy1 = q[1].y - q[2].y, dy2 = q[3].y - q[2].y, dy3 = q[0].y - q[1].y + q[2].y - q[3].y
        let den = dx1 * dy2 - dx2 * dy1
        guard abs(den) > 0.5 else { return nil }
        let g = (dx3 * dy2 - dx2 * dy3) / den
        let k = (dx1 * dy3 - dx3 * dy1) / den
        guard 1 + g > 0, 1 + k > 0, 1 + g + k > 0 else { return nil }    // folded over itself: hide it
        var m = CATransform3DIdentity
        m.m11 = (q[1].x - q[0].x + g * q[1].x) / w
        m.m12 = (q[1].y - q[0].y + g * q[1].y) / w
        m.m14 = g / w
        m.m21 = (q[3].x - q[0].x + k * q[3].x) / h
        m.m22 = (q[3].y - q[0].y + k * q[3].y) / h
        m.m24 = k / h
        m.m41 = q[0].x
        m.m42 = q[0].y
        return m
    }

    /// Grow-from-far-away for a native view that was just added (the replay popup).
    static func pop(_ layer: CALayer) {
        animate(layer, "transform.scale", from: 0.3, to: 1)
        animate(layer, "opacity", from: 0, to: 1)
    }
}
