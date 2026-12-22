/// A value that an expectation names or a run shows.
public enum ExpectationValue: Equatable, Sendable {
    /// Text: an outcome or a value.
    case text(String)
    /// A count or a label.
    case number(UInt)
    /// A yes or no.
    case flag(Bool)
    /// Nothing: a run that has no such value.
    case null
}

/// The facts of a run that `--expect` can name.
public enum ExpectationKey: String, CaseIterable, Sendable {
    /// `success`, `failure`, `stalled` or `cancelled`.
    case outcome
    /// The value of a success.
    case value
    /// The label of a success, or `null`.
    case attemptCount
    /// How many times the consumer was called.
    case deliveries
    /// Whether the consumer ran on the thread that made the call.
    case deliveredOnCallingThread
    /// How many times the mapper of `runAsync` was called, or `null` in call syntax.
    case mapperCalls

    /// The fact in a result.
    func actual(in result: RunResult) -> ExpectationValue {
        switch self {
        case .outcome: .text(result.outcome.rawValue)
        case .value: result.value.map(ExpectationValue.text) ?? .null
        case .attemptCount: result.attemptCount.map(ExpectationValue.number) ?? .null
        case .deliveries: .number(UInt(result.deliveries))
        case .deliveredOnCallingThread: result.deliveredOnCallingThread.map(ExpectationValue.flag) ?? .null
        case .mapperCalls: result.mapperCalls.map { ExpectationValue.number(UInt($0)) } ?? .null
        }
    }
}

/// What one `--expect` found in a run.
public struct ExpectationOutcome: Equatable, Sendable {
    /// The key.
    public let key: ExpectationKey
    /// What the call expected.
    public let expected: ExpectationValue
    /// What the run showed.
    public let actual: ExpectationValue
    /// Whether they are the same. A fact that the run does not have is `null`, which only `null` expects.
    public var held: Bool { expected == actual }
}

/// One `--expect <key>=<value>`.
public struct Expectation: Equatable, Sendable {
    /// The key.
    public let key: ExpectationKey
    /// The expected value.
    public let expected: ExpectationValue

    /// Reads the argument of `--expect`, split at the first equals sign.
    public static func parse(_ argument: String) throws(UsageError) -> Expectation {
        guard let equals = argument.firstIndex(of: "=") else {
            throw UsageError("--expect takes <key>=<value>")
        }
        let name = String(argument[..<equals])
        let text = String(argument[argument.index(after: equals)...])
        guard let key = ExpectationKey(rawValue: name) else {
            let keys = ExpectationKey.allCases.map(\.rawValue).joined(separator: " ")
            throw UsageError("unknown --expect key '\(name)'; keys are \(keys)")
        }
        return Expectation(key: key, expected: try value(of: text, for: key))
    }

    /// Compares the expectation with a run.
    public func evaluate(on result: RunResult) -> ExpectationOutcome {
        ExpectationOutcome(key: key, expected: expected, actual: key.actual(in: result))
    }

    private static func value(of text: String, for key: ExpectationKey) throws(UsageError) -> ExpectationValue {
        switch key {
        case .outcome:
            guard RunOutcome(rawValue: text) != nil else {
                throw UsageError("--expect outcome takes success, failure, stalled or cancelled")
            }
            return .text(text)
        case .value:
            return .text(text)
        case .attemptCount, .mapperCalls:
            if text == "null" { return .null }
            guard let number = UInt(text) else {
                throw UsageError("--expect \(key.rawValue) takes a number or null")
            }
            return .number(number)
        case .deliveries:
            guard let number = UInt(text) else {
                throw UsageError("--expect deliveries takes a number")
            }
            return .number(number)
        case .deliveredOnCallingThread:
            guard let flag = Bool(text) else {
                throw UsageError("--expect deliveredOnCallingThread takes true or false")
            }
            return .flag(flag)
        }
    }
}
