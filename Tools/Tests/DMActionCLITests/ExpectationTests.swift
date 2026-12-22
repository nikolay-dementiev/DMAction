import DMActionCLICore
import XCTest

final class ExpectationTests: XCTestCase {
    private func result(
        outcome: RunOutcome = .success, value: String? = "cached", attemptCount: UInt? = 2, deliveries: Int = 1,
        onCallingThread: Bool? = true
    ) -> RunResult {
        RunResult(
            mode: .call, outcome: outcome, value: value, error: nil, attemptCount: attemptCount, deliveries: deliveries,
            deliveredOnCallingThread: onCallingThread, calls: [], callsTotal: 0, mapperCalls: nil, cancelAfterSeconds: nil,
            timeoutSeconds: 0)
    }

    private func held(_ argument: String, on run: RunResult, file: StaticString = #filePath, line: UInt = #line) throws -> Bool {
        try Expectation.parse(argument).evaluate(on: run).held
    }

    private func usage(_ argument: String) -> UsageError? {
        do {
            _ = try Expectation.parse(argument)
            return nil
        } catch {
            return error
        }
    }

    // MARK: - Every key

    func test_evaluate_everyKey_holdsWhenTheRunShowsTheValue() throws {
        let run = result()
        XCTAssertTrue(try held("outcome=success", on: run), "outcome")
        XCTAssertTrue(try held("value=cached", on: run), "value")
        XCTAssertTrue(try held("attemptCount=2", on: run), "attemptCount")
        XCTAssertTrue(try held("deliveries=1", on: run), "deliveries")
        XCTAssertTrue(try held("deliveredOnCallingThread=true", on: run), "deliveredOnCallingThread")
    }

    func test_evaluate_aMismatch_namesExpectedAndActual() throws {
        let outcome = try Expectation.parse("attemptCount=3").evaluate(on: result())
        XCTAssertFalse(outcome.held, "2 is not 3")
        XCTAssertEqual(outcome.expected, .number(3), "what the call expected")
        XCTAssertEqual(outcome.actual, .number(2), "what the run showed")
    }

    func test_evaluate_aFailure_hasNoLabelAndNullIsNotZero() throws {
        let failed = result(outcome: .failure, value: nil, attemptCount: nil)
        XCTAssertTrue(try held("attemptCount=null", on: failed), "a failure has no label, which null expects")
        XCTAssertFalse(try held("attemptCount=0", on: failed), "no label is not the label 0")
    }

    func test_evaluate_aFactTheRunDoesNotHave_neverHoldsForAValue() throws {
        let stalled = result(outcome: .stalled, value: nil, attemptCount: nil, deliveries: 0, onCallingThread: nil)
        XCTAssertFalse(try held("value=cached", on: stalled), "a stalled run has no value")
        XCTAssertFalse(try held("deliveredOnCallingThread=false", on: stalled), "a thread that was never seen is not false")
        XCTAssertEqual(
            try Expectation.parse("deliveredOnCallingThread=true").evaluate(on: stalled).actual, .null,
            "the actual value is null, not a guess")
    }

    func test_evaluate_outcomeCancelled_holdsOnlyForACancelledRun() throws {
        let cancelled = result(outcome: .cancelled, value: nil, attemptCount: nil, onCallingThread: nil)
        XCTAssertTrue(try held("outcome=cancelled", on: cancelled), "a cancelled run shows it")
        XCTAssertFalse(try held("outcome=failure", on: cancelled), "a cancelled run is not a failure")
        XCTAssertFalse(try held("outcome=cancelled", on: result()), "a success is not cancelled")
    }

    func test_evaluate_mapperCalls_isANumberOrNullForCallSyntax() throws {
        let async = RunResult(
            mode: .async, outcome: .success, value: "ok", error: nil, attemptCount: 0, deliveries: 1,
            deliveredOnCallingThread: nil, calls: [], callsTotal: 0, mapperCalls: 1,
            cancelAfterSeconds: nil, timeoutSeconds: 0)
        XCTAssertTrue(try held("mapperCalls=1", on: async), "the number of calls of the mapper")
        XCTAssertFalse(try held("mapperCalls=2", on: async), "another number does not hold")
        XCTAssertTrue(try held("mapperCalls=null", on: result()), "call syntax has no mapper")
        XCTAssertFalse(try held("mapperCalls=0", on: result()), "no mapper is not zero calls of it")
        XCTAssertEqual(usage("mapperCalls=x"), UsageError("--expect mapperCalls takes a number or null"), "a bad value")
    }

    // MARK: - Mistakes of the call

    func test_parse_mistakes_areUsageErrors() {
        let keys = "outcome value attemptCount deliveries deliveredOnCallingThread mapperCalls"
        XCTAssertEqual(usage("outcome"), UsageError("--expect takes <key>=<value>"), "no equals sign")
        XCTAssertEqual(usage("colour=red"), UsageError("unknown --expect key 'colour'; keys are \(keys)"), "an unknown key")
        XCTAssertEqual(usage("outcome=done"), UsageError("--expect outcome takes success, failure, stalled or cancelled"),
            "an unknown outcome names all four")
        XCTAssertEqual(usage("deliveries=x"), UsageError("--expect deliveries takes a number"), "deliveries is a number")
        XCTAssertEqual(usage("deliveries=-1"), UsageError("--expect deliveries takes a number"), "and not a negative one")
        XCTAssertEqual(usage("attemptCount=x"), UsageError("--expect attemptCount takes a number or null"), "a label or null")
        XCTAssertEqual(
            usage("deliveredOnCallingThread=yes"), UsageError("--expect deliveredOnCallingThread takes true or false"), "a flag")
    }

    func test_parse_valueKeepsEverythingAfterTheFirstEquals() throws {
        XCTAssertEqual(try Expectation.parse("value=a=b").expected, .text("a=b"), "a value may hold an equals sign")
    }
}
