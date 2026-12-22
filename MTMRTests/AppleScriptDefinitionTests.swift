import Foundation
import Testing

@Suite struct AppleScriptDefinitionTests {
    @Test func inline() throws {
        let result = try JSONDecoder().decode([BarItemDefinition].self, from: Data("""
            [  { "type": "appleScriptTitledButton",  "source": { "inline":  "tell everything fine" } } ]
        """.utf8))
        guard case let .appleScriptTitledButton(source, _, _)? = result.first?.type else { Issue.record("wrong type"); return }
        #expect(source.string == "tell everything fine")
    }

    @Test func path() throws {
        let result = try JSONDecoder().decode([BarItemDefinition].self, from: Data("""
            [  { "type": "appleScriptTitledButton",  "source": { "filePath":  "/ololo/pew" } } ]
        """.utf8))
        guard case let .appleScriptTitledButton(source, _, _)? = result.first?.type else { Issue.record("wrong type"); return }
        #expect((source as? Source)?.filePath == "/ololo/pew")
    }

    /// Users can pass paths to files with ~ in them.
    @Test func userPath() throws {
        let result = try JSONDecoder().decode([BarItemDefinition].self, from: Data("""
            [  { "type": "appleScriptTitledButton",  "source": { "filePath":  "~/pew" } } ]
        """.utf8))
        guard case let .appleScriptTitledButton(source, _, _)? = result.first?.type else { Issue.record("wrong type"); return }
        let expandedPath = URL(fileURLWithPath: NSString("~/pew").expandingTildeInPath)
        #expect((source as? Source)?.filePath?.fileURL == expandedPath)
    }

    /// Users can pass paths to images with ~ in them.
    @Test func userImagePath() throws {
        let result = try JSONDecoder().decode([Source].self, from: Data("""
            [  { "filePath": "~/pew/image.png" } ]
        """.utf8))
        let expandedPath = URL(fileURLWithPath: NSString("~/pew/image.png").expandingTildeInPath)
        #expect(result.first?.filePath?.fileURL == expandedPath)
    }

    @Test func refreshInterval() throws {
        let result = try JSONDecoder().decode([BarItemDefinition].self, from: Data("""
            [  { "type": "appleScriptTitledButton",  "source": { "inline":  "tell everything fine" },  "refreshInterval": 305} ]
        """.utf8))
        guard case .appleScriptTitledButton(_, 305, _)? = result.first?.type else { Issue.record("wrong interval"); return }
    }
}
