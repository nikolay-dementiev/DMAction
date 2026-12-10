import DMAction

/// The failure that a `fail` entry completes with.
struct ScriptedFailure: Error, Equatable {
    let message: String
}

/// Builds the producers that play scripts, one per name. A producer never decides anything about the run: it plays the
/// entry of its call and reports to the record.
struct ScriptedProducers: Sendable {
    let bindings: ProducerBindings
    let record: RunRecord
    let threads: any ThreadStarter

    typealias Completion = (Result<any Copyable, any Error>) -> Void

    func action(for name: String) -> (@escaping Completion) -> Void {
        // A name that the call did not bind cannot reach here through RunRequest, which checks the bindings against the
        // expression. Holding is the safe answer to a mistake of the caller of this type.
        let script = bindings.script(for: name) ?? Script(entries: [ScriptEntry(kind: .hold, text: nil)])
        let record = record
        let threads = threads
        return { completion in
            guard let ticket = record.beginCall(producer: name, script: script) else { return }
            switch ticket.entry.kind {
            case .hold:
                return
            case .ok, .fail:
                Self.complete(ticket, record: record, with: completion)
            case .twice:
                Self.complete(ticket, record: record, with: completion)
                Self.complete(ticket, record: record, with: completion)
            case .laterOK, .laterFail:
                // The library documents that a completion may be called from any thread, so it travels to one.
                nonisolated(unsafe) let deferred = completion
                threads.start {
                    Self.complete(ticket, record: record, with: deferred)
                }
            }
        }
    }

    private static func complete(_ ticket: CallTicket, record: RunRecord, with completion: Completion) {
        guard record.noteCompletion(of: ticket) else { return }
        switch ticket.entry.kind {
        case .ok, .laterOK, .twice:
            completion(.success(ticket.entry.successValue))
        case .fail, .laterFail:
            completion(.failure(ScriptedFailure(message: ticket.entry.failureMessage)))
        case .hold:
            return
        }
    }
}
