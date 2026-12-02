import SwiftUI
import UIKit

/// Settings, Mac only: the switch that lets Claude (Claude Desktop, Claude Code) work in BOMBOCUT, and how to
/// connect it.
struct ClaudeSettings: View {
    @ObservedObject private var link = MCPListener.shared
    @State private var on = MCPListener.isOn
    @State private var copied: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            OnOffRow(title: "Let Claude edit with you",
                     subtitle: "Claude on this Mac (Claude Desktop or Claude Code) can read the open project, its timeline and captions, look at frames and make edits. Each edit is one undo step. What Claude reads goes to Claude, so to Anthropic. BOMBOCUT itself sends nothing, and only apps on this Mac can connect.",
                     isOn: on) { v in
                on = v
                link.setOn(v)
            }
            .padding(14)
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 14))

            if on {
                status
                setup("Claude Desktop: Settings > Developer > Edit Config, paste this into the file, then quit and open Claude again.",
                      MCPListener.desktopConfig)
                setup("Claude Code: run this in Terminal.", MCPListener.codeCommand)
            }
        }
    }

    private var status: some View {
        HStack(spacing: 8) {
            Circle().fill(statusColor).frame(width: 9, height: 9)
            Text(statusText).font(.pFootnote.weight(.semibold)).foregroundStyle(Theme.muted)
        }
        .padding(.horizontal, 4)
    }

    private var statusColor: Color {
        switch link.state {
        case .listening: return link.connected > 0 ? Theme.accent : .white.opacity(0.5)
        case .failed: return .red
        case .off: return .white.opacity(0.3)
        }
    }

    private var statusText: String {
        switch link.state {
        case .listening: return loc(link.connected > 0 ? "Claude is connected" : "Waiting for Claude")
        case .failed(let why): return String(format: loc("Couldn't start: %@"), why)
        case .off: return loc("Off")
        }
    }

    private func setup(_ hint: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(loc(hint)).font(.pFootnote.weight(.semibold)).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .top) {
                Text(verbatim: text).font(.system(.footnote, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button {
                    UIPasteboard.general.string = text
                    copied = text
                } label: {
                    Text(loc(copied == text ? "Copied" : "Copy")).font(.pFootnote.weight(.bold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 12).frame(height: 30)
                        .background(Theme.accent, in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 14))
    }
}
