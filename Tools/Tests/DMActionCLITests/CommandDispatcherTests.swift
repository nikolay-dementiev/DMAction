import DMActionCLICore
import Foundation
import XCTest
import os

private final class SpyOutput: OutputSink {
    private let captured = OSAllocatedUnfairLock(initialState: (out: "", err: ""))
    private let writesSucceed: Bool
    init(writesSucceed: Bool = true) { self.writesSucceed = writesSucceed }
    var out: String { captured.withLock { $0.out } }
    var err: String { captured.withLock { $0.err } }
    func standardOutput(_ text: String) -> Bool {
        captured.withLock { $0.out += text }
        return writesSucceed
    }
    func standardError(_ text: String) { captured.withLock { $0.err += text } }
}

final class CommandDispatcherTests: XCTestCase {
    private struct Run {
        let status: Int32
        let out: String
        let err: String
    }

    private func dispatch(_ arguments: [String], writesSucceed: Bool = true) -> Run {
        let output = SpyOutput(writesSucceed: writesSucceed)
        let coordinator = RunCoordinator(
            threads: LiveThreadStarter(), identity: LiveThreadIdentity(), waiters: SemaphoreWaiterFactory(),
            pauser: LivePauser())
        let status = CommandDispatcher(coordinator: coordinator, output: output).run(arguments: arguments)
        return Run(status: status, out: output.out, err: output.err)
    }

    private func document(_ run: Run, file: StaticString = #filePath, line: UInt = #line) throws -> [String: Any] {
        XCTAssertTrue(run.out.hasSuffix("\n"), "the document ends the line", file: file, line: line)
        XCTAssertEqual(run.out.filter { $0 == "\n" }.count, 1, "stdout is one line", file: file, line: line)
        let object = try JSONSerialization.jsonObject(with: Data(run.out.utf8))
        return try XCTUnwrap(object as? [String: Any], "one JSON object", file: file, line: line)
    }

    private let cached = ["a.retry(1).fallbackTo(b)", "--producer", "a=fail", "--producer", "b=ok:cached"]

    // MARK: - A lost standard output

    func test_everyPathThatPrintsOnStandardOutput_endsTwoWhenTheWriteFails() {
        let lines: [(String, [String])] = [
            ("a run, text", ["run"] + cached),
            ("a run, JSON", ["--json", "run"] + cached),
            ("a run whose expectation does not hold", ["run"] + cached + ["--expect", "value=nope"]),
            ("help of the tool", ["--help"]),
            ("help of run", ["run", "--help"]),
            ("help of run, JSON", ["--json", "run", "--help"]),
            ("the catalog", ["--help", "--json"]),
            ("the version", ["--version"]),
            ("the version, JSON", ["--version", "--json"]),
            ("a usage error, JSON", ["--json", "run", "a."])
        ]
        for (name, arguments) in lines {
            let run = dispatch(arguments, writesSucceed: false)
            XCTAssertEqual(run.status, 2, "\(name): a lost standard output ends 2, not the status of the run")
        }
    }

    func test_aRunWhoseOutputWasWritten_keepsItsOwnStatus() {
        XCTAssertEqual(dispatch(["run"] + cached).status, 0, "written, shown, held: 0")
        XCTAssertEqual(dispatch(["run"] + cached + ["--expect", "value=nope"]).status, 1, "written, a finding: 1")
    }

    // MARK: - run

    func test_run_text_printsTheFactsOnStandardOutput() {
        let run = dispatch(["run"] + cached)
        XCTAssertEqual(run.status, 0, "a run that was shown ends 0")
        XCTAssertTrue(run.out.hasPrefix("success \"cached\", attempt label 2, delivered once, on the calling thread\n"),
            "the sentence")
        XCTAssertEqual(run.err, "", "nothing on standard error")
    }

    func test_run_json_isOneEnvelopeOfSchema2() throws {
        for line in [["--json", "run"] + cached, ["run", "--json"] + cached, ["--json", "--", "run"] + cached] {
            let object = try document(dispatch(line))
            XCTAssertEqual(object["schema"] as? Int, 2, "schema 2 for \(line.prefix(2))")
            XCTAssertEqual((object["tool"] as? [String: String]), ["name": "dmaction", "version": "0.2.0"], "the tool")
            XCTAssertEqual(object["command"] as? String, "run", "the command")
            XCTAssertEqual(object["arguments"] as? [String], cached, "the arguments of the command, without --json")
            XCTAssertEqual(object["status"] as? String, "ok", "status ok")
            XCTAssertEqual(object["exit"] as? Int, 0, "exit 0")
            XCTAssertEqual((object["result"] as? [String: Any])?["attemptCount"] as? Int, 2, "the label is in the result")
            XCTAssertTrue(object["error"] is NSNull, "no error")
        }
    }

    func test_run_expectationThatDoesNotHold_endsOneWithTheFactsNamed() throws {
        let line = ["run"] + cached + ["--expect", "attemptCount=3", "--expect", "outcome=success"]
        let text = dispatch(line)
        XCTAssertEqual(text.status, 1, "an --expect that does not hold ends 1")
        XCTAssertTrue(text.out.contains("expect attemptCount: expected 3, actual 2\n"), "the key with expected and actual")
        XCTAssertTrue(text.out.contains("expect outcome=success: held\n"), "the one that held")
        let object = try document(dispatch(["--json"] + line))
        XCTAssertEqual(object["status"] as? String, "failure", "a finding is status failure")
        XCTAssertEqual(object["exit"] as? Int, 1, "exit 1")
        XCTAssertTrue(object["error"] is NSNull, "a finding is not an error")
    }

    func test_run_aFailedOrStalledRunWithEveryExpectationHeld_endsZero() {
        XCTAssertEqual(
            dispatch(["run", "a", "--producer", "a=fail", "--expect", "outcome=failure", "--expect",
                "attemptCount=null"]).status, 0,
            "a failed run is a result")
        XCTAssertEqual(
            dispatch(["run", "a", "--producer", "a=hold", "--timeout", "0.05", "--expect", "outcome=stalled"]).status, 0,
            "a stalled run is a result")
    }

    // MARK: - Usage errors

    func test_usage_text_isOneLineOnStandardErrorAndNothingOnStandardOutput() {
        let run = dispatch(["run", "a.fallbackTo(b", "--producer", "a=ok", "--producer", "b=ok"])
        XCTAssertEqual(run.status, 2, "usage ends 2")
        XCTAssertEqual(run.out, "", "nothing on standard output without --json")
        XCTAssertEqual(
            run.err, "dmaction: missing ')' (column 15)\n  a.fallbackTo(b\n                ^\n",
                "the message, the text and a caret under the column")
    }

    func test_usage_json_isOneDocumentWithKindUsage() throws {
        for line in [
            ["--json", "run", "a."], ["--json", "run"], ["--json", "frobnicate"], ["--json"], ["--json", "--version"],
            ["run", "--json", "a", "--timeout", "0"]
        ] {
            let run = dispatch(line)
            let object = try document(run)
            XCTAssertEqual(run.status, 2, "\(line) ends 2")
            XCTAssertEqual(object["exit"] as? Int, 2, "the document says 2 for \(line)")
            XCTAssertEqual(object["status"] as? String, "usage", "status usage for \(line)")
            XCTAssertEqual((object["error"] as? [String: String])?["kind"], "usage", "kind usage for \(line)")
            XCTAssertTrue(object["result"] is NSNull, "no result for \(line)")
            XCTAssertEqual(run.err, "", "nothing on standard error in JSON mode for \(line)")
        }
    }

    func test_usage_messages() {
        XCTAssertTrue(dispatch([]).err.contains("no command given"), "no command")
        XCTAssertTrue(dispatch(["frobnicate"]).err.contains("unknown command 'frobnicate'"), "an unknown command")
        XCTAssertTrue(dispatch(["--bogus"]).err.contains("unknown option '--bogus'"), "an unknown option before the command")
    }

    // MARK: - help and version

    func test_help_text() {
        let overview = dispatch(["--help"])
        XCTAssertEqual(overview.status, 0, "--help ends 0")
        XCTAssertTrue(overview.out.contains("commands:\n  run"), "the overview lists run")
        XCTAssertEqual(dispatch(["run", "--help"]).out, HelpCatalog.runHelp + "\n", "run --help prints the help of run")
        XCTAssertEqual(dispatch(["--help", "run"]).out, HelpCatalog.runHelp + "\n", "--help before the command does the same")
    }

    func test_help_json() throws {
        let catalog = try document(dispatch(["--help", "--json"]))
        XCTAssertEqual((catalog["commands"] as? [[String: Any]])?.count, 1, "the catalog lists the run command")
        let run = try document(dispatch(["run", "--help", "--json"]))
        XCTAssertEqual(run["text"] as? String, HelpCatalog.runHelp + "\n", "the help is the text of the envelope")
        XCTAssertTrue(run["result"] is NSNull, "no result")
    }

    func test_version() throws {
        XCTAssertEqual(dispatch(["--version"]).out, "0.2.0\n", "the version alone")
        let object = try document(dispatch(["--version", "--json"]))
        XCTAssertEqual((object["result"] as? [String: String]), ["version": "0.2.0"], "the version is the result")
    }
}
