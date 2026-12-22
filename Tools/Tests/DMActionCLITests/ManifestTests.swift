import Foundation
import XCTest

/// Guards the decisions of `Tools/Package.swift` that a build on one machine does not show.
final class ManifestTests: XCTestCase {
    private func manifestText(file: StaticString = #filePath) throws -> String {
        let url = URL(fileURLWithPath: "\(file)")
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Package.swift")
        return try String(contentsOf: url, encoding: .utf8)
    }

    func test_manifest_executableTargetIsNotNamedLikeTheLibraryModule() throws {
        let text = try manifestText()
        XCTAssertFalse(
            text.contains(".executableTarget(\n            name: \"dmaction\""),
            "a target named dmaction differs from the module DMAction only in case, and a case-insensitive disk merges them"
        )
        XCTAssertTrue(
            text.contains(".executable(name: \"dmaction\", targets: [\"DMActionCLI\"])"),
            "the product keeps the name dmaction while the target is DMActionCLI"
        )
    }

    func test_manifest_libraryDependencyCarriesAnExplicitName() throws {
        let text = try manifestText()
        XCTAssertTrue(
            text.contains(".package(name: \"DMAction\", path: \"..\")"),
            "without name: the identity is the name of the folder, and a clone in another folder does not build"
        )
    }
}
