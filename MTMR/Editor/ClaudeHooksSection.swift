//
//  ClaudeHooksSection.swift
//  Stripe
//
//  The Claude Code item's "Claude Code Hooks" section: whether Claude Code is
//  connected (its hooks in settings.json), and a button to connect or disconnect
//  it, for each of its config folders (see ClaudeConfig). The hooks are Claude Buddy's, so it and Stripe share them.
//

import SwiftUI

final class ClaudeHooksModel: ObservableObject {
    struct Folder: Identifiable {
        let url: URL
        let state: ClaudeHooks.State
        var id: String { url.path }
        var name: String { ClaudeConfig.name(url) }
    }

    @Published var folders = ClaudeHooksModel.read()
    @Published var message: String?

    private static func read() -> [Folder] {
        ClaudeConfig.folders().map { Folder(url: $0, state: ClaudeHooks.state(of: $0)) }
    }

    func refresh() { folders = Self.read() }

    func install(_ folder: Folder) {
        message = ClaudeHooks.install(in: folder.url) ?? "Connected. Claude Code sessions you start from now on show on the bar."
        refresh()
    }

    func uninstall(_ folder: Folder) {
        message = ClaudeHooks.uninstall(from: folder.url) ?? "Disconnected \(folder.name)."
        refresh()
    }
}

struct ClaudeHooksSection: View {
    @ObservedObject var model = ClaudeHooksModel()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(model.folders) { folder in
                row(folder)
            }
            if model.folders.count > 1 {
                Text("Apps that run Claude Code themselves, such as T3 Code, can give each account a folder of its own. Connect the ones you use.")
                    .font(.caption).foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 6)
            }
            if let message = model.message {
                Text(message).font(.caption).foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 6)
            }
        }
        .onAppear { model.refresh() }
    }

    /// "Claude Code" while there's only ~/.claude; else each folder by name.
    private func label(_ folder: ClaudeHooksModel.Folder) -> String {
        model.folders.count > 1 ? folder.name : "Claude Code"
    }

    @ViewBuilder private func row(_ folder: ClaudeHooksModel.Folder) -> some View {
        switch folder.state {
        case let .installed(statusLine):
            FieldRow(label: label(folder), help: "Hooks in \(folder.name)/settings.json, shared with Claude Buddy") {
                HStack(spacing: 10) {
                    StatusBadge(text: "Connected", color: .green)
                    Button("Disconnect") { model.uninstall(folder) }
                }
            }
            if !statusLine {
                FieldRow(label: "Context limit",
                         help: "Your own status line runs instead of Claude Buddy's, so the context limit isn't recorded") {
                    StatusBadge(text: "Not recorded", color: .orange)
                }
            }
        case .notInstalled:
            FieldRow(label: label(folder),
                     help: "Adds hooks to \(folder.name)/settings.json (backed up first), so the bar knows what Claude is doing") {
                HStack(spacing: 10) {
                    StatusBadge(text: "Not connected", color: .secondary)
                    Button("Connect") { model.install(folder) }
                }
            }
        case .unreadable:
            FieldRow(label: label(folder), help: "\(folder.name)/settings.json isn't valid JSON, so Stripe leaves it alone") {
                StatusBadge(text: "Can't connect", color: .red)
            }
        }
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
