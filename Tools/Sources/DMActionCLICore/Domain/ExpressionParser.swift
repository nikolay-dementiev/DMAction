/// The producer names of an expression, each with the column of its first use.
public struct ProducerUse: Equatable, Sendable {
    /// The name.
    public let name: String
    /// The 1-based column of its first use.
    public let column: Int

    /// Creates the use.
    public init(name: String, column: Int) {
        self.name = name
        self.column = column
    }
}

/// An expression with the names it uses, in the order of their first use.
public struct ParsedExpression: Equatable, Sendable {
    /// The expression.
    public let expression: ActionExpression
    /// Every name once, by first use.
    public let uses: [ProducerUse]

    /// Creates the parsed expression.
    public init(expression: ActionExpression, uses: [ProducerUse]) {
        self.expression = expression
        self.uses = uses
    }
}

/// Reads the notation of an expression.
public struct ExpressionParser: Sendable {
    /// Creates the parser.
    public init() {}

    /// Reads `text`. Throws a ``UsageError`` with the column of the first mistake.
    public func parse(_ text: String) throws(UsageError) -> ParsedExpression {
        throw UsageError("not implemented")
    }
}
