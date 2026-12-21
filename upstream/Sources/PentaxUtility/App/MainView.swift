import SwiftUI

/// The main window: a sidebar of tools and the chosen tool beside it. The
/// camera connects as soon as the window opens, whichever tool is shown.
struct MainView: View {
    @ObservedObject var session: CameraSession
    @ObservedObject var settings: AppSettings
    /// The tool last shown, kept between launches.
    @SceneStorage("selectedTool") private var savedTool = Tool.tether.rawValue
    /// The tool shown on the right.
    @State private var selection: Tool = .tether

    var body: some View {
        NavigationSplitView {
            // Each row is a button rather than a List selection: in 0.1.0 a
            // click on a row didn't change the List's selection on a tester's Mac.
            List {
                ForEach(Tool.Group.allCases, id: \.self) { group in
                    Section(group.rawValue) {
                        ForEach(Tool.allCases.filter { $0.group == group }) { tool in
                            Button {
                                choose(tool)
                            } label: {
                                ToolRow(tool: tool, selected: tool == selection)
                            }
                            .buttonStyle(.plain)
                            .listRowInsets(EdgeInsets(top: 1, leading: 6, bottom: 1, trailing: 6))
                        }
                    }
                }
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 200, ideal: 220, max: 280)
        } detail: {
            // .id makes SwiftUI build the new tool's view instead of trying to
            // update the old one in place.
            detail(for: selection)
                .id(selection)
        }
        .onAppear {
            selection = Tool(rawValue: savedTool) ?? .tether
            session.start()
        }
    }

    private func choose(_ tool: Tool) {
        guard tool != selection else { return }
        session.record("Showing tool: \(tool.title)")
        selection = tool
        savedTool = tool.rawValue
    }

    @ViewBuilder private func detail(for tool: Tool) -> some View {
        switch tool {
        case .tether:
            TetherView(session: session, settings: settings)
        case .liveView:
            LiveViewTool(session: session, settings: settings, liveView: session.liveView)
        case .cameraInfo:
            CameraInfoTool(session: session, settings: settings)
        case .hotPixels:
            HotPixelTool(session: session, model: session.hotPixels, bodies: session.bodies)
        case .dustCheck:
            DustCheckTool(session: session, model: session.dustCheck, bodies: session.bodies)
        case .healthLog:
            HealthLogTool(session: session, model: session.healthLog, hotPixels: session.hotPixels, dust: session.dustCheck,
                          bodies: session.bodies)
        case .afFineTune:
            AFFineTuneTool(session: session, model: session.fineTune)
        case .filmScan:
            FilmScanTool(session: session, model: session.filmScan, liveView: session.liveView)
        case .focusStack:
            FocusStackTool(session: session, model: session.focusStack, liveView: session.liveView)
        case .lensTest:
            LensTestTool(session: session, model: session.lensTest)
        case .pixelShift:
            PixelShiftTool(session: session, model: session.pixelShift)
        case .starFocus:
            StarFocusTool(session: session, model: session.starFocus, liveView: session.liveView)
        }
    }
}

private struct ToolRow: View {
    let tool: Tool
    let selected: Bool

    var body: some View {
        HStack {
            Label(tool.title, systemImage: tool.systemImage)
            Spacer()
            if let version = tool.plannedVersion {
                Text(version)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(selected ? Color.white.opacity(0.8) : Color.secondary)
                    .help("Planned for version \(version)")
            }
        }
        .foregroundStyle(selected ? Color.white : tool.plannedVersion == nil ? Color.primary : Color.secondary)
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 5).fill(selected ? Color.accentColor : Color.clear))
        .contentShape(Rectangle())
    }
}

/// Shown for a tool that isn't built yet.
struct PlannedToolView: View {
    let tool: Tool

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: tool.systemImage)
                .font(.system(size: 40))
                .foregroundStyle(.secondary)
            Text(tool.title)
                .font(.title2.weight(.semibold))
            Text(tool.summary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
            if let version = tool.plannedVersion {
                Text("Planned for version \(version).")
                    .foregroundStyle(.secondary)
            }
            if let note = tool.note {
                Text(note)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 420)
            }
        }
        .padding(30)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
