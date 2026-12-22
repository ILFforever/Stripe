//
//  TestMain.swift
//  StripeTests
//
//  The test executable's entry point (`make test`): runs every @Test with
//  swift-testing, which ships with the Command Line Tools (XCTest doesn't).
//

import Foundation
import Testing

@main
struct StripeTestsMain {
    static func main() async {
        await Testing.__swiftPMEntryPoint() as Never
    }
}

/// The first item of a preset given as JSON text.
func parseItem(_ json: String) -> BarItemDefinition? {
    json.data(using: .utf8)?.barItemDefinitions()?.first
}

/// Every item of a preset given as JSON text.
func parseItems(_ json: String) -> [BarItemDefinition]? {
    json.data(using: .utf8)?.barItemDefinitions()
}
