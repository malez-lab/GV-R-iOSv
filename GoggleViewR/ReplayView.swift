import AVFoundation
import UIKit

/// Port of the APK's replay popup (`RepPop.make`). The APK shows a non-modal `Dialog` window: no dim, not focusable,
/// touches outside the box go to the app below, the header and the picture are drag handles, a 32 dp grip in the
/// bottom-right corner resizes it, and every move is computed from raw screen coordinates.
///
/// iOS equivalent: a plain UIKit view added to the key window (above the SwiftUI content, like the APK's separate
/// window). Its container only catches touches that land on the box, everything else falls through. Drag / resize use
/// `UIPanGestureRecognizer.translation(in:)` measured in the fixed container, so the box can never "chase" its own
/// finger (the old SwiftUI version measured the drag in the moving view and barely moved).
///
/// Layout, colours and limits come from the APK: orange 0xFFFFA500 2 dp border, header 32 dp (0xFF1E1E1E) with
/// "REPLAY BEFORE LOSS" (14 sp bold) and a close cross, bottom bar 40 dp with play / pause, seek bar, "m:ss / m:ss".
/// Default size min(420, screen - 24) x min(300, screen - 24), minimum 230 x 150, at least 56 pt of the width and the
/// header stay on the screen, position and size are remembered between openings (`lastX/Y/W/H`). Tap on the picture =
/// play / pause, "Tap to replay" when the clip ended. Same controls as the APK, nothing added (no export button).
private let gvOrange = UIColor(red: 1.0, green: 0.647, blue: 0.0, alpha: 1.0)           // 0xFFFFA500
private let gvBarBg = UIColor(red: 30 / 255, green: 30 / 255, blue: 30 / 255, alpha: 1)  // 0xFF1E1E1E
private let gvTrack = UIColor(red: 119 / 255, green: 119 / 255, blue: 119 / 255, alpha: 1) // 0xFF777777

private func clampF(_ v: CGFloat, _ lo: CGFloat, _ hi: CGFloat) -> CGFloat {
    let h = max(hi, lo)
    return v < lo ? lo : (v > h ? h : v)
}

private func fmtTime(_ s: Double) -> String {
    let t = Int(max(0, s.isFinite ? s : 0).rounded(.down))
    return "\(t / 60):" + String(format: "%02d", t % 60)
}

/// APK `RepPop.Ico`: mode 0 play triangle, 1 pause bars (white), 3 resize grip (orange diagonal lines).
private final class RepIcon: UIView {
    var mode: Int { didSet { if mode != oldValue { setNeedsDisplay() } } }
    init(mode: Int) {
        self.mode = mode
        super.init(frame: .zero)
        backgroundColor = .clear
        isOpaque = false
        contentMode = .redraw
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func draw(_ rect: CGRect) {
        let w = bounds.width, h = bounds.height
        if mode == 3 {
            let p = UIBezierPath()
            p.lineWidth = max(2, 0.08 * w)
            p.lineCapStyle = .round
            let f = w * 0.18, f2 = w * 0.22
            for i in 1...3 {
                let k = CGFloat(i)
                p.move(to: CGPoint(x: w - f, y: h - f - k * f2))
                p.addLine(to: CGPoint(x: w - f - k * f2, y: h - f))
            }
            gvOrange.setStroke()
            p.stroke()
            return
        }
        UIColor.white.setFill()
        let m = min(w, h) * 0.3, cx = w / 2, cy = h / 2
        if mode == 0 {
            let p = UIBezierPath()
            p.move(to: CGPoint(x: cx - m * 0.7, y: cy - m))
            p.addLine(to: CGPoint(x: cx + m, y: cy))
            p.addLine(to: CGPoint(x: cx - m * 0.7, y: cy + m))
            p.close()
            p.fill()
        } else {
            UIBezierPath(rect: CGRect(x: cx - m * 0.9, y: cy - m, width: m * 0.7, height: m * 2)).fill()
            UIBezierPath(rect: CGRect(x: cx + m * 0.2, y: cy - m, width: m * 0.7, height: m * 2)).fill()
        }
    }
}

/// AVPlayerLayer without any system controls (APK: plain `VideoView`).
private final class RepPlayerView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}

/// "Tap to replay" / "Cannot play clip" (APK: 13 sp white on 0x99000000, 10 x 4 dp padding).
private final class RepHint: UILabel {
    override func drawText(in rect: CGRect) {
        super.drawText(in: rect.inset(by: UIEdgeInsets(top: 4, left: 10, bottom: 4, right: 10)))
    }
    override var intrinsicContentSize: CGSize {
        let s = super.intrinsicContentSize
        return CGSize(width: s.width + 20, height: s.height + 8)
    }
}

/// The popup box. All geometry is plain frames, so the size can change freely while it is resized.
private final class RepBox: UIView {
    let header = UIView()
    let titleL = UILabel()
    let closeB = UIButton(type: .system)
    let video = RepPlayerView()
    let hint = RepHint()
    let bar = UIView()
    let playIco = RepIcon(mode: 0)
    let slider = UISlider()
    let timeL = UILabel()
    let grip = RepIcon(mode: 3)

    private let headH: CGFloat = 32, barH: CGFloat = 40, border: CGFloat = 2, gripSize: CGFloat = 32

    init() {
        super.init(frame: .zero)
        overrideUserInterfaceStyle = .dark
        backgroundColor = .black
        layer.cornerRadius = 4
        layer.borderWidth = border
        layer.borderColor = gvOrange.cgColor

        header.backgroundColor = gvBarBg
        titleL.text = "REPLAY BEFORE LOSS"
        titleL.textColor = gvOrange
        titleL.font = UIFont.boldSystemFont(ofSize: 14)
        titleL.lineBreakMode = .byTruncatingTail
        closeB.setTitle("\u{2715}", for: .normal)
        closeB.setTitleColor(.white, for: .normal)
        closeB.titleLabel?.font = UIFont.systemFont(ofSize: 18)
        closeB.accessibilityLabel = "Close replay"
        header.addSubview(titleL)
        header.addSubview(closeB)
        addSubview(header)

        video.backgroundColor = .black
        video.playerLayer.videoGravity = .resizeAspect
        hint.textColor = .white
        hint.font = UIFont.systemFont(ofSize: 13)
        hint.backgroundColor = UIColor(white: 0, alpha: 0.6)
        hint.textAlignment = .center
        hint.isHidden = true
        video.addSubview(hint)
        addSubview(video)

        bar.backgroundColor = gvBarBg
        slider.minimumValue = 0
        slider.maximumValue = 1
        slider.minimumTrackTintColor = gvOrange
        slider.maximumTrackTintColor = gvTrack
        slider.thumbTintColor = gvOrange
        timeL.text = "0:00 / 0:00"
        timeL.textColor = .white
        timeL.font = UIFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        timeL.textAlignment = .left
        playIco.isUserInteractionEnabled = true
        bar.addSubview(playIco)
        bar.addSubview(slider)
        bar.addSubview(timeL)
        addSubview(bar)

        grip.isUserInteractionEnabled = true
        addSubview(grip)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        let b = bounds.insetBy(dx: border, dy: border)
        header.frame = CGRect(x: b.minX, y: b.minY, width: b.width, height: headH)
        closeB.frame = CGRect(x: header.bounds.width - 44, y: 0, width: 44, height: headH)
        titleL.frame = CGRect(x: 8, y: 0, width: max(0, header.bounds.width - 44 - 8), height: headH)
        bar.frame = CGRect(x: b.minX, y: b.maxY - barH, width: b.width, height: barH)
        video.frame = CGRect(x: b.minX, y: header.frame.maxY, width: b.width, height: max(0, bar.frame.minY - header.frame.maxY))
        let hs = hint.intrinsicContentSize
        hint.frame = CGRect(x: (video.bounds.width - hs.width) / 2, y: (video.bounds.height - hs.height) / 2,
                            width: hs.width, height: hs.height)
        // bottom bar like the APK: padding 2 | play 36 | seek bar | time | 26 free on the right, where the grip sits
        playIco.frame = CGRect(x: 2, y: 2, width: 36, height: 36)
        // as wide as the text needs ("10:00 / 10:00" too), the seek bar takes what is left; 28 keeps it clear of the grip
        let tw = ceil(timeL.sizeThatFits(CGSize(width: CGFloat.greatestFiniteMagnitude, height: barH)).width) + 1
        timeL.frame = CGRect(x: bar.bounds.width - 28 - tw, y: 0, width: tw, height: barH)
        slider.frame = CGRect(x: 38, y: 0, width: max(20, timeL.frame.minX - 38), height: barH)
        grip.frame = CGRect(x: bounds.width - border - gripSize, y: bounds.height - border - gripSize,
                            width: gripSize, height: gripSize)
    }
}

/// Container with the size of the window. It never takes a touch itself, only the box does.
private final class RepHost: UIView {
    var onLayout: (() -> Void)?
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let v = super.hitTest(point, with: event)
        return v === self ? nil : v
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        onLayout?()
    }
}

final class ReplayPopup: NSObject {
    // MARK: static API (APK RepPop.make / closeAll)

    private static var current: ReplayPopup?
    private static var lastOrigin: CGPoint?
    private static var lastSize: CGSize?

    /// Opens the popup for `url` (any earlier one is closed first). Main thread.
    static func show(url: URL) {
        guard Thread.isMainThread else { DispatchQueue.main.async { show(url: url) }; return }
        closeAll()
        guard let win = keyWindow() else { return }
        let p = ReplayPopup(url: url)
        current = p
        p.attach(to: win)
    }

    /// APK `RepPop.closeAll`: map left fullscreen, map discarded, ...
    static func closeAll() {
        guard Thread.isMainThread else { DispatchQueue.main.async { closeAll() }; return }
        let c = current
        current = nil
        c?.close()
    }

    private static func keyWindow() -> UIWindow? {
        let wins = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap { $0.windows }
        return wins.first { $0.isKeyWindow } ?? wins.first
    }

    // MARK: instance

    private let url: URL
    private let host = RepHost()
    private let box = RepBox()
    private let player: AVPlayer
    private var timeObs: Any?
    private var statusObs: NSKeyValueObservation?
    private var endObs: NSObjectProtocol?

    private var dur = 0.0
    private var done = false, err = false
    private var seeking = false, wasPlaying = false
    private var dragStart = CGPoint.zero
    private var sizeStart = CGSize.zero

    private let minW: CGFloat = 230, minH: CGFloat = 150

    private init(url: URL) {
        self.url = url
        let item = AVPlayerItem(url: url)
        player = AVPlayer(playerItem: item)
        super.init()
        player.actionAtItemEnd = .pause
        box.video.playerLayer.player = player

        statusObs = item.observe(\.status, options: [.new]) { [weak self] it, _ in
            DispatchQueue.main.async { self?.itemStatus(it) }
        }
        endObs = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item,
                                                        queue: .main) { [weak self] _ in self?.ended() }
        // APK: a 200 ms tick moves the seek bar while the clip plays and nobody is touching it
        timeObs = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.2, preferredTimescale: 600),
                                                 queue: .main) { [weak self] t in self?.tick(t.seconds) }
    }

    private func attach(to win: UIWindow) {
        host.frame = win.bounds
        host.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        host.backgroundColor = .clear
        host.onLayout = { [weak self] in self?.fitIntoHost() }
        win.addSubview(host)
        host.addSubview(box)

        let sw = host.bounds.width, sh = host.bounds.height
        let w = clampF(Self.lastSize?.width ?? min(420, sw - 24), minW, max(minW, sw))
        let h = clampF(Self.lastSize?.height ?? min(300, sh - 24), minH, max(minH, sh))
        let o = Self.lastOrigin ?? CGPoint(x: (sw - w) / 2, y: (sh - h) / 2)
        box.frame = CGRect(x: o.x, y: o.y, width: w, height: h)
        place(o)

        // drag handles: header and picture (APK: both use the same touch listener)
        for v in [box.header, box.video] as [UIView] {
            let pan = UIPanGestureRecognizer(target: self, action: #selector(onDrag(_:)))
            pan.maximumNumberOfTouches = 1
            v.addGestureRecognizer(pan)
        }
        // tap on the picture = play / pause (a tap that moved is a drag and does not toggle)
        box.video.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(onTapPicture)))
        // tap on the play icon
        box.playIco.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(onTapPicture)))
        // resize grip
        let gp = UIPanGestureRecognizer(target: self, action: #selector(onResize(_:)))
        gp.maximumNumberOfTouches = 1
        box.grip.addGestureRecognizer(gp)

        box.closeB.addTarget(self, action: #selector(onClose), for: .touchUpInside)
        box.slider.addTarget(self, action: #selector(sliderDown), for: .touchDown)
        box.slider.addTarget(self, action: #selector(sliderMoved), for: .valueChanged)
        box.slider.addTarget(self, action: #selector(sliderUp), for: [.touchUpInside, .touchUpOutside, .touchCancel])
        GvAnim.pop(box.layer)
    }

    // MARK: geometry (APK limits)

    /// At least 56 pt of the width and the 32 pt header stay on the screen.
    private func place(_ o: CGPoint) {
        let sw = host.bounds.width, sh = host.bounds.height
        let top = host.safeAreaInsets.top, bottom = host.safeAreaInsets.bottom
        let x = clampF(o.x, 56 - box.frame.width, sw - 56)
        let y = clampF(o.y, top, sh - 32 - bottom)
        box.frame.origin = CGPoint(x: x, y: y)
    }

    /// Screen rotated or resized: keep the box on the screen.
    private func fitIntoHost() {
        let sw = host.bounds.width, sh = host.bounds.height
        let w = clampF(box.frame.width, minW, max(minW, sw)), h = clampF(box.frame.height, minH, max(minH, sh))
        if w != box.frame.width || h != box.frame.height { box.frame.size = CGSize(width: w, height: h) }
        place(box.frame.origin)
    }

    @objc private func onDrag(_ g: UIPanGestureRecognizer) {
        switch g.state {
        case .began:
            dragStart = box.frame.origin
        case .changed:
            let t = g.translation(in: host)                      // host never moves, so no feedback loop
            place(CGPoint(x: dragStart.x + t.x, y: dragStart.y + t.y))
        case .ended, .cancelled, .failed:
            Self.lastOrigin = box.frame.origin
        default: break
        }
    }

    @objc private func onResize(_ g: UIPanGestureRecognizer) {
        switch g.state {
        case .began:
            sizeStart = box.frame.size
        case .changed:
            let t = g.translation(in: host)
            let sw = host.bounds.width, sh = host.bounds.height
            let w = clampF(sizeStart.width + t.x, minW, max(minW, sw - box.frame.minX))
            let h = clampF(sizeStart.height + t.y, minH, max(minH, sh - box.frame.minY))
            box.frame = CGRect(origin: box.frame.origin, size: CGSize(width: w, height: h))
        case .ended, .cancelled, .failed:
            Self.lastSize = box.frame.size
        default: break
        }
    }

    // MARK: player

    private func itemStatus(_ it: AVPlayerItem) {
        switch it.status {
        case .readyToPlay:
            let d = it.duration.seconds
            dur = d.isFinite && d > 0 ? d : 0
            box.slider.maximumValue = Float(max(dur, 0.01))
            done = false; err = false
            box.hint.isHidden = true
            player.play()
            box.playIco.mode = 1
            updateTime(0)
        case .failed:
            err = true
            box.hint.text = "Cannot play clip"
            box.hint.isHidden = false
            box.setNeedsLayout()
            box.playIco.mode = 0
        default: break
        }
    }

    private func ended() {
        done = true
        box.hint.text = "Tap to replay"
        box.hint.isHidden = false
        box.setNeedsLayout()
        box.playIco.mode = 0
        box.slider.value = box.slider.maximumValue
        updateTime(dur)
    }

    private func tick(_ t: Double) {
        guard !seeking, !err, !done else { return }
        box.slider.value = Float(min(max(t, 0), max(dur, 0.01)))
        updateTime(t)
    }

    private func updateTime(_ pos: Double) {
        let text = fmtTime(pos) + " / " + fmtTime(dur)
        let lengthChanged = text.count != box.timeL.text?.count
        box.timeL.text = text
        if lengthChanged { box.setNeedsLayout() }
    }

    private func seek(_ s: Double) {
        player.seek(to: CMTime(seconds: s, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    /// APK `runnable`: ended / "Tap to replay" -> from the start; else play <-> pause.
    @objc private func onTapPicture() {
        guard !err else { return }
        if done || !box.hint.isHidden {
            done = false
            box.hint.isHidden = true
            seek(0)
            player.play()
            box.playIco.mode = 1
            return
        }
        if player.rate != 0 {
            player.pause(); box.playIco.mode = 0
        } else {
            player.play(); box.playIco.mode = 1
        }
    }

    @objc private func sliderDown() {
        seeking = true
        wasPlaying = player.rate != 0
        if wasPlaying { player.pause() }
    }

    @objc private func sliderMoved() {
        guard !err else { return }
        let v = Double(box.slider.value)
        seeking = true
        seek(v)
        updateTime(v)
    }

    @objc private func sliderUp() {
        seeking = false
        guard !err else { return }
        done = false
        box.hint.isHidden = true
        seek(Double(box.slider.value))
        if wasPlaying { player.play(); box.playIco.mode = 1 } else { box.playIco.mode = 0 }
    }

    @objc private func onClose() { Self.closeAll() }

    private func close() {
        player.pause()
        if let o = timeObs { player.removeTimeObserver(o); timeObs = nil }
        statusObs?.invalidate(); statusObs = nil
        if let e = endObs { NotificationCenter.default.removeObserver(e); endObs = nil }
        box.video.playerLayer.player = nil
        host.onLayout = nil
        host.removeFromSuperview()
    }
}
