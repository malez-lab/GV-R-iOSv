import SwiftUI

/// The app's pop ups (messages, Donate, WebRTC QR): a rounded card that grows from far away over a dimmed screen.
struct GvPopups: View {
    @ObservedObject var vm: ViewModel

    private var qrText: String? { if case .qr(let t)? = vm.sheet { return t }; return nil }
    private var donate: Bool { if case .donate? = vm.sheet { return true }; return false }
    private var open: Bool { vm.alertInfo != nil || donate || qrText != nil }
    private var zoom: AnyTransition { .scale(scale: 0.3).combined(with: .opacity) }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                if open {
                    Color.black.opacity(0.6).ignoresSafeArea().transition(.opacity)
                }
                if donate {
                    card(geo.size, fill: true) { DonateView(onClose: { vm.sheet = nil }) }.transition(zoom)
                }
                if let t = qrText {
                    card(geo.size, fill: true) { QrDialog(text: t, onClose: { vm.sheet = nil }) }.transition(zoom)
                }
                if let a = vm.alertInfo {
                    card(geo.size, fill: false) { message(a) }.transition(zoom)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .animation(.spring(response: 0.32, dampingFraction: 0.8), value: open)
        }
        .allowsHitTesting(open)
    }

    private func card<C: View>(_ size: CGSize, fill: Bool, @ViewBuilder content: () -> C) -> some View {
        content()
            .padding(4)
            .background(Color(white: 48.0 / 255.0))
            .cornerRadius(18)
            .shadow(color: .black.opacity(0.6), radius: 14, y: 8)
            .frame(maxWidth: min(size.width - 32, 360), maxHeight: fill ? size.height - 24 : nil)
    }

    private func message(_ a: AlertInfo) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(a.title).font(.system(size: 20, weight: .bold)).foregroundColor(.white)
            Text(a.message).font(.system(size: 15)).foregroundColor(Color(white: 0.87))
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Spacer()
                if let act = a.action {
                    button("Cancel") { vm.alertInfo = nil }
                    button(a.actionTitle ?? "OK") { vm.alertInfo = nil; act() }
                } else if let u = a.url {
                    button("Later") { vm.alertInfo = nil }
                    button("Open") { vm.alertInfo = nil; UIApplication.shared.open(u) }
                } else {
                    button("OK") { vm.alertInfo = nil }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func button(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 14, weight: .bold))
                .foregroundColor(Color(red: 1, green: 164.0 / 255.0, blue: 0))
                .padding(.horizontal, 14).padding(.vertical, 10)
                .contentShape(Rectangle())
        }
    }
}
