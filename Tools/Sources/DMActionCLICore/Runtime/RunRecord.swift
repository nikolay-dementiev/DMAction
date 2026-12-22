import os

/// A producer call that the record accepted.
struct CallTicket: Sendable {
    let entry: ScriptEntry
    let call: Int
    /// The place of the call in the list, or nil when the list is full.
    let index: Int?
}

/// What the consumer received.
enum Delivery: Equatable, Sendable {
    case success(value: String, attemptCount: UInt?)
    case failure(message: String)
    case cancelled(message: String)
}

/// What a run did, behind one lock. The deadline closes it in one step: whatever arrives afterwards, a producer call,
/// a completion or a delivery, is not recorded, so a run is either delivered or stalled and never both.
final class RunRecord: Sendable {
    struct Snapshot: Sendable {
        let calls: [CallRecord]
        let callsTotal: Int
        let mapperCalls: Int
        let deliveries: Int
        let first: Delivery?
        let deliveryThread: ThreadToken?
        let callingThread: ThreadToken?
    }

    private struct State: Sendable {
        var closed = false
        var calls: [CallRecord] = []
        var callsTotal = 0
        var mapperCalls = 0
        var callsPerProducer: [String: Int] = [:]
        var deliveries = 0
        var first: Delivery?
        var deliveryThread: ThreadToken?
        var callingThread: ThreadToken?
        var callReturned = false
    }

    private let state = OSAllocatedUnfairLock(initialState: State())
    private let waiter: any Waiter

    init(waiter: any Waiter) {
        self.waiter = waiter
    }

    /// Records a producer call and says what it plays. Nil when the record is closed.
    func beginCall(producer: String, script: Script) -> CallTicket? {
        state.withLock { state in
            guard !state.closed else { return nil }
            let call = (state.callsPerProducer[producer] ?? 0) + 1
            state.callsPerProducer[producer] = call
            state.callsTotal += 1
            let entry = script.entry(forCall: call)
            var index: Int?
            if state.calls.count < RunRecordLimit.calls {
                index = state.calls.count
                state.calls.append(CallRecord(producer: producer, call: call, played: entry.played, completions: 0))
            }
            return CallTicket(entry: entry, call: call, index: index)
        }
    }

    /// Records a completion of a producer. False when the record is closed: the completion must not reach the library.
    func noteCompletion(of ticket: CallTicket) -> Bool {
        state.withLock { state in
            guard !state.closed else { return false }
            if let index = ticket.index {
                state.calls[index].completions += 1
            }
            return true
        }
    }

    /// Records a call of the mapper that `runAsync` was given. Nothing after the close is counted.
    func noteMapperCall() {
        state.withLock { state in
            guard !state.closed else { return }
            state.mapperCalls += 1
        }
    }

    /// Records the thread that makes the call.
    func noteCallingThread(_ thread: ThreadToken) {
        state.withLock { $0.callingThread = thread }
    }

    /// Records a call of the consumer.
    func noteDelivery(_ delivery: Delivery, on thread: ThreadToken?, endsTheCall: Bool = false) {
        let ready = state.withLock { state -> Bool in
            guard !state.closed else { return false }
            state.deliveries += 1
            if state.first == nil {
                state.first = delivery
                state.deliveryThread = thread
            }
            if endsTheCall {
                state.callReturned = true
            }
            return state.first != nil && state.callReturned
        }
        if ready { waiter.signal() }
    }

    /// Records that the call that started the run has returned.
    func noteCallReturned() {
        let ready = state.withLock { state -> Bool in
            guard !state.closed else { return false }
            state.callReturned = true
            return state.first != nil
        }
        if ready { waiter.signal() }
    }

    /// Closes the record and returns what it holds.
    func close() -> Snapshot {
        state.withLock { state in
            state.closed = true
            return Snapshot(
                calls: state.calls, callsTotal: state.callsTotal, mapperCalls: state.mapperCalls,
                deliveries: state.deliveries, first: state.first,
                deliveryThread: state.deliveryThread, callingThread: state.callingThread)
        }
    }
}
