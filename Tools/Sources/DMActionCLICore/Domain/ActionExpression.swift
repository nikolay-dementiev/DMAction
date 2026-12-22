/// An action written in the notation of the documentation of the library: a producer name, with `.retry(n)` and
/// `.fallbackTo(e)` applied from left to right.
public indirect enum ActionExpression: Equatable, Sendable {
    /// A producer, by the name that a `--producer` binds.
    case producer(String)
    /// The receiver run again up to `count` more times after a failure.
    case retry(ActionExpression, count: UInt)
    /// The receiver, then `fallback` when the receiver fails.
    case fallback(ActionExpression, to: ActionExpression)
}
