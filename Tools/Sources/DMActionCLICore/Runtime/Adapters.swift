import Dispatch
import Foundation

/// A thread of the system, by an identity that is never reused while the process runs.
public struct ThreadToken: Hashable, Sendable {
    /// The identity.
    public let id: UInt64

    /// Creates the token.
    public init(id: UInt64) {
        self.id = id
    }
}

/// Starts a thread that runs a body and ends.
public protocol ThreadStarter: Sendable {
    /// Runs `body` on a new thread.
    func start(_ body: @escaping @Sendable () -> Void)
}

/// Tells which thread is running.
public protocol ThreadIdentity: Sendable {
    /// The token of the calling thread.
    func current() -> ThreadToken
}

/// One signal that a run is over, and a wait for it with a deadline.
public protocol Waiter: Sendable {
    /// Ends the wait.
    func signal()
    /// Waits for the signal. True when it came, false when `timeoutSeconds` passed first.
    func wait(timeoutSeconds: Double) -> Bool
}

/// Waits for a length of time and nothing else.
public protocol Pauser: Sendable {
    /// Returns after `seconds`.
    func pause(seconds: Double)
}

/// Makes a waiter for each run.
public protocol WaiterFactory: Sendable {
    /// A fresh waiter that has not been signalled.
    func makeWaiter() -> any Waiter
}

/// A pause on a semaphore that nothing signals, so it ends at its deadline.
public struct LivePauser: Pauser {
    /// Creates the pauser.
    public init() {}

    /// Blocks the calling thread for `seconds`.
    public func pause(seconds: Double) {
        _ = DispatchSemaphore(value: 0).wait(timeout: .now() + seconds)
    }
}

/// Threads of the system with a stack large enough for a long chain of attempts.
public struct LiveThreadStarter: ThreadStarter {
    /// Creates the starter.
    public init() {}

    /// Runs `body` on a detached thread of 16 MiB of stack.
    public func start(_ body: @escaping @Sendable () -> Void) {
        let thread = Thread(block: body)
        thread.stackSize = 16 << 20
        thread.start()
    }
}

/// The identity of a thread by its id in the system, which a later thread does not get.
public struct LiveThreadIdentity: ThreadIdentity {
    /// Creates the identity.
    public init() {}

    /// The id of the calling thread.
    public func current() -> ThreadToken {
        var id: UInt64 = 0
        pthread_threadid_np(nil, &id)
        return ThreadToken(id: id)
    }
}

/// A waiter on a semaphore.
public struct SemaphoreWaiterFactory: WaiterFactory {
    /// Creates the factory.
    public init() {}

    /// A fresh semaphore waiter.
    public func makeWaiter() -> any Waiter {
        SemaphoreWaiter()
    }
}

private final class SemaphoreWaiter: Waiter {
    private let semaphore = DispatchSemaphore(value: 0)

    func signal() {
        semaphore.signal()
    }

    func wait(timeoutSeconds: Double) -> Bool {
        semaphore.wait(timeout: .now() + timeoutSeconds) == .success
    }
}

/// Standard output and standard error of the process.
public struct StandardStreams: OutputSink {
    /// Creates the streams.
    public init() {}

    /// Writes to standard output. It returns false when the stream is closed or full.
    public func standardOutput(_ text: String) -> Bool {
        write(text, to: stdout)
    }

    /// Writes to standard error.
    public func standardError(_ text: String) {
        _ = write(text, to: stderr)
    }

    private func write(_ text: String, to stream: UnsafeMutablePointer<FILE>) -> Bool {
        guard fputs(text, stream) != EOF, fflush(stream) == 0 else {
            // The stream is closed or full. Standard error is the one other place to say so.
            if stream != stderr {
                fputs("dmaction: could not write to standard output\n", stderr)
            }
            return false
        }
        return true
    }
}
