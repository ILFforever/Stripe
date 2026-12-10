//
//  ClaudeHooksSection.swift
//  Stripe
//
//  The Claude Code item's "Claude Code Hooks" section: whether Claude Code is
//  connected (its hooks in ~/.claude/settings.json), and a button to connect or
//  disconnect it. The hooks are Claude Buddy's, so it and Stripe share them.
//

import SwiftUI

final class ClaudeHooksModel: ObservableObject {
    @Published var state = ClaudeHooks.state
    @Published var message: String?

    func refresh() { state = ClaudeHooks.state }

    func install() {
        message = ClaudeHooks.install() ?? "Connected. Claude Code sessions you start from now on show on the bar."
        refresh()
    }

    func uninstall() {
        message = ClaudeHooks.uninstall() ?? "Disconnected. A backup of settings.json is next to it."
        refresh()
    }
}

struct ClaudeHooksSection: View {
    @ObservedObject var model = ClaudeHooksModel()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            switch model.state {
            case let .installed(statusLine):
                FieldRow(label: "Claude Code", help: "Hooks in ~/.claude/settings.json, shared with Claude Buddy") {
                    HStack(spacing: 10) {
                        StatusBadge(text: "Connected", color: .green)
                        Button("Disconnect") { model.uninstall() }
                    }
                }
                if !statusLine {
                    FieldRow(label: "Context limit",
                             help: "Your own status line runs instead of Claude Buddy's, so the context limit isn't recorded") {
                        StatusBadge(text: "Not recorded", color: .orange)
                    }
                }
            case .notInstalled:
                FieldRow(label: "Claude Code",
                         help: "Adds hooks to ~/.claude/settings.json (backed up first), so the bar knows what Claude is doing") {
                    HStack(spacing: 10) {
                        StatusBadge(text: "Not connected", color: .secondary)
                        Button("Connect") { model.install() }.keyboardShortcut(.defaultAction)
                    }
                }
            case .unreadable:
                FieldRow(label: "Claude Code", help: "~/.claude/settings.json isn't valid JSON, so Stripe leaves it alone") {
                    StatusBadge(text: "Can't connect", color: .red)
                }
            }
            if let message = model.message {
                Text(message).font(.caption).foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 6)
            }
        }
        .onAppear { model.refresh() }
    }
}

/// A dot and a word, for a connection's state.
struct StatusBadge: View {
    let text: String
    let color: Color

    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(text).font(.system(size: 12)).foregroundColor(.secondary)
        }
    }
}
