import DMAction
import os

/// What to run.
public struct RunRequest: Sendable {
    /// The action, in the notation of the documentation.
    public let expression: ActionExpression
    /// The scripts of its producers.
    public let bindings: ProducerBindings
    /// Call syntax or `runAsync`.
    public let mode: RunMode
    /// How long to wait for a delivery, in seconds.
    public let timeoutSeconds: Double
    /// After how many seconds the task of an async run is cancelled, or nil for never.
    public let cancelAfterSeconds: Double?

    /// Creates the request.
    public init(
        expression: ActionExpression, bindings: ProducerBindings, mode: RunMode, timeoutSeconds: Double,
        cancelAfterSeconds: Double? = nil
    ) {
        self.expression = expression
        self.bindings = bindings
        self.mode = mode
        self.timeoutSeconds = timeoutSeconds
        self.cancelAfterSeconds = cancelAfterSeconds
    }
}

/// Runs one action of the library and reports what happened. The flow of one run is its own: build the action with the
/// library's own `retry` and `fallbackTo`, run it on a thread of its own, wait for the delivery or the deadline, judge.
public struct RunCoordinator: Sendable {
    private let threads: any ThreadStarter
    private let identity: any ThreadIdentity
    private let waiters: any WaiterFactory
    private let pauser: any Pauser

    /// Creates the coordinator. The pauser waits out the pause of a `later` entry.
    public init(
        threads: any ThreadStarter, identity: any ThreadIdentity, waiters: any WaiterFactory,
        pauser: any Pauser = LivePauser()
    ) {
        self.threads = threads
        self.identity = identity
        self.waiters = waiters
        self.pauser = pauser
    }

    /// Runs the request. It returns when the run delivered and its call returned, or at the deadline.
    public func run(_ request: RunRequest) -> RunResult {
        let waiter = waiters.makeWaiter()
        let record = RunRecord(waiter: waiter)
        switch request.mode {
        case .call:
            startCall(request, record: record)
            _ = waiter.wait(timeoutSeconds: request.timeoutSeconds)
        case .async:
            observeAsync(request, record: record, waiter: waiter)
        }
        return result(of: record.close(), request: request)
    }

    // MARK: - Starting

    private func startCall(_ request: RunRequest, record: RunRecord) {
        let identity = identity
        let producers = ScriptedProducers(bindings: request.bindings, record: record, threads: threads, pauser: pauser)
        let expression = request.expression
        threads.start {
            record.noteCallingThread(identity.current())
            let action = Self.build(expression, producers: producers)
            action(completion: { result in
                record.noteDelivery(Self.delivery(of: result), on: identity.current())
            })
            record.noteCallReturned()
        }
    }

    /// Starts the task, cancels it when the request says so, and waits as the request needs.
    ///
    /// A run that was cancelled is observed until the timeout, not until its first delivery: the throw of the library is
    /// that delivery, and what the library does after it (a retry, a late completion) is what the run is there to show.
    /// That wait is on a waiter of its own, which nothing signals.
    private func observeAsync(_ request: RunRequest, record: RunRecord, waiter: any Waiter) {
        let gate = StartGate()
        let task = startAsync(request, record: record, gate: gate)
        guard let cancelAfter = request.cancelAfterSeconds else {
            gate.open()
            _ = waiter.wait(timeoutSeconds: request.timeoutSeconds)
            return
        }
        if cancelAfter == 0 {
            // The task is cancelled before it runs a line, so the library sees it cancelled when the call starts.
            task.cancel()
            gate.open()
        } else {
            gate.open()
            if waiter.wait(timeoutSeconds: cancelAfter) { return }
            task.cancel()
        }
        _ = waiters.makeWaiter().wait(timeoutSeconds: request.timeoutSeconds - cancelAfter)
    }

    private func startAsync(_ request: RunRequest, record: RunRecord, gate: StartGate) -> Task<Void, Never> {
        let producers = ScriptedProducers(bindings: request.bindings, record: record, threads: threads, pauser: pauser)
        let expression = request.expression
        return Task.detached {
            await gate.wait()
            let action = Self.build(expression, producers: producers)
            do {
                let outcome = try await action.runAsync { value in
                    record.noteMapperCall()
                    return String(describing: value)
                }
                record.noteDelivery(
                    .success(value: outcome.value, attemptCount: outcome.attemptCount), on: nil, endsTheCall: true)
            } catch let cancellation as CancellationError {
                record.noteDelivery(
                    .cancelled(message: String(describing: cancellation)), on: nil, endsTheCall: true)
            } catch {
                record.noteDelivery(.failure(message: Self.message(of: error)), on: nil, endsTheCall: true)
            }
        }
    }

    // MARK: - Building

    /// Every `.retry` and `.fallbackTo` is one call of the library's method. Nothing is computed here.
    private static func build(_ expression: ActionExpression, producers: ScriptedProducers) -> any DMAction {
        switch expression {
        case .producer(let name):
            return DMButtonAction(producers.action(for: name))
        case .retry(let inner, let count):
            let action = build(inner, producers: producers)
            return action.retry(count)
        case .fallback(let inner, let fallback):
            let action = build(inner, producers: producers)
            let other = build(fallback, producers: producers)
            return action.fallbackTo(other)
        }
    }

    // MARK: - Judging

    private static func delivery(of result: Result<any Copyable, any Error>) -> Delivery {
        switch result.unwrapValue() {
        case .success(let value):
            return .success(value: String(describing: value), attemptCount: result.attemptCount)
        case .failure(let error):
            return .failure(message: message(of: error))
        }
    }

    private static func message(of error: any Error) -> String {
        (error as? ScriptedFailure)?.message ?? String(describing: error)
    }

    private func result(of snapshot: RunRecord.Snapshot, request: RunRequest) -> RunResult {
        let mode = request.mode
        var outcome = RunOutcome.stalled
        var value: String?
        var error: String?
        var label: UInt?
        switch snapshot.first {
        case .success(let delivered, let attemptCount)?:
            (outcome, value, label) = (.success, delivered, attemptCount)
        case .failure(let message)?:
            (outcome, error) = (.failure, message)
        case .cancelled(let message)?:
            (outcome, error) = (.cancelled, message)
        case nil:
            break
        }
        var onCallingThread: Bool?
        if mode == .call, let delivered = snapshot.deliveryThread, let calling = snapshot.callingThread {
            onCallingThread = delivered == calling
        }
        return RunResult(
            mode: mode, outcome: outcome, value: value, error: error, attemptCount: label, deliveries: snapshot.deliveries,
            deliveredOnCallingThread: onCallingThread, calls: snapshot.calls, callsTotal: snapshot.callsTotal,
            mapperCalls: mode == .async ? snapshot.mapperCalls : nil, cancelAfterSeconds: request.cancelAfterSeconds,
            timeoutSeconds: request.timeoutSeconds)
    }
}

/// Holds a task at its first line until the coordinator has decided whether the task starts cancelled.
private final class StartGate: Sendable {
    private struct State {
        var isOpen = false
        var waiting: CheckedContinuation<Void, Never>?
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    func open() {
        let waiting = state.withLock { state -> CheckedContinuation<Void, Never>? in
            state.isOpen = true
            defer { state.waiting = nil }
            return state.waiting
        }
        waiting?.resume()
    }

    func wait() async {
        await withCheckedContinuation { continuation in
            let ready = state.withLock { state -> Bool in
                if state.isOpen { return true }
                state.waiting = continuation
                return false
            }
            if ready { continuation.resume() }
        }
    }
}
