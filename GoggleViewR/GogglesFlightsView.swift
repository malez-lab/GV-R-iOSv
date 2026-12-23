import SwiftUI

// v0.1.15 - fullscreen pages opened from the new button under Replay in the fullscreen map:
//   * GogglesFlightListView : "Flight Data" list (last 3 flights stored on the goggles), pulled on open
//   * GogglesFlightMapScreen: the fullscreen map page for one of them (gvmap.html in flight mode)

private let gvOrange = Color(red: 1.0, green: 0.647, blue: 0.0)

struct GogglesFlightsRoot: View {
    @ObservedObject var store: GogglesFlightStore
    let transport: AccessoryTransport

    var body: some View {
        ZStack {
            Color.black
            switch store.page {
            case .closed:
                EmptyView()
            case .list:
                GogglesFlightListView(store: store, transport: transport)
            case .map(let id):
                GogglesFlightMapScreen(store: store, flightID: id)
            }
        }
    }
}

// MARK: - list page

struct GogglesFlightListView: View {
    @ObservedObject var store: GogglesFlightStore
    let transport: AccessoryTransport

    var body: some View {
        VStack(spacing: 0) {
            header
            statusLine
            openLine
            ScrollView {
                VStack(spacing: 10) {
                    ForEach(store.rows) { row in
                        Button { store.openFlight(row.id) } label: {
                            FlightRowView(row: row)
                        }
                        .buttonStyle(.plain)
                        .disabled(row.state != .ready || store.opening)
                    }
                    if store.rows.isEmpty {
                        Text(emptyText)
                            .font(.system(size: 14))
                            .foregroundColor(.gray)
                            .multilineTextAlignment(.center)
                            .padding(.top, 40)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 20)
            }
        }
        .background(Color.black)
    }

    private var emptyText: String {
        switch store.phase {
        case .working: return "Reading the goggles..."
        case .failed: return "Nothing to show."
        default: return "No flights."
        }
    }

    private var header: some View {
        HStack {
            Button { store.closeAll() } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundColor(.white)
                    .frame(width: 44, height: 44)
                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.gray, lineWidth: 1))
            }
            .accessibilityLabel("Back")
            Spacer()
            Text("Flight Data")
                .font(.system(size: 20, weight: .bold))
                .foregroundColor(.white)
            Spacer()
            Button { store.sync(transport: transport) } label: {
                Text("SYNC")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(gvOrange)
                    .padding(.horizontal, 12)
                    .frame(height: 44)
                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(gvOrange, lineWidth: 1))
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 8)
        .padding(.bottom, 10)
    }

    @ViewBuilder
    private var openLine: some View {
        if let m = store.openMsg {
            HStack(spacing: 8) {
                if store.opening { ProgressView().progressViewStyle(CircularProgressViewStyle(tint: gvOrange)) }
                Text(m).font(.system(size: 13)).foregroundColor(store.opening ? gvOrange : Color(red: 1, green: 0.42, blue: 0.42))
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 10)
        }
    }

    @ViewBuilder
    private var statusLine: some View {
        switch store.phase {
        case .idle:
            EmptyView()
        case .working(let msg):
            HStack(spacing: 8) {
                ProgressView().progressViewStyle(CircularProgressViewStyle(tint: gvOrange))
                Text(msg).font(.system(size: 13)).foregroundColor(.white)
            }
            .padding(.bottom, 10)
        case .done:
            Text("Last 3 flights from the goggles. The pulled logs are erased when you exit the app.")
                .font(.system(size: 12)).foregroundColor(.gray)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 20).padding(.bottom, 10)
        case .failed(let msg):
            Text(msg)
                .font(.system(size: 13)).foregroundColor(Color(red: 1, green: 0.42, blue: 0.42))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 20).padding(.bottom, 10)
        }
    }
}

private struct FlightRowView: View {
    let row: GogglesFlightStore.Row

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(dateText)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundColor(.white)
                Text(subText)
                    .font(.system(size: 13))
                    .foregroundColor(.gray)
            }
            Spacer(minLength: 8)
            status
        }
        .padding(14)
        .frame(maxWidth: .infinity)
        .background(Color(white: 0.11))
        .cornerRadius(8)
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(row.state == .ready ? gvOrange : Color(white: 0.25), lineWidth: 1))
        .contentShape(Rectangle())
    }

    private var dateText: String {
        let f = DateFormatter()
        f.dateFormat = "MMM d, yyyy   HH:mm"
        return f.string(from: row.flight.date)
    }

    private var subText: String {
        var parts = ["Flight record"]
        if let d = row.flight.duration {
            let s = Int(d.rounded())
            parts.append(String(format: "about %d:%02d", s / 60, s % 60))
        }
        parts.append(ByteCountFormatter.string(fromByteCount: Int64(row.flight.size), countStyle: .file))
        return parts.joined(separator: "  |  ")
    }

    @ViewBuilder
    private var status: some View {
        switch row.state {
        case .waiting:
            Text("WAITING").font(.system(size: 12, weight: .bold)).foregroundColor(.gray)
        case .pulling(let p):
            VStack(alignment: .trailing, spacing: 4) {
                Text("\(Int(p * 100))%").font(.system(size: 12, weight: .bold)).foregroundColor(gvOrange)
                ProgressView(value: p).progressViewStyle(LinearProgressViewStyle(tint: gvOrange)).frame(width: 80)
            }
        case .ready:
            Image(systemName: "chevron.right").font(.system(size: 16, weight: .bold)).foregroundColor(gvOrange)
        case .failed(let msg):
            VStack(alignment: .trailing, spacing: 2) {
                Text("FAILED").font(.system(size: 12, weight: .bold)).foregroundColor(Color(red: 1, green: 0.42, blue: 0.42))
                Text(msg).font(.system(size: 10)).foregroundColor(.gray).lineLimit(2).frame(maxWidth: 140, alignment: .trailing)
            }
        }
    }
}

// MARK: - map page

struct GogglesFlightMapScreen: View {
    @ObservedObject var store: GogglesFlightStore
    let flightID: String

    var body: some View {
        FlightMapPanel(json: store.trackJSON(flightID), onBack: { store.backToList() })
            .background(Color.black)
    }
}
