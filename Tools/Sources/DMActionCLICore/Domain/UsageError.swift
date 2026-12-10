/// A mistake of the call: a bad expression, script, expectation or option. It ends the command with status 2.
public struct UsageError: Error, Equatable, Sendable {
    /// A sentence that says what is wrong.
    public let message: String
    /// The 1-based column in the text of the expression, or nil when the mistake is in an option.
    public let column: Int?

    /// Creates the error.
    public init(_ message: String, column: Int? = nil) {
        self.message = message
        self.column = column
    }
}
