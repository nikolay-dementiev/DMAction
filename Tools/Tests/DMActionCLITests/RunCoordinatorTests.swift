import DMActionCLICore
import Dispatch
import os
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

/// A waiter that records the waits asked of it and answers without any clock, so no test depends on how fast the machine runs.
private final class FakeWaiter: Waiter {
    enum Behavior {
        /// Reports the deadline at once.
        case timesOutAtOnce
        /// Reports whether it was signalled, waiting for the signal as long as it takes (the cap only ends a hung test).
        case untilSignalled
        /// Returns once another waiter was signalled, then reports the deadline.
        case afterSignalOf(FakeWaiter)
        /// Does what the test says, then answers as it says.
        case custom(@Sendable (Double) -> Bool)
    }

    private let behavior: Behavior
    private let onSignal: (@Sendable () -> Void)?
    private let event = DispatchSemaphore(value: 0)
    private let asked = OSAllocatedUnfairLock(initialState: [Double]())

    init(_ behavior: Behavior, onSignal: (@Sendable () -> Void)? = nil) {
        self.behavior = behavior
        self.onSignal = onSignal
    }

    var requests: [Double] { asked.withLock { $0 } }

    func signal() {
        event.signal()
        onSignal?()
    }

    func wait(timeoutSeconds: Double) -> Bool {
        asked.withLock { $0.append(timeoutSeconds) }
        switch behavior {
        case .timesOutAtOnce:
            return false
        case .untilSignalled:
            return event.wait(timeout: .now() + 10) == .success
        case .afterSignalOf(let other):
            if other.event.wait(timeout: .now() + 10) == .success { other.event.signal() }
            return false
        case .custom(let body):
            return body(timeoutSeconds)
        }
    }
}

/// A pause that waits for nobody: it records what was asked, and a test may hold it until it says so.
private final class FakePauser: Pauser {
    private let asked = OSAllocatedUnfairLock(initialState: [Double]())
    private let holds: Bool
    private let entered = DispatchSemaphore(value: 0)
    private let released = DispatchSemaphore(value: 0)

    init(holds: Bool = false) {
        self.holds = holds
    }

    var requests: [Double] { asked.withLock { $0 } }

    func pause(seconds: Double) {
        asked.withLock { $0.append(seconds) }
        entered.signal()
        if holds { _ = released.wait(timeout: .now() + 10) }
    }

    func waitUntilEntered() {
        _ = entered.wait(timeout: .now() + 10)
    }

    func release() {
        released.signal()
    }
}

/// Hands out fake waiters: the first is the run's own, the next ones are the waits that follow a cancellation.
private final class FakeWaiters: WaiterFactory {
    private let first: FakeWaiter.Behavior
    private let firstOnSignal: (@Sendable () -> Void)?
    private let rest: FakeWaiter.Behavior?
    private let made = OSAllocatedUnfairLock(initialState: [FakeWaiter]())

    /// `rest` is how the waits after the first behave; by default they end once the first waiter was signalled.
    init(
        first: FakeWaiter.Behavior, firstOnSignal: (@Sendable () -> Void)? = nil, rest: FakeWaiter.Behavior? = nil
    ) {
        self.first = first
        self.firstOnSignal = firstOnSignal
        self.rest = rest
    }

    var waiters: [FakeWaiter] { made.withLock { $0 } }

    func makeWaiter() -> any Waiter {
        made.withLock { list in
            let waiter =
                list.isEmpty
                ? FakeWaiter(first, onSignal: firstOnSignal) : FakeWaiter(rest ?? .afterSignalOf(list[0]))
            list.append(waiter)
            return waiter
        }
    }
}

final class RunCoordinatorTests: XCTestCase {
    private func makeSUT(real: Bool = false, threads tracking: (any ThreadStarter)? = nil) -> RunCoordinator {
        let threads: any ThreadStarter = tracking ?? (real ? LiveThreadStarter() : InlineThreadStarter())
        return RunCoordinator(
            threads: threads, identity: LiveThreadIdentity(), waiters: SemaphoreWaiterFactory(), pauser: LivePauser())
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

    // MARK: - The pause of a later entry

    func test_run_laterWithAPause_asksThePauserFromAnotherThreadAndThenCompletes() throws {
        let pauser = FakePauser()
        let parsed = try ExpressionParser().parse("a")
        let bindings = try ProducerBindings(bindings: [ProducerBinding.parse("a=later:2:ok")], for: parsed)
        let request = RunRequest(expression: parsed.expression, bindings: bindings, mode: .call, timeoutSeconds: 10)
        let coordinator = RunCoordinator(
            threads: LiveThreadStarter(), identity: LiveThreadIdentity(), waiters: SemaphoreWaiterFactory(), pauser: pauser)
        let result = coordinator.run(request)
        XCTAssertEqual(pauser.requests, [2], "the pause of the entry, once")
        XCTAssertEqual(result.outcome, .success, "the completion came after the pause")
        XCTAssertEqual(result.deliveredOnCallingThread, false, "from the thread that paused")
    }

    func test_run_laterWithoutAPause_neverAsksThePauser() throws {
        let pauser = FakePauser()
        let parsed = try ExpressionParser().parse("a.retry(1)")
        let bindings = try ProducerBindings(bindings: [ProducerBinding.parse("a=later:fail,later:0:ok")], for: parsed)
        let request = RunRequest(expression: parsed.expression, bindings: bindings, mode: .call, timeoutSeconds: 10)
        let result = RunCoordinator(
            threads: LiveThreadStarter(), identity: LiveThreadIdentity(), waiters: SemaphoreWaiterFactory(), pauser: pauser
        ).run(request)
        XCTAssertEqual(result.attemptCount, 1, "both attempts played")
        XCTAssertEqual(pauser.requests, [], "no pause and a pause of 0 wait for nothing")
    }

    // MARK: - Cancellation

    private func cancel(
        _ text: String, _ producers: [String], after: Double, timeout: Double, waiters: FakeWaiters,
        threads: any ThreadStarter = InlineThreadStarter(), pauser: any Pauser = FakePauser()
    ) throws -> RunResult {
        let parsed = try ExpressionParser().parse(text)
        let bindings = try ProducerBindings(bindings: producers.map { try ProducerBinding.parse($0) }, for: parsed)
        let request = RunRequest(
            expression: parsed.expression, bindings: bindings, mode: .async, timeoutSeconds: timeout,
            cancelAfterSeconds: after)
        return RunCoordinator(threads: threads, identity: LiveThreadIdentity(), waiters: waiters, pauser: pauser).run(request)
    }

    func test_run_cancelAfterZero_startsNoProducerEveryTime() throws {
        for round in 1...200 {
            let waiters = FakeWaiters(first: .timesOutAtOnce)
            let result = try cancel("a.retry(2)", ["a=ok"], after: 0, timeout: 5, waiters: waiters)
            XCTAssertEqual(result.outcome, .cancelled, "round \(round): the library threw the CancellationError")
            XCTAssertEqual(result.callsTotal, 0, "round \(round): a task cancelled before the call starts no producer")
            XCTAssertEqual(result.deliveries, 1, "round \(round): the throw is the one delivery")
            XCTAssertNil(result.value, "round \(round): nothing was mapped")
        }
    }

    func test_run_cancelAfter_stopsTheWaitOfAProducerThatNeverCompletes() throws {
        let waiters = FakeWaiters(first: .timesOutAtOnce)
        let result = try cancel("a", ["a=hold"], after: 1, timeout: 5, waiters: waiters)
        XCTAssertEqual(result.outcome, .cancelled, "the cancellation ended the wait of runAsync")
        XCTAssertEqual(result.deliveries, 1, "the throw of the library is the one delivery, also when it came before the call")
        XCTAssertEqual(
            waiters.waiters.map(\.requests), [[1], [4]], "one wait up to the cancellation, one for the rest of the timeout")
    }

    func test_run_cancelAfter_afterTheDelivery_isNeverFired() throws {
        let waiters = FakeWaiters(first: .untilSignalled)
        let result = try cancel("a", ["a=ok"], after: 1, timeout: 5, waiters: waiters)
        XCTAssertEqual(result.outcome, .success, "the run delivered before the cancellation was due")
        XCTAssertEqual(waiters.waiters.map(\.requests), [[1]], "no wait follows a run that delivered")
    }

    func test_run_aProducerFailureThatLooksLikeACancellation_isAFailure() throws {
        let waiters = FakeWaiters(first: .untilSignalled)
        let result = try cancel("a", ["a=fail:CancellationError()"], after: 1, timeout: 5, waiters: waiters)
        XCTAssertEqual(result.outcome, .failure, "only the type that the library throws makes a run cancelled")
        XCTAssertEqual(result.error, "CancellationError()", "the text of the producer's own error")
    }

    // MARK: - What the library does after the cancellation

    func test_run_cancel_stopsNoRetryAndTheLateResultIsMappedOnce() throws {
        let pauser = FakePauser(holds: true)
        let threads = TrackingThreadStarter()
        let waiters = FakeWaiters(
            first: .custom { _ in
                pauser.waitUntilEntered()
                return false
            },
            firstOnSignal: { pauser.release() },
            rest: .custom { _ in threads.allEnded(within: 10) && false })
        let result = try cancel(
            "a.retry(1)", ["a=later:1:fail,ok"], after: 1, timeout: 5, waiters: waiters, threads: threads, pauser: pauser)
        XCTAssertEqual(result.outcome, .cancelled, "the caller got the CancellationError")
        XCTAssertEqual(result.calls.map(\.played), ["later:fail", "ok"], "the retry still made its second call after the cancel")
        XCTAssertEqual(result.calls.map(\.completions), [1, 1], "both completions arrived")
        XCTAssertEqual(result.deliveries, 1, "the throw is the one delivery; a later completion is not a delivery")
        XCTAssertEqual(result.mapperCalls, 1, "the late result was mapped once, and dropped")
    }

    func test_run_cancel_aLateCompletionRaisesCompletionsAndMapperCallsOnly() throws {
        let pauser = FakePauser(holds: true)
        let threads = TrackingThreadStarter()
        let waiters = FakeWaiters(
            first: .custom { _ in
                pauser.waitUntilEntered()
                return false
            },
            firstOnSignal: { pauser.release() },
            rest: .custom { _ in threads.allEnded(within: 10) && false })
        let result = try cancel("a", ["a=later:1:ok"], after: 1, timeout: 5, waiters: waiters, threads: threads, pauser: pauser)
        XCTAssertEqual(result.calls.map(\.completions), [1], "the producer completed once, after the cancel")
        XCTAssertEqual(result.mapperCalls, 1, "mapped once")
        XCTAssertEqual(result.deliveries, 1, "and not delivered again")
    }

    func test_run_async_twice_isMappedOnceWhileCompletingTwice() throws {
        let result = try run("a", ["a=twice"], mode: .async)
        XCTAssertEqual(result.calls.map(\.completions), [2], "the producer completed twice")
        XCTAssertEqual(result.mapperCalls, 1, "the mapper ran once: completions are not mapper calls")
    }

    func test_run_call_hasNoMapper() throws {
        XCTAssertNil(try run("a", ["a=ok"]).mapperCalls, "call syntax maps nothing")
    }
}
