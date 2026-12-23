/// The arguments of `dmaction run`, read and checked.
public struct RunCommand: Equatable, Sendable {
    /// The seconds to wait for a delivery when `--timeout` is not given.
    public static let defaultTimeoutSeconds = 2.0
    /// The most seconds that `--timeout` accepts.
    public static let maximumTimeoutSeconds = 3600.0

    /// The text of the expression, as it was typed.
    public let expressionText: String
    /// The expression and the names it uses.
    public let parsed: ParsedExpression
    /// The scripts of the producers.
    public let bindings: ProducerBindings
    /// Call syntax or `runAsync`.
    public let mode: RunMode
    /// The seconds to wait for a delivery.
    public let timeoutSeconds: Double
    /// The seconds after which the task of an async run is cancelled, or nil for no cancellation.
    public let cancelAfterSeconds: Double?
    /// What the run must show.
    public let expectations: [Expectation]

    /// The request that the coordinator runs.
    public var request: RunRequest {
        RunRequest(
            expression: parsed.expression, bindings: bindings, mode: mode, timeoutSeconds: timeoutSeconds,
            cancelAfterSeconds: cancelAfterSeconds)
    }

    /// Reads the arguments that follow `run`, with `--json`, `--help` and `--` already taken off.
    public static func parse(_ arguments: [String]) throws(UsageError) -> RunCommand {
        var expression: String?
        var producers: [ProducerBinding] = []
        var expectations: [Expectation] = []
        var mode = RunMode.call
        var timeout = defaultTimeoutSeconds
        var cancelAfter: Double?
        var index = 0
        func value(for option: String) throws(UsageError) -> String {
            index += 1
            guard index < arguments.count else { throw UsageError("\(option) needs a value") }
            return arguments[index]
        }
        while index < arguments.count {
            let argument = arguments[index]
            switch argument {
            case "--producer":
                producers.append(try ProducerBinding.parse(try value(for: argument)))
            case "--expect":
                expectations.append(try Expectation.parse(try value(for: argument)))
            case "--timeout":
                timeout = try seconds(try value(for: argument))
            case "--cancel-after":
                cancelAfter = try cancelSeconds(try value(for: argument))
            case "--async":
                mode = .async
            default:
                guard !argument.hasPrefix("--") else { throw UsageError("unknown option '\(argument)'") }
                guard expression == nil else { throw UsageError("run takes one expression") }
                expression = argument
            }
            index += 1
        }
        guard let expression else { throw UsageError("run needs an expression") }
        try checkCancellation(cancelAfter, mode: mode, timeout: timeout)
        let parsed = try ExpressionParser().parse(expression)
        let bindings = try ProducerBindings(bindings: producers, for: parsed)
        return RunCommand(
            expressionText: expression, parsed: parsed, bindings: bindings, mode: mode, timeoutSeconds: timeout,
            cancelAfterSeconds: cancelAfter, expectations: expectations)
    }

    /// A cancellation needs a task to cancel, and a deadline after it, or the run would end before it is seen.
    private static func checkCancellation(_ cancelAfter: Double?, mode: RunMode, timeout: Double) throws(UsageError) {
        guard let cancelAfter else { return }
        guard mode == .async else { throw UsageError("--cancel-after works only with --async") }
        guard cancelAfter < timeout else {
            throw UsageError("--cancel-after must be below --timeout, or the run ends before the cancellation")
        }
    }

    private static func cancelSeconds(_ text: String) throws(UsageError) -> Double {
        guard let seconds = Double(text), seconds >= 0, seconds <= maximumTimeoutSeconds else {
            throw UsageError("--cancel-after takes seconds from 0 up to 3600")
        }
        return seconds
    }

    private static func seconds(_ text: String) throws(UsageError) -> Double {
        guard let seconds = Double(text), seconds > 0, seconds <= maximumTimeoutSeconds else {
            throw UsageError("--timeout takes seconds above 0 and up to 3600")
        }
        return seconds
    }
}
