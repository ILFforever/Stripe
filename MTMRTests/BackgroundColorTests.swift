import AppKit
import Foundation
import Testing

@Suite struct BackgroundColorTests {
    @Test func opaque() throws {
        let result = try JSONDecoder().decode([BarItemDefinition].self, from: Data("""
            [  { "type": "staticButton",  "title": "Pew", "background": "#FF0000" } ]
        """.utf8))
        guard case let .background(color)? = result.first?.additionalParameters[.background] else {
            Issue.record("no background"); return
        }
        #expect(color == .red)
    }

    @Test func alpha() throws {
        let result = try JSONDecoder().decode([BarItemDefinition].self, from: Data("""
            [  { "type": "staticButton",  "title": "Pew", "background": "#FF000080" } ]
        """.utf8))
        guard case let .background(color)? = result.first?.additionalParameters[.background] else {
            Issue.record("no background"); return
        }
        #expect(abs(color.alphaComponent - 0.5) < 0.01)
    }
}
