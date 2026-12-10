//
//  MusicPlayer.swift
//  Stripe
//
//  Which app play starts when nothing is loaded. The play key reaches whichever
//  app has a track (playing or paused), but when none has, macOS answers it by
//  opening Apple Music. With a player chosen ("player": a bundle id, on Now
//  Playing and the Play key), Stripe starts that app instead: apps that take
//  AppleScript (Spotify, Music, VLC) are told to play; others (YouTube Music…)
//  are opened, since they can't be told to play until they're running. Once the
//  app has played something, the play key reaches it as usual.
//

import AppKit

enum MusicPlayer {
    static let appleMusic = "com.apple.Music"

    /// The last player an item asked for, for controls that belong to no item
    /// (the Now Playing panel, side controls).
    static var preferred: String?

    /// Players worth offering in Settings, when installed.
    static let known: [(id: String, name: String)] = [
        ("com.apple.Music", "Apple Music"),
        ("com.spotify.client", "Spotify"),
        ("com.github.th-ch.youtube-music", "YouTube Music"),
        ("com.tidal.desktop", "TIDAL"),
        ("com.deezer.deezer-desktop", "Deezer"),
        ("com.amazon.music", "Amazon Music"),
        ("org.videolan.vlc", "VLC"),
        ("com.colliderli.iina", "IINA"),
    ]

    /// Apps that take "tell application … to play".
    private static let scriptable: Set<String> = ["com.apple.Music", "com.spotify.client", "org.videolan.vlc"]

    static func isInstalled(_ id: String) -> Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) != nil
    }

    static func name(of id: String) -> String {
        if let known = known.first(where: { $0.id == id }) { return known.name }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return id }
        return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }

    /// Play/pause: the play key while an app has a track; otherwise starts `player`.
    static func playPause(player: String? = nil) {
        let player = player ?? preferred
        let nowPlaying = NowPlaying.shared
        let hasTrack = nowPlaying.appPID != 0 && NSRunningApplication(processIdentifier: nowPlaying.appPID) != nil
        // Unknown (the helper hasn't answered) or a track loaded: the key does the right thing.
        guard nowPlaying.isPlaying != nil, !hasTrack, let id = player, id != appleMusic else {
            NowPlaying.press(NX_KEYTYPE_PLAY)
            return
        }
        start(id)
    }

    private static func start(_ id: String) {
        if scriptable.contains(id) {
            DispatchQueue.appleScriptQueue.async {
                var error: NSDictionary?
                NSAppleScript(source: "tell application id \"\(id)\" to play")?.executeAndReturnError(&error)
                if let error = error { NSLog("Stripe: couldn't start \(id): \(error)") }
            }
            return
        }
        if let running = NSRunningApplication.runningApplications(withBundleIdentifier: id).first {
            // Running but nothing loaded: bring it forward to pick something to play.
            running.activate(options: [.activateIgnoringOtherApps])
            return
        }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else {
            NowPlaying.press(NX_KEYTYPE_PLAY)
            return
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: configuration)
    }
}
