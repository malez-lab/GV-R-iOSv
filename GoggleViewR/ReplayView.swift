import AVKit
import SwiftUI

/// Port of the APK's replay popup (`RepPop`), reduced to what SAVE MAP needs: plays the saved clip
/// (`GoggleView_replay_*.mp4`) and lets the user share / save it from the iOS share sheet.
struct ReplayView: View {
    let url: URL
    @Environment(\.presentationMode) private var presentation
    @State private var player: AVPlayer
    @State private var showShare = false

    init(url: URL) {
        self.url = url
        _player = State(initialValue: AVPlayer(url: url))
    }

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()
            VideoPlayer(player: player).ignoresSafeArea()
            HStack {
                Button("Close") { presentation.wrappedValue.dismiss() }
                Spacer()
                Text(url.lastPathComponent).font(.caption).lineLimit(1).truncationMode(.middle)
                Spacer()
                Button("Export") { showShare = true }
            }
            .padding(12)
            .foregroundColor(.white)
            .background(Color.black.opacity(0.55))
        }
        .onAppear { player.seek(to: .zero); player.play() }
        .onDisappear { player.pause() }
        .sheet(isPresented: $showShare) { ShareSheet(url: url) }
    }
}
