import DMActionCLICore
import Foundation
import XCTest

final class ResultRendererTests: XCTestCase {
    private let design = RunResult(
        mode: .call, outcome: .success, value: "cached", error: nil, attemptCount: 2, deliveries: 1,
        deliveredOnCallingThread: true,
        calls: [
            CallRecord(producer: "a", call: 1, played: "fail", completions: 1),
            CallRecord(producer: "a", call: 2, played: "fail", completions: 1),
            CallRecord(producer: "b", call: 1, played: "ok", completions: 1)
        ],
        callsTotal: 3, mapperCalls: nil, cancelAfterSeconds: nil,
            timeoutSeconds: 0)

    private func failed(mode: RunMode = .call, thread: Bool? = false) -> RunResult {
        RunResult(
            mode: mode, outcome: .failure, value: nil, error: "boom", attemptCount: nil, deliveries: 1,
            deliveredOnCallingThread: thread, calls: [], callsTotal: 0, mapperCalls: nil, cancelAfterSeconds: nil,
            timeoutSeconds: 0)
    }

    private let stalled = RunResult(
        mode: .call, outcome: .stalled, value: nil, error: nil, attemptCount: nil, deliveries: 0,
        deliveredOnCallingThread: nil, calls: [CallRecord(producer: "a", call: 1, played: "hold", completions: 0)],
        callsTotal: 1, mapperCalls: nil, cancelAfterSeconds: nil,
            timeoutSeconds: 0)

    // MARK: - Text

    func test_text_success_isTheExampleOfTheDesign() {
        XCTAssertEqual(
            ResultRenderer.text(design, expectations: []),
            "success \"cached\", attempt label 2, delivered once, on the calling thread\n" +
                "calls: a#1 fail, a#2 fail, b#1 ok\n",
            "the sentence and the list of calls")
    }

    func test_text_failureAndStall() {
        XCTAssertEqual(
            ResultRenderer.text(failed(), expectations: []),
            "failure \"boom\", no attempt label, delivered once, on another thread\n", "a failure has no label")
        XCTAssertEqual(
            ResultRenderer.text(stalled, expectations: []),
            "stalled: nothing was delivered\ncalls: a#1 hold\n", "a stalled run lists its held call without a completion count")
    }

    func test_text_asyncRun_saysNothingOfAThread() {
        XCTAssertEqual(
            ResultRenderer.text(failed(mode: .async, thread: nil), expectations: []),
            "failure \"boom\", no attempt label, delivered once\n", "an async run has no calling thread")
    }

    func test_text_aProducerThatCompletedTwice_showsHowOften() {
        let twice = RunResult(
            mode: .call, outcome: .success, value: "ok", error: nil, attemptCount: 0, deliveries: 1,
            deliveredOnCallingThread: true, calls: [CallRecord(producer: "a", call: 1, played: "twice", completions: 2)],
            callsTotal: 1, mapperCalls: nil, cancelAfterSeconds: nil,
            timeoutSeconds: 0)
        XCTAssertTrue(
            ResultRenderer.text(twice, expectations: []).contains("a#1 twice (completed 2 times)"),
            "a call that completed other than once is marked")
    }

    func test_text_fullList_saysHowManyCallsThereWere() {
        let partial = RunResult(
            mode: .call, outcome: .stalled, value: nil, error: nil, attemptCount: nil, deliveries: 0,
            deliveredOnCallingThread: nil, calls: [CallRecord(producer: "a", call: 1, played: "fail", completions: 1)],
            callsTotal: 5000, mapperCalls: nil, cancelAfterSeconds: nil,
            timeoutSeconds: 0)
        XCTAssertTrue(
            ResultRenderer.text(partial, expectations: []).contains("calls: the first 1 of 5000: a#1 fail"),
            "the text says that the list is not complete")
    }

    func test_text_expectations_nameEachKeyWithExpectedAndActual() throws {
        let held = try Expectation.parse("outcome=success").evaluate(on: design)
        let missed = try Expectation.parse("attemptCount=3").evaluate(on: design)
        let text = ResultRenderer.text(design, expectations: [held, missed])
        XCTAssertTrue(text.contains("expect outcome=success: held\n"), "a held expectation is listed")
        XCTAssertTrue(text.contains("expect attemptCount: expected 3, actual 2\n"), "a missed one names both values")
    }

    private func cancelled(after: Double, callsTotal: Int = 0, timeout: Double = 2, mapperCalls: Int? = nil) -> RunResult {
        RunResult(
            mode: .async, outcome: .cancelled, value: nil, error: "CancellationError()", attemptCount: nil, deliveries: 1,
            deliveredOnCallingThread: nil,
            calls: (0..<callsTotal).map { CallRecord(producer: "a", call: $0 + 1, played: "hold", completions: 0) },
            callsTotal: callsTotal, mapperCalls: mapperCalls, cancelAfterSeconds: after, timeoutSeconds: timeout)
    }

    func test_text_cancelled_namesBothTimes() {
        XCTAssertEqual(
            ResultRenderer.text(cancelled(after: 0.2, callsTotal: 1), expectations: []),
            "cancelled after 0.2 s, delivered once, observed until the deadline (2 s)\ncalls: a#1 hold\n",
            "the cancellation time, the deadline and the call that was made")
    }

    func test_text_cancelledAtTheStart_saysNoProducerWasCalledOnlyWhenTheRecordShowsIt() {
        XCTAssertEqual(
            ResultRenderer.text(cancelled(after: 0), expectations: []),
            "cancelled before the call, delivered once, no producer was called, observed until the deadline (2 s)\n",
            "an empty record says it")
        XCTAssertEqual(
            ResultRenderer.text(cancelled(after: 0, callsTotal: 1), expectations: []),
            "cancelled before the call, delivered once, observed until the deadline (2 s)\ncalls: a#1 hold\n",
            "a producer that was called is not denied")
    }

    func test_json_cancelled_carriesTheErrorOfTheLibrary() {
        let text = ResultRenderer.json(cancelled(after: 0.2), expectations: [])
        XCTAssertTrue(
            text.hasPrefix(
                "{\"mode\":\"async\",\"outcome\":\"cancelled\",\"value\":null,\"error\":\"CancellationError()\"," +
                    "\"attemptCount\":null,\"deliveries\":1,\"deliveredOnCallingThread\":null"),
            "a cancelled run has the text of the error and no label")
    }

    // MARK: - JSON

    func test_json_success_hasTheKeysInOrder() {
        XCTAssertEqual(
            ResultRenderer.json(design, expectations: []),
            "{\"mode\":\"call\",\"outcome\":\"success\",\"value\":\"cached\",\"error\":null,\"attemptCount\":2," +
                "\"deliveries\":1,\"deliveredOnCallingThread\":true,\"mapperCalls\":null,\"calls\":[" +
                "{\"producer\":\"a\",\"call\":1,\"played\":\"fail\",\"completions\":1}," +
                "{\"producer\":\"a\",\"call\":2,\"played\":\"fail\",\"completions\":1}," +
                "{\"producer\":\"b\",\"call\":1,\"played\":\"ok\",\"completions\":1}]," +
                "\"callsTotal\":3,\"expectations\":[]}",
            "the object of the design, with callsTotal and without the dropped keys")
    }

    func test_json_mapperCalls_isANumberForAnAsyncRun() {
        XCTAssertTrue(
            ResultRenderer.json(cancelled(after: 0.2, mapperCalls: 1), expectations: []).contains(
                "\"deliveredOnCallingThread\":null,\"mapperCalls\":1,\"calls\":["),
            "the count sits between the thread and the calls")
    }

    func test_json_failureAndStall_haveNullsWhereThereIsNothing() {
        XCTAssertTrue(
            ResultRenderer.json(failed(), expectations: []).contains(
                "\"value\":null,\"error\":\"boom\",\"attemptCount\":null,\"deliveries\":1,\"deliveredOnCallingThread\":false"),
            "a failure has an error and no label")
        XCTAssertTrue(
            ResultRenderer.json(stalled, expectations: []).contains(
                "\"deliveries\":0,\"deliveredOnCallingThread\":null"),
            "a stalled run has no delivery and no thread")
    }

    func test_json_expectations_carryTypedValues() throws {
        let missed = try Expectation.parse("attemptCount=3").evaluate(on: design)
        let nullFact = try Expectation.parse("value=x").evaluate(on: stalled)
        XCTAssertTrue(
            ResultRenderer.json(design, expectations: [missed]).hasSuffix(
                "\"expectations\":[{\"key\":\"attemptCount\",\"expected\":3,\"actual\":2,\"held\":false}]}"),
            "numbers stay numbers")
        XCTAssertTrue(
            ResultRenderer.json(stalled, expectations: [nullFact]).contains(
                "{\"key\":\"value\",\"expected\":\"x\",\"actual\":null,\"held\":false}"),
            "a fact that the run lacks is null")
    }

    func test_json_everyShape_isOneValidObject() throws {
        let tricky = RunResult(
            mode: .async, outcome: .failure, value: nil, error: "a \"quoted\" / \\ line\nbreak", attemptCount: nil,
            deliveries: 1, deliveredOnCallingThread: nil, calls: [], callsTotal: 0, mapperCalls: nil, cancelAfterSeconds: nil,
            timeoutSeconds: 0)
        for run in [design, failed(), stalled, tricky] {
            let text = ResultRenderer.json(run, expectations: [])
            let parsed = try JSONSerialization.jsonObject(with: Data(text.utf8))
            XCTAssertTrue(parsed is [String: Any], "\(run.outcome) renders as a JSON object")
            XCTAssertFalse(text.contains("\n"), "the object is on one line")
        }
    }
}
