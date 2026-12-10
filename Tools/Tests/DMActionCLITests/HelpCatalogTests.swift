import DMActionCLICore
import Foundation
import XCTest

final class HelpCatalogTests: XCTestCase {
    func test_catalogDocument_isOneObjectWithTheRunCommandAndNoInterpreter() throws {
        let text = HelpCatalog.catalogDocument
        let object = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any], "one JSON object")
        let commands = try XCTUnwrap(object["commands"] as? [[String: Any]], "the list of commands")
        XCTAssertEqual(object["schema"] as? Int, 2, "the schema of the family")
        XCTAssertEqual(commands.map { $0["name"] as? String }, ["run"], "one command")
        XCTAssertNil(commands.first?["interpreter"], "a Swift command has no interpreter key")
        XCTAssertEqual(commands.first?["help"] as? String, HelpCatalog.runHelp,
            "the help of the command is the text of run --help")
        XCTAssertEqual((object["tool"] as? [String: String])?["name"], "dmaction", "the tool names itself")
    }

    func test_runHelp_namesTheNotationTheScriptEntriesAndTheExitTable() {
        for word in [".retry(n)", ".fallbackTo(", "ok[:text]", "later[", "twice", "hold", "--async", "--timeout", "--expect",
            "128+n"] {
            XCTAssertTrue(HelpCatalog.runHelp.contains(word), "run --help mentions \(word)")
        }
        XCTAssertTrue(HelpCatalog.runHelp.contains("completes from another thread"),
            "later is described by the thread, not by the order")
        XCTAssertFalse(HelpCatalog.runHelp.contains("returns first"),
            "the order of a later completion is not something dmaction can prove")
    }

    func test_overview_saysThatASignalPrintsNoDocument() {
        XCTAssertTrue(HelpCatalog.overview.contains("A run ended by a signal prints no document"), "the contract of a signal")
    }
}
