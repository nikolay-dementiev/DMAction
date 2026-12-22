import DMActionCLICore
import Dispatch
import XCTest

/// Runs the body on the calling thread, so a run that completes during its producers is finished when `start` returns.
private struct InlineThreadStarter: ThreadStarter {
    func start(_ body: @escaping @Sendable () -> Void) {
        body()
    }
}

/// Real threads, with a way to ask whether every one of them has ended.
private final class TrackingThreadStarter: ThreadStarter {
    private let group = DispatchGroup()

    func start(_ body: @escaping @Sendable () -> Void) {
        group.enter()
        LiveThreadStarter().start { [group] in
            body()
            group.leave()
        }
    }

    func allEnded(within seconds: Double) -> Bool {
        group.wait(timeout: .now() + seconds) == .success
    }
}

final class RunCoordinatorTests: XCTestCase {
    private func makeSUT(real: Bool = false, threads tracking: (any ThreadStarter)? = nil) -> RunCoordinator {
        let threads: any ThreadStarter = tracking ?? (real ? LiveThreadStarter() : InlineThreadStarter())
        return RunCoordinator(threads: threads, identity: LiveThreadIdentity(), waiters: SemaphoreWaiterFactory())
    }

    private func run(
        _ text: String, _ producers: [String], mode: RunMode = .call, timeout: Double = 10, real: Bool = false,
        file: StaticString = #filePath, line: UInt = #line
    ) throws -> RunResult {
        let parsed = try ExpressionParser().parse(text)
        let bindings = try ProducerBindings(bindings: producers.map { try ProducerBinding.parse($0) }, for: parsed)
        let request = RunRequest(expression: parsed.expression, bindings: bindings, mode: mode, timeoutSeconds: timeout)
        return makeSUT(real: real).run(request)
    }

    // MARK: - The labels of RunningActions.md

    func test_run_labelTable_matchesTheDocumentedRows() throws {
        // Each case: the expression, the producers, the label that the documentation gives for that success.
        struct Row {
            let expression: String
            let producers: [String]
            let label: UInt
        }
        let rows = [
            Row(expression: "a", producers: ["a=ok"], label: 0),
            Row(expression: "a.retry(2)", producers: ["a=ok"], label: 0),
            Row(expression: "a.retry(2)", producers: ["a=fail,ok"], label: 1),
            Row(expression: "a.retry(2)", producers: ["a=fail,fail,ok"], label: 2),
            Row(expression: "a.fallbackTo(b)", producers: ["a=ok", "b=ok"], label: 0),
            Row(expression: "a.fallbackTo(b)", producers: ["a=fail", "b=ok"], label: 1),
            Row(expression: "a.retry(1).fallbackTo(b)", producers: ["a=ok", "b=ok"], label: 0),
            Row(expression: "a.retry(1).fallbackTo(b)", producers: ["a=fail,ok", "b=fail"], label: 1),
            Row(expression: "a.retry(1).fallbackTo(b)", producers: ["a=fail", "b=ok"], label: 2),
            Row(expression: "a.fallbackTo(b.retry(2))", producers: ["a=ok", "b=fail"], label: 0),
            Row(expression: "a.fallbackTo(b.retry(2))", producers: ["a=fail", "b=ok"], label: 1),
            Row(expression: "a.fallbackTo(b.retry(2))", producers: ["a=fail", "b=fail,ok"], label: 2),
            Row(expression: "a.fallbackTo(b.retry(2))", producers: ["a=fail", "b=fail,fail,ok"], label: 3),
            Row(expression: "a.fallbackTo(b).retry(1)", producers: ["a=ok", "b=fail"], label: 0),
            Row(expression: "a.fallbackTo(b).retry(1)", producers: ["a=fail", "b=ok"], label: 1),
            Row(expression: "a.fallbackTo(b).retry(1)", producers: ["a=fail,ok", "b=fail"], label: 2),
            Row(expression: "a.fallbackTo(b).retry(1)", producers: ["a=fail", "b=fail,ok"], label: 3)
        ]
        for row in rows {
            let (text, producers, label) = (row.expression, row.producers, row.label)
            let result = try run(text, producers)
            XCTAssertEqual(result.outcome, .success, "\(text) with \(producers) delivers a success")
            XCTAssertEqual(result.attemptCount, label, "\(text) with \(producers) has the documented label")
            XCTAssertEqual(result.deliveries, 1, "\(text) with \(producers) delivers once")
        }
    }

    func test_run_aNameUsedTwice_isOneProducerWithOneCallCount() throws {
        let result = try run("a.fallbackTo(a)", ["a=fail,ok"])
        XCTAssertEqual(result.attemptCount, 1, "the second use of a plays the second entry of the same script")
        XCTAssertEqual(
            result.calls.map(\.call), [1, 2], "both uses count the calls of the one producer")
    }

    // MARK: - What the consumer sees

    func test_run_everyAttemptFails_deliversAFailureWithNoLabel() throws {
        let result = try run("a.retry(1)", ["a=fail:boom"])
        XCTAssertEqual(result.outcome, .failure, "the failure is delivered")
        XCTAssertEqual(result.error, "boom", "the message of the last failure")
        XCTAssertNil(result.attemptCount, "a failure has no label")
        XCTAssertNil(result.value, "a failure has no value")
        XCTAssertEqual(result.calls.map(\.played), ["fail", "fail"], "both attempts are listed, without their text")
    }

    func test_run_defaultTexts_areOkAndFail() throws {
        XCTAssertEqual(try run("a", ["a=twice"]).value, "ok", "twice has the default success value")
        XCTAssertEqual(try run("a", ["a=later:fail"], real: true).error, "fail", "a later failure has the default message")
    }

    func test_run_twice_isDeliveredOnceAndCompletesTwice() throws {
        let result = try run("a", ["a=twice"])
        XCTAssertEqual(result.deliveries, 1, "the library delivers once")
        XCTAssertEqual(result.calls.map(\.completions), [2], "the producer completed twice")
    }

    func test_run_hold_stallsAtTheDeadline() throws {
        let result = try run("a.retry(3)", ["a=hold"], timeout: 0.05)
        XCTAssertEqual(result.outcome, .stalled, "nothing was delivered")
        XCTAssertEqual(result.deliveries, 0, "no delivery")
        XCTAssertNil(result.attemptCount, "no label")
        XCTAssertNil(result.deliveredOnCallingThread, "nothing was delivered on any thread")
        XCTAssertEqual(result.calls.map(\.played), ["hold"], "the held attempt is the only call")
    }

    // MARK: - Threads

    func test_run_ok_isDeliveredOnTheCallingThread() throws {
        XCTAssertEqual(try run("a", ["a=ok"], real: true).deliveredOnCallingThread, true,
            "a producer that completes during its call")
    }

    func test_run_later_isDeliveredOnAnotherThread() throws {
        let result = try run("a", ["a=later"], real: true)
        XCTAssertEqual(result.outcome, .success, "the later success arrives")
        XCTAssertEqual(result.deliveredOnCallingThread, false, "from a thread that is not the calling thread")
    }

    func test_run_laterAfterALaterFailure_isNeverOnAThreadThatCouldBeTakenForTheCallingOne() throws {
        let result = try run("a.retry(1)", ["a=later:fail,later:ok"], real: true)
        XCTAssertEqual(result.attemptCount, 1, "the second attempt succeeded")
        XCTAssertEqual(result.deliveredOnCallingThread, false,
            "the thread of the first attempt may be gone, but its identity is not reused")
    }

    // MARK: - Bounds

    func test_run_hugeRetryWithEveryCallFailing_endsAtTheDeadline() throws {
        let result = try run("a.retry(18446744073709551615)", ["a=fail"], timeout: 0.3, real: true)
        XCTAssertEqual(result.outcome, .stalled, "the deadline ended a run that would take longer than the machine lives")
        XCTAssertEqual(result.calls.count, RunRecordLimit.calls, "the list keeps its first calls and no more")
        XCTAssertGreaterThan(result.callsTotal, RunRecordLimit.calls, "the counter goes on after the list is full")
    }

    func test_run_hugeRetry_theWorkerThreadEndsOnceTheDeadlinePassed() throws {
        let starter = TrackingThreadStarter()
        let parsed = try ExpressionParser().parse("a.retry(18446744073709551615)")
        let bindings = try ProducerBindings(bindings: [ProducerBinding.parse("a=fail")], for: parsed)
        let request = RunRequest(expression: parsed.expression, bindings: bindings, mode: .call, timeoutSeconds: 0.2)
        _ = makeSUT(threads: starter).run(request)
        XCTAssertTrue(
            starter.allEnded(within: 10), "after the deadline each producer call holds, so the chain ends and the thread returns")
    }

    // MARK: - runAsync

    func test_run_async_success_hasTheLabelOfTheOutcome() throws {
        let result = try run("a.retry(1)", ["a=fail,ok:done"], mode: .async)
        XCTAssertEqual(result.outcome, .success, "runAsync returns")
        XCTAssertEqual(result.value, "done", "the value is mapped to text")
        XCTAssertEqual(result.attemptCount, 1, "the label of DMActionOutcome")
        XCTAssertNil(result.deliveredOnCallingThread, "an async run has no calling thread to compare")
    }

    func test_run_async_failureAndStall() throws {
        let failed = try run("a", ["a=fail:boom"], mode: .async)
        XCTAssertEqual(failed.outcome, .failure, "runAsync throws")
        XCTAssertEqual(failed.error, "boom", "the error of the last attempt")
        XCTAssertNil(failed.attemptCount, "a failure has no label")
        let stalled = try run("a", ["a=hold"], mode: .async, timeout: 0.1)
        XCTAssertEqual(stalled.outcome, .stalled, "runAsync never returns")
        XCTAssertEqual(stalled.deliveries, 0, "nothing was delivered")
    }
}
