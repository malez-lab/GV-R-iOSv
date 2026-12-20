import AVFoundation
import SwiftUI
import UIKit

/// Port of the APK's replay popup (`RepPop.make`): a floating, draggable and resizable box with an orange border
/// (not the iOS system player). Header "REPLAY BEFORE LOSS" with a close cross, the picture (tap = play / pause,
/// "Tap to replay" when it ended), and a bottom bar with play / pause, an orange seek bar, "m:ss / m:ss" and an
/// export button (iOS share sheet instead of the APK's save to Downloads).
/// Position and size are remembered between openings, like the APK's `lastX/lastY/lastW/lastH`.
private let gvOrange = Color(red: 1.0, green: 0.647, blue: 0.0)   // APK ORANGE 0xFFFFA500

/// AVPlayerLayer without any system controls.
private final class PlayerLayerView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}

private struct PlayerSurface: UIViewRepresentable {
    let player: AVPlayer
    func makeUIView(context: Context) -> PlayerLayerView {
        let v = PlayerLayerView()
        v.backgroundColor = .black
        v.playerLayer.player = player
        v.playerLayer.videoGravity = .resizeAspect
        return v
    }
    func updateUIView(_ v: PlayerLayerView, context: Context) {}
}

final class ReplayModel: ObservableObject {
    let player: AVPlayer
    @Published var pos = 0.0
    @Published var dur = 0.0
    @Published var playing = false
    @Published var ended = false
    private var timeObs: Any?
    private var endObs: NSObjectProtocol?

    init(url: URL) {
        player = AVPlayer(url: url)
        timeObs = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.1, preferredTimescale: 600),
                                                 queue: .main) { [weak self] t in
            guard let self = self else { return }
            if let d = self.player.currentItem?.duration.seconds, d.isFinite, d > 0 { self.dur = d }
            if !self.ended { self.pos = min(t.seconds, max(self.dur, t.seconds)) }
            self.playing = self.player.rate != 0
        }
        endObs = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime,
                                                        object: player.currentItem, queue: .main) { [weak self] _ in
            self?.ended = true; self?.playing = false
        }
    }

    deinit {
        if let o = timeObs { player.removeTimeObserver(o) }
        if let e = endObs { NotificationCenter.default.removeObserver(e) }
        player.pause()
    }

    func play() {
        if ended { seek(0); ended = false }
        player.play(); playing = true
    }
    func pause() { player.pause(); playing = false }
    func toggle() { playing ? pause() : play() }
    func seek(_ s: Double) {
        ended = false
        pos = s
        player.seek(to: CMTime(seconds: s, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }
}

struct ReplayPopup: View {
    let url: URL
    let bounds: CGSize
    let onClose: () -> Void
    let onExport: (URL) -> Void

    @StateObject private var m: ReplayModel
    @State private var size: CGSize
    @State private var origin: CGPoint
    @State private var dragStart: CGPoint?
    @State private var sizeStart: CGSize?

    private static var lastSize: CGSize?
    private static var lastOrigin: CGPoint?
    private let headH: CGFloat = 34, barH: CGFloat = 44
    private let minW: CGFloat = 260, minH: CGFloat = 200

    init(url: URL, bounds: CGSize, onClose: @escaping () -> Void, onExport: @escaping (URL) -> Void) {
        self.url = url; self.bounds = bounds; self.onClose = onClose; self.onExport = onExport
        _m = StateObject(wrappedValue: ReplayModel(url: url))
        let w = min(max(bounds.width * 0.92, 260), 560)
        let defSize = CGSize(width: w, height: w * 9 / 16 + 34 + 44)
        let s = Self.lastSize ?? defSize
        _size = State(initialValue: s)
        _origin = State(initialValue: Self.lastOrigin ?? CGPoint(x: (bounds.width - s.width) / 2,
                                                                 y: max(40, (bounds.height - s.height) / 3)))
    }

    private func clampOrigin(_ o: CGPoint, _ s: CGSize) -> CGPoint {
        CGPoint(x: min(max(o.x, 0), max(bounds.width - s.width, 0)),
                y: min(max(o.y, 0), max(bounds.height - s.height, 0)))
    }

    private func fmt(_ s: Double) -> String {
        let t = Int(max(0, s).rounded()); return "\(t / 60):" + String(format: "%02d", t % 60)
    }

    var body: some View {
        VStack(spacing: 0) {
            // header: title (drag handle) + close cross
            HStack(spacing: 0) {
                Text("REPLAY BEFORE LOSS")
                    .font(.system(size: 12, weight: .bold)).foregroundColor(gvOrange)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 12)
                Button(action: onClose) {
                    Text("\u{2715}").font(.system(size: 16, weight: .bold)).foregroundColor(.white)
                        .frame(width: 44, height: headH)
                }
            }
            .frame(height: headH).background(Color.black.opacity(0.9))
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 2)
                .onChanged { v in
                    if dragStart == nil { dragStart = origin }
                    origin = clampOrigin(CGPoint(x: dragStart!.x + v.translation.width,
                                                 y: dragStart!.y + v.translation.height), size)
                }
                .onEnded { _ in dragStart = nil; Self.lastOrigin = origin })

            // picture
            ZStack {
                PlayerSurface(player: m.player)
                if m.ended {
                    Text("Tap to replay").font(.system(size: 15, weight: .semibold)).foregroundColor(.white)
                        .padding(.horizontal, 16).padding(.vertical, 8).background(Color.black.opacity(0.6))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.black)
            .contentShape(Rectangle())
            .onTapGesture { m.toggle() }

            // bottom bar: play / pause, seek, time, export
            HStack(spacing: 8) {
                Button { m.toggle() } label: {
                    Image(systemName: m.playing ? "pause.fill" : "play.fill").font(.system(size: 18))
                        .foregroundColor(gvOrange).frame(width: 34, height: barH)
                }
                Slider(value: Binding(get: { min(m.pos, max(m.dur, 0.01)) }, set: { m.seek($0) }),
                       in: 0...max(m.dur, 0.01))
                    .accentColor(gvOrange)
                Text("\(fmt(m.pos)) / \(fmt(m.dur))")
                    .font(.system(size: 11).monospacedDigit()).foregroundColor(.white).lineLimit(1)
                    .fixedSize()
                Button { m.pause(); onExport(url) } label: {
                    Image(systemName: "square.and.arrow.up").font(.system(size: 18))
                        .foregroundColor(gvOrange).frame(width: 34, height: barH)
                }
            }
            .padding(.horizontal, 6).frame(height: barH).background(Color.black.opacity(0.9))
        }
        .frame(width: size.width, height: size.height)
        .background(Color.black)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(gvOrange, lineWidth: 2))
        .overlay(alignment: .bottomTrailing) {
            // resize handle, bottom-right corner
            Image(systemName: "arrow.up.left.and.arrow.down.right").font(.system(size: 11, weight: .bold))
                .foregroundColor(gvOrange).frame(width: 34, height: 34).contentShape(Rectangle())
                .offset(y: -barH - 2)
                .gesture(DragGesture(minimumDistance: 2)
                    .onChanged { v in
                        if sizeStart == nil { sizeStart = size }
                        let w = min(max(sizeStart!.width + v.translation.width, minW), bounds.width - origin.x)
                        let h = min(max(sizeStart!.height + v.translation.height, minH), bounds.height - origin.y)
                        size = CGSize(width: w, height: h)
                    }
                    .onEnded { _ in sizeStart = nil; Self.lastSize = size })
        }
        .position(x: origin.x + size.width / 2, y: origin.y + size.height / 2)
        .onAppear { m.play() }
        .onDisappear { m.pause() }
    }
}
