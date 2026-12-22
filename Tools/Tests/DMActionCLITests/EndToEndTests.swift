import Foundation
import XCTest

/// The built binary, as a person or an agent runs it. A case that must deliver passes a long timeout, because it ends at
/// the delivery; a case that must stall passes a short one.
final class EndToEndTests: XCTestCase {
    private let patient = ["--timeout", "30"]

    private func json(_ arguments: [String]) throws -> (ProcessRun, [String: Any]) {
        let run = try EndToEnd.run(["--json", "run"] + arguments)
        return (run, try run.result())
    }

    // MARK: - The labels of RunningActions.md

    func test_run_theSixRowsOfTheLabelTable_giveTheirDocumentedLabels() throws {
        struct Row {
            let expression: String
            let producers: [String]
            let label: Int
        }
        let rows = [
            Row(expression: "a", producers: ["a=ok"], label: 0),
            Row(expression: "a.retry(2)", producers: ["a=fail,fail,ok"], label: 2),
            Row(expression: "a.fallbackTo(b)", producers: ["a=fail", "b=ok"], label: 1),
            Row(expression: "a.retry(1).fallbackTo(b)", producers: ["a=fail", "b=ok"], label: 2),
            Row(expression: "a.fallbackTo(b.retry(2))", producers: ["a=fail", "b=fail,fail,ok"], label: 3),
            Row(expression: "a.fallbackTo(b).retry(1)", producers: ["a=fail", "b=fail,ok"], label: 3)
        ]
        for row in rows {
            let (expression, producers, label) = (row.expression, row.producers, row.label)
            let bindings = producers.flatMap { ["--producer", $0] }
            let (run, result) = try json([expression] + bindings + patient)
            XCTAssertEqual(run.status, 0, "\(expression) ends 0")
            XCTAssertEqual(result["outcome"] as? String, "success", "\(expression) delivers a success")
            XCTAssertEqual(result["attemptCount"] as? Int, label, "\(expression) has the documented label")
        }
    }

    // MARK: - What the consumer sees

    func test_run_twice_isDeliveredOnceAndCompletesTwice() throws {
        let (_, result) = try json(["a", "--producer", "a=twice"] + patient)
        let calls = try XCTUnwrap(result["calls"] as? [[String: Any]], "the calls")
        XCTAssertEqual(result["deliveries"] as? Int, 1, "the library delivers once")
        XCTAssertEqual(calls.first?["completions"] as? Int, 2, "the producer completed twice")
    }

    func test_run_hold_stallsAfterTheTimeoutAndEndsZero() throws {
        let (run, result) = try json(["a", "--producer", "a=hold", "--timeout", "0.3"])
        XCTAssertEqual(run.status, 0, "a stalled run is a result")
        XCTAssertEqual(result["outcome"] as? String, "stalled", "nothing was delivered")
        XCTAssertTrue(result["deliveredOnCallingThread"] is NSNull, "no delivery, no thread")
    }

    func test_run_later_isDeliveredOnAnotherThread() throws {
        let (_, result) = try json(["a", "--producer", "a=later"] + patient)
        XCTAssertEqual(result["deliveredOnCallingThread"] as? Bool, false, "the completion came from another thread")
    }

    func test_run_laterFailureThenLaterSuccess_isNotOnTheCallingThread() throws {
        let (_, result) = try json(["a.retry(1)", "--producer", "a=later:fail,later:ok"] + patient)
        XCTAssertEqual(result["attemptCount"] as? Int, 1, "the second attempt succeeded")
        XCTAssertEqual(result["deliveredOnCallingThread"] as? Bool, false, "a thread that ended is not taken for the calling one")
    }

    func test_run_aFailure_hasNoLabel() throws {
        let (run, result) = try json(["a.retry(1)", "--producer", "a=fail:boom"] + patient)
        XCTAssertEqual(run.status, 0, "a failed run is a result")
        XCTAssertEqual(result["outcome"] as? String, "failure", "the failure is delivered")
        XCTAssertTrue(result["attemptCount"] is NSNull, "a failure has no label")
        XCTAssertEqual(result["error"] as? String, "boom", "the message of the last failure")
    }

    // MARK: - runAsync

    func test_run_async_successFailureAndStall() throws {
        let (_, success) = try json(["a.retry(1)", "--producer", "a=fail,ok:done", "--async"] + patient)
        XCTAssertEqual(success["attemptCount"] as? Int, 1, "the label of the outcome")
        XCTAssertEqual(success["value"] as? String, "done", "the value")
        let (_, failure) = try json(["a", "--producer", "a=fail", "--async"] + patient)
        XCTAssertEqual(failure["outcome"] as? String, "failure", "runAsync threw")
        let (_, stall) = try json(["a", "--producer", "a=hold", "--async", "--timeout", "0.3"])
        XCTAssertEqual(stall["outcome"] as? String, "stalled", "runAsync never returned")
    }

    // MARK: - Exit statuses

    func test_run_failedExpectation_endsOne() throws {
        let run = try EndToEnd.run(["run", "a", "--producer", "a=ok", "--expect", "attemptCount=5"] + patient)
        XCTAssertEqual(run.status, 1, "an --expect that does not hold ends 1")
        XCTAssertTrue(run.out.contains("expect attemptCount: expected 5, actual 0"), "the key with both values")
    }

    func test_run_usageError_endsTwoWithStatusUsage() throws {
        let run = try EndToEnd.run(["--json", "run", "a.retry(", "--producer", "a=ok"])
        let document = try run.document()
        XCTAssertEqual(run.status, 2, "usage ends 2")
        XCTAssertEqual(document["status"] as? String, "usage", "the status of the envelope")
        XCTAssertEqual((document["error"] as? [String: String])?["kind"], "usage", "the kind of the error")
    }

    func test_json_everyPath_printsExactlyOneDocument() throws {
        let lines: [[String]] = [
            ["--json", "--help"], ["--help", "--json"], ["run", "--help", "--json"], ["--version", "--json"], ["--json"],
            ["--json", "nothing"], ["--json", "run"], ["--json", "run", "a", "--producer", "a=ok", "--timeout", "30"],
            ["--json", "run", "a", "--producer", "a=ok", "--expect", "outcome=failure", "--timeout", "30"]
        ]
        for line in lines {
            let run = try EndToEnd.run(line)
            let document = try run.document()
            if document["commands"] != nil {
                XCTAssertEqual(run.status, 0, "\(line): the catalog is printed by a command that ends 0")
            } else {
                XCTAssertEqual(document["exit"] as? Int, Int(run.status),
                    "\(line): the exit of the document is the exit of the process")
            }
            XCTAssertEqual(run.err, "", "\(line): JSON mode leaves standard error empty")
        }
    }

    // MARK: - Bounds

    func test_run_hugeRetryOfAFailingProducer_endsAtTheTimeout() throws {
        let (run, result) = try json(["a.retry(18446744073709551615)", "--producer", "a=fail", "--timeout", "0.5"])
        XCTAssertEqual(run.status, 0, "the run ended at the deadline")
        XCTAssertEqual(result["outcome"] as? String, "stalled", "nothing can be delivered in that time")
        XCTAssertEqual((result["calls"] as? [Any])?.count, 1000, "the list keeps its first 1000 calls")
    }

    func test_run_anExpressionOfFiftyThousandNestedCalls_isAUsageErrorNotACrash() throws {
        let expression = "a" + String(repeating: ".fallbackTo(a", count: 50_000)
        let run = try EndToEnd.run(["run", expression, "--producer", "a=ok"])
        XCTAssertEqual(run.status, 2, "the limit of 256 calls ends it as usage")
        XCTAssertTrue(run.err.contains("at most 256 calls"), "and says why")
    }

    // MARK: - A lost standard output

    func test_run_withStandardOutputClosed_endsTwoAndSaysSo() throws {
        for json in [false, true] {
            let flags = json ? ["--json"] : []
            let run = try EndToEnd.run(flags + ["run", "a", "--producer", "a=ok"], closedOutput: true)
            XCTAssertEqual(run.status, 2, "json \(json): a closed standard output ends 2, not 0")
            XCTAssertTrue(run.err.contains("could not write to standard output"), "json \(json): standard error says so")
        }
    }
}
