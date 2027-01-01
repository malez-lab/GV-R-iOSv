import SwiftUI

// v0.1.15 - fullscreen pages opened from the new button under Replay in the fullscreen map:
//   * GogglesFlightListView : "Flight Data" list (last 3 flights stored on the goggles), pulled on open
//   * GogglesFlightMapScreen: the fullscreen map page for one of them (gvflight.html, with ADD FOR SAVE MAP)

private let gvOrange = Color(red: 1.0, green: 0.647, blue: 0.0)

struct GogglesFlightsRoot: View {
    @ObservedObject var store: GogglesFlightStore
    let transport: AccessoryTransport
    let onAddForSave: (String) -> Void

    var body: some View {
        ZStack {
            Color(red: 0x24 / 255.0, green: 0x1D / 255.0, blue: 0x17 / 255.0)
            switch store.page {
            case .closed:
                EmptyView()
            case .list:
                GogglesFlightListView(store: store, transport: transport)
            case .map(let id):
                FlightMapPanel(json: store.trackJSON(id), onBack: { GvAnim.run(.back) { store.backToList() } },
                               onAddForSave: { onAddForSave(store.trackJSON(id)) })
                    .background(Color.black)
            }
        }
    }
}

// MARK: - list page (APK mod.gvflights.FlightsActivity, same sizes and colours)

private let gvStroke = Color(white: 165.0 / 255.0)
private let gvDim = Color(white: 107.0 / 255.0)

/// APK `FlightsActivity.Chevron`
private struct BackChevron: Shape {
    func path(in r: CGRect) -> Path {
        let m = min(r.width, r.height) * 0.3
        var p = Path()
        p.move(to: CGPoint(x: r.midX + m * 0.45, y: r.midY - m))
        p.addLine(to: CGPoint(x: r.midX - m * 0.55, y: r.midY))
        p.addLine(to: CGPoint(x: r.midX + m * 0.45, y: r.midY + m))
        return p
    }
}

struct GogglesFlightListView: View {
    @ObservedObject var store: GogglesFlightStore
    let transport: AccessoryTransport

    private static let idle = "Last 3 flights from the goggles. The pulled logs are erased when you exit the app."

    var body: some View {
        VStack(spacing: 0) {
            header
            statusLine
            ScrollView {
                VStack(spacing: 10) {
                    // like the APK the cards appear together, once every log has been read
                    if store.phase == .done {
                        ForEach(store.rows.filter { $0.state == .ready }) { row in
                            Button { if store.page == .list { store.openFlight(row.id) } } label: { FlightRowView(row: row) }
                                .buttonStyle(.plain)
                                .disabled(row.log == nil || store.opening)
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 20)
            }
        }
        .background(Color(red: 0x24 / 255.0, green: 0x1D / 255.0, blue: 0x17 / 255.0))
        .contentShape(Rectangle())
        // swipe left -> right = the "<" button (back to the fullscreen map)
        .simultaneousGesture(DragGesture(minimumDistance: 30).onEnded { g in
            if g.translation.width > 80 && abs(g.translation.height) < g.translation.width * 0.6 { GvAnim.run(.back) { store.closeAll() } }
        })
    }

    private var header: some View {
        ZStack {
            Text("Flight Data")
                .font(.system(size: 17, weight: .bold))
                .foregroundColor(.white)
            HStack {
                Button { GvAnim.run(.back) { store.closeAll() } } label: {
                    BackChevron()
                        .stroke(Color.white, style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
                        .frame(width: 40, height: 36)
                        .overlay(RoundedRectangle(cornerRadius: 4).stroke(gvStroke, lineWidth: 1))
                        .contentShape(Rectangle())
                }
                .buttonStyle(HeaderPressStyle())
                .accessibilityLabel("Back")
                Spacer()
                Button { store.sync(transport: transport) } label: {
                    Text("SYNC")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(gvOrange)
                        .padding(.horizontal, 10)
                        .frame(height: 36)
                        .overlay(RoundedRectangle(cornerRadius: 4).stroke(gvOrange, lineWidth: 1))
                        .contentShape(Rectangle())
                }
                .buttonStyle(HeaderPressStyle())
                .opacity(busy ? 0.4 : 1)
                .disabled(busy)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    private var busy: Bool {
        if store.opening { return true }
        if case .working = store.phase { return true }
        return false
    }

    /// The single status line of the APK: progress, errors, or the idle text.
    private var statusText: String {
        if let m = store.openMsg { return m }
        switch store.phase {
        case .working(let msg):
            if let i = store.rows.firstIndex(where: { if case .pulling = $0.state { return true } else { return false } }) {
                return "Reading the goggles... \(i + 1)/\(store.rows.count)"
            }
            return msg
        case .failed(let msg):
            return msg
        case .done:
            let got = store.rows.filter { $0.state == .ready }.count
            if got < store.rows.count { return "Got \(got) of \(store.rows.count) flights. Tap SYNC to get the rest." }
            return Self.idle
        case .idle:
            return Self.idle
        }
    }

    private var statusLine: some View {
        HStack(spacing: 0) {
            if busy {
                ProgressView()
                    .progressViewStyle(CircularProgressViewStyle(tint: .white))
                    .scaleEffect(0.9)
                    .frame(width: 18, height: 18)
            }
            Text(statusText)
                .font(.system(size: 13))
                .foregroundColor(.white)
                .padding(.leading, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 20)
        .padding(.top, 10)
        .padding(.bottom, 12)
    }
}

private struct FlightRowView: View {
    let row: GogglesFlightStore.Row

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.system(size: 17, weight: .bold)).foregroundColor(.white)
            Text(subtitle).font(.system(size: 13)).foregroundColor(Color(white: 208.0 / 255.0))
            Text(detail).font(.system(size: 13)).foregroundColor(gvDim)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Color(white: 28.0 / 255.0))
        .cornerRadius(8)
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.white.opacity(0.25), lineWidth: 1))
        .contentShape(Rectangle())
    }

    private var title: String {
        guard let log = row.log else { return row.flight.id.components(separatedBy: "/").last ?? row.flight.id }
        let f = DateFormatter()
        f.dateFormat = "MMM d, yyyy   HH:mm"
        return f.string(from: Date(timeIntervalSince1970: Double(log.startMs) / 1000.0))
    }

    private var subtitle: String {
        guard let log = row.log else { return row.parseError ?? "" }
        return log.aircraft.isEmpty ? "Goggles session" : log.aircraft
    }

    private var detail: String {
        guard let log = row.log else { return "This log format is not supported yet." }
        let dist = log.distanceM >= 1000 ? String(format: "%.2f km", log.distanceM / 1000) : "\(whole(log.distanceM)) m"
        let t = whole(log.totalS)
        let m = t / 60, s = t % 60
        return "\(m) minute\(m == 1 ? "" : "s") \(s) second\(s == 1 ? "" : "s")   •   D: \(dist)   •   H: \(whole(log.maxH)) m"
    }

    /// Rounded, and 0 for the nonsense a damaged header can hold (Int() would crash on NaN).
    private func whole(_ v: Double) -> Int { v.isFinite && abs(v) < 1e9 ? Int(v.rounded()) : 0 }
}

/// Press highlight for the header buttons ("<" and SYNC), same blue as the map buttons.
private struct HeaderPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                RoundedRectangle(cornerRadius: 4)
                    .fill(Color(red: 0x33 / 255.0, green: 0xB5 / 255.0, blue: 0xE5 / 255.0))
                    .opacity(configuration.isPressed ? 0.4 : 0)
            )
    }
}
