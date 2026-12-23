//
//  ClaudeConfigTests.swift
//  StripeTests
//
//  Claude Code's config folders: which there are, where each keeps its login,
//  and connecting one without disturbing its settings.
//

import Foundation
import Testing

@Suite struct ClaudeConfigTests {
    private func temporaryFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("stripe-claude-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test func folderOfATranscript() {
        #expect(ClaudeConfig.folder(ofTranscript: "/Users/a/.claude-work/projects/-Users-a-x/1.jsonl")?.path == "/Users/a/.claude-work")
        #expect(ClaudeConfig.folder(ofTranscript: "/Users/a/1.jsonl") == nil)
        #expect(ClaudeConfig.folder(ofTranscript: "") == nil)
    }

    @Test func loginOfEachFolder() {
        let other = URL(fileURLWithPath: "/Users/a/.claude-work")
        #expect(ClaudeConfig.keychainService(ClaudeConfig.standard) == "Claude Code-credentials")
        // printf %s /Users/a/.claude-work | shasum -a 256
        #expect(ClaudeConfig.keychainService(other) == "Claude Code-credentials-c7ed87c8")
        #expect(ClaudeConfig.accountFile(ClaudeConfig.standard).path == ClaudeConfig.home.path + "/.claude.json")
        #expect(ClaudeConfig.accountFile(other).path == "/Users/a/.claude-work/.claude.json")
    }

    @Test func foldersBesideTheStandardOne() throws {
        let home = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: home) }
        for path in [".claude/projects", ".claude-work/projects", ".claude-unused", ".claudette/projects"] {
            try FileManager.default.createDirectory(at: home.appendingPathComponent(path), withIntermediateDirectories: true)
        }
        try FileManager.default.createSymbolicLink(at: home.appendingPathComponent(".claude-link"),
                                                   withDestinationURL: home.appendingPathComponent(".claude-work"))
        let found = ClaudeConfig.beside(home)
        #expect(found.map(\.lastPathComponent) == [".claude-link", ".claude-work"])
        #expect(ClaudeConfig.unique(found).count == 1)
    }

    @Test func wrappers() {
        #expect(ClaudeConfig.isWrapped(entrypoint: "t3-code"))
        #expect(ClaudeConfig.isWrapped(entrypoint: "sdk-ts"))
        #expect(!ClaudeConfig.isWrapped(entrypoint: "cli"))
        #expect(!ClaudeConfig.isWrapped(entrypoint: ""))
    }

    @Test func hooksStateReadsTheFolderItself() throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(ClaudeHooks.state(of: folder) == .notInstalled)
        try Data("{ nope".utf8).write(to: folder.appendingPathComponent("settings.json"))
        #expect(ClaudeHooks.state(of: folder) == .unreadable)
        #expect(ClaudeHooks.install(in: folder) != nil)   // left alone
        #expect(try String(contentsOf: folder.appendingPathComponent("settings.json"), encoding: .utf8) == "{ nope")
    }
}
