/// A mistake of the call: a bad expression, script, expectation or option. It ends the command with status 2.
public struct UsageError: Error, Equatable, Sendable {
    /// A sentence that says what is wrong.
    public let message: String
    /// The 1-based column in the text of the expression, or nil when the mistake is in an option.
    public let column: Int?
    /// The text that the column refers to, when there is a column. It is for showing the place; two errors are the same
    /// when their message and column are.
    public let source: String?

    /// Creates the error.
    public init(_ message: String, column: Int? = nil, source: String? = nil) {
        self.message = message
        self.column = column
        self.source = source
    }

    /// Two errors are equal when they say the same thing at the same column.
    public static func == (lhs: UsageError, rhs: UsageError) -> Bool {
        lhs.message == rhs.message && lhs.column == rhs.column
    }
}
