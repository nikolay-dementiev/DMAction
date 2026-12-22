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
    let pauser: any Pauser

    typealias Completion = (Result<any Copyable, any Error>) -> Void

    func action(for name: String) -> (@escaping Completion) -> Void {
        // The command checks the bindings against the expression (ProducerBindings), so a name that is not bound does not
        // reach here from the command line. RunRequest itself does not check; holding is the safe answer to a caller that
        // builds one by hand.
        let script = bindings.script(for: name) ?? Script(entries: [ScriptEntry(kind: .hold, text: nil)])
        let record = record
        let threads = threads
        let pauser = pauser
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
                    if let delay = ticket.entry.delaySeconds, delay > 0 {
                        pauser.pause(seconds: delay)
                    }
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
