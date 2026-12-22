/// How a run is started.
public enum RunMode: String, Equatable, Sendable {
    /// Call syntax: `action(completion:)`.
    case call
    /// `runAsync`.
    case async
}

/// How a run ended.
public enum RunOutcome: String, Equatable, Sendable {
    /// The consumer received a success.
    case success
    /// The consumer received a failure.
    case failure
    /// Nothing was delivered by the deadline.
    case stalled
    /// The library threw `CancellationError` to the caller of `runAsync`.
    case cancelled
}

/// One call of a producer.
public struct CallRecord: Equatable, Sendable {
    /// The name of the producer.
    public let producer: String
    /// The number of the call of this producer, from 1.
    public let call: Int
    /// The entry that was played, without its text.
    public let played: String
    /// How many times the producer called its completion.
    public var completions: Int

    /// Creates the record.
    public init(producer: String, call: Int, played: String, completions: Int) {
        self.producer = producer
        self.call = call
        self.played = played
        self.completions = completions
    }
}

/// What a run delivered, and what its producers did.
public struct RunResult: Equatable, Sendable {
    /// How the run was started.
    public let mode: RunMode
    /// How it ended.
    public let outcome: RunOutcome
    /// The value of a success, else nil.
    public let value: String?
    /// The message of a failure, else nil.
    public let error: String?
    /// The label of a success, else nil. A failure has no label.
    public let attemptCount: UInt?
    /// How many times the consumer was called.
    public let deliveries: Int
    /// Whether the consumer ran on the thread that made the call. Nil when nothing was delivered or the run was async.
    public let deliveredOnCallingThread: Bool?
    /// The first calls of the producers, in order. At most ``RunRecordLimit/calls``.
    public let calls: [CallRecord]
    /// Every call of every producer, also those that `calls` does not list.
    public let callsTotal: Int
    /// How many times the mapper that `runAsync` was given was called. Nil in call syntax, which has no mapper.
    public let mapperCalls: Int?
    /// The seconds after which the task was cancelled, or nil when it was not asked to be.
    public let cancelAfterSeconds: Double?
    /// The seconds that the run was observed for at most.
    public let timeoutSeconds: Double

    /// Creates the result.
    public init(
        mode: RunMode, outcome: RunOutcome, value: String?, error: String?, attemptCount: UInt?, deliveries: Int,
        deliveredOnCallingThread: Bool?, calls: [CallRecord], callsTotal: Int, mapperCalls: Int? = nil,
        cancelAfterSeconds: Double? = nil, timeoutSeconds: Double = 0
    ) {
        self.mode = mode
        self.outcome = outcome
        self.value = value
        self.error = error
        self.attemptCount = attemptCount
        self.deliveries = deliveries
        self.deliveredOnCallingThread = deliveredOnCallingThread
        self.calls = calls
        self.callsTotal = callsTotal
        self.mapperCalls = mapperCalls
        self.cancelAfterSeconds = cancelAfterSeconds
        self.timeoutSeconds = timeoutSeconds
    }
}

/// The size limits of a result.
public enum RunRecordLimit {
    /// How many calls a result lists.
    public static let calls = 1000
}
