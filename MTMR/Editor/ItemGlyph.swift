//
//  ItemGlyph.swift
//  Stripe
//
//  An item's icon in Settings: an SF Symbol, or for Claude Code its own mascot
//  (ItemGlyph.claude), as Claude Buddy shows it, since there's no symbol for it.
//

import SwiftUI

struct ItemGlyph: View {
    static let claude = "claude.mascot"
    let symbol: String
    /// The mascot's height; symbols size with the font instead.
    var height: CGFloat = 14

    init(_ symbol: String, height: CGFloat = 14) {
        self.symbol = symbol
        self.height = height
    }

    var body: some View {
        if symbol == ItemGlyph.claude {
            Image(nsImage: MascotRenderer.icon)
                .resizable()
                .interpolation(.none)
                .aspectRatio(contentMode: .fit)
                .frame(height: height)
        } else {
            Image(systemName: symbol)
        }
    }
}

/// Picks an app: the suggested ones that are installed, the current one if it's
/// another, and "Other App…" to choose any from Applications.
struct AppPicker: View {
    let suggested: [(id: String, name: String)]
    let fallback: String
    @Binding var value: String

    var body: some View {
        let installed = suggested.filter { MusicPlayer.isInstalled($0.id) }
        let choices = installed.contains { $0.id == value } ? installed : installed + [(value, MusicPlayer.name(of: value))]
        Menu {
            ForEach(choices, id: \.id) { choice in
                Button(action: { value = choice.id }) {
                    if let icon = AppPicker.icon(choice.id) { Image(nsImage: icon) }
                    Text(choice.name)
                }
            }
            Divider()
            Button("Other App…", action: chooseOther)
        } label: {
            HStack(spacing: 6) {
                if let icon = AppPicker.icon(value) { Image(nsImage: icon) }
                Text(MusicPlayer.name(of: value))
            }
        }
        .fixedSize()
    }

    private static func icon(_ id: String) -> NSImage? {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        icon.size = NSSize(width: 16, height: 16)
        return icon
    }

    private func chooseOther() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.canChooseDirectories = false
        panel.prompt = "Choose"
        guard panel.runModal() == .OK, let url = panel.url,
              let id = Bundle(url: url)?.bundleIdentifier else { return }
        value = id
    }
}
