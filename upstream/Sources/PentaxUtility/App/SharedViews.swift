import SwiftUI

/// The camera's name and connection state, as shown at the top of a tool.
struct CameraHeader<Trailing: View>: View {
    @ObservedObject var session: CameraSession
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Circle()
                .fill(statusColor)
                .frame(width: 11, height: 11)
            VStack(alignment: .leading, spacing: 2) {
                Text(session.camera?.displayName ?? "No camera")
                    .font(.title2.weight(.semibold))
                Text(session.statusText)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            trailing()
        }
    }

    private var statusColor: Color {
        switch session.mode {
        case .tethered: return .green
        case .basic: return .yellow
        case .connecting: return .orange
        case .searching, .stopped: return .gray
        }
    }
}

extension CameraHeader where Trailing == EmptyView {
    init(session: CameraSession) {
        self.init(session: session) { EmptyView() }
    }
}

/// The current problem, if any, with a button to dismiss it.
struct ProblemBanner: View {
    @ObservedObject var session: CameraSession

    var body: some View {
        if let text = session.problem {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                Text(text).font(.callout).textSelection(.enabled)
                Spacer()
                Button {
                    session.dismissProblem()
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.borderless)
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.12)))
        }
    }
}

/// Shown by a tool that needs Pentax control mode when it isn't active.
struct NeedsControlMode: View {
    @ObservedObject var session: CameraSession
    let what: String

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "cable.connector")
                .font(.system(size: 34))
                .foregroundStyle(.secondary)
            Text(title).font(.title3.weight(.semibold))
            Text(detail)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .frame(maxWidth: 440)
            if session.mode == .basic || session.mode == .stopped {
                Button("Reconnect") { session.reconnect() }
            }
        }
        .padding(30)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var title: String {
        switch session.mode {
        case .searching: return "No camera connected"
        case .connecting: return "Connecting…"
        case .basic: return "\(what) needs Pentax control mode"
        case .stopped: return "Not connected"
        case .tethered: return what
        }
    }

    private var detail: String {
        switch session.mode {
        case .searching:
            return "Connect a K-1, K-1 Mark II, KP or K-3 Mark III by USB, with USB set to PTP (MTP) in the camera's menu."
        case .basic:
            if session.camera?.model == nil {
                return "PentaxUtility can't control this camera over USB, so this tool isn't available with it. Camera Info can still read its battery, memory cards and clock, and the tools that take photo files work with its photos."
            }
            return "The camera is connected in basic mode, which can shoot and download but not do this. Check that the camera shows its normal shooting screen, then choose Reconnect."
        default:
            return "Choose Reconnect, or unplug the camera and plug it in again."
        }
    }
}
