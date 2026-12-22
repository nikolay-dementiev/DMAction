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
    /// The most calls of `retry` and `fallbackTo` that one expression may hold. The check runs before the parser
    /// goes one level deeper, so a deep text ends with an error instead of an exhausted stack.
    static let callLimit = 256

    /// Creates the parser.
    public init() {}

    /// Reads `text`. Throws a ``UsageError`` with the column of the first mistake.
    public func parse(_ text: String) throws(UsageError) -> ParsedExpression {
        do {
            return try read(text)
        } catch {
            throw UsageError(error.message, column: error.column, source: text)
        }
    }

    private func read(_ text: String) throws(UsageError) -> ParsedExpression {
        var scanner = Scanner(characters: Array(text))
        scanner.skipBlanks()
        if scanner.atEnd {
            throw UsageError("the expression is empty", column: 1)
        }
        let expression = try scanner.expression(nested: false)
        return ParsedExpression(expression: expression, uses: scanner.uses)
    }
}

// MARK: - Scanner

private struct Scanner {
    let characters: [Character]
    var position = 0
    var calls = 0
    var uses: [ProducerUse] = []

    init(characters: [Character]) {
        self.characters = characters
    }

    var atEnd: Bool { position >= characters.count }
    var current: Character? { atEnd ? nil : characters[position] }
    /// The 1-based column of the character at `position`; past the end it is the column after the last one.
    var column: Int { position + 1 }

    mutating func skipBlanks() {
        while let character = current, character == " " || character == "\t" {
            position += 1
        }
    }

    /// `name suffix*`. A nested expression stops at the ")" that closes it and leaves that character unread.
    mutating func expression(nested: Bool) throws(UsageError) -> ActionExpression {
        var result = try producer()
        while true {
            skipBlanks()
            guard let character = current else {
                if nested { throw UsageError("missing ')'", column: column) }
                return result
            }
            if character == ")" {
                if nested { return result }
                throw UsageError("unexpected ')' after the expression", column: column)
            }
            guard character == "." else {
                throw UsageError("expected '.retry(' or '.fallbackTo(' after a name or ')'", column: column)
            }
            result = try suffix(applyingTo: result)
        }
    }

    mutating func producer() throws(UsageError) -> ActionExpression {
        skipBlanks()
        let start = position
        guard let first = current, first.isASCIILetter || first == "_" else {
            throw UsageError("expected a producer name", column: column)
        }
        while let character = current, character.isASCIILetter || character == "_" || character.isASCIIDigit {
            position += 1
        }
        let name = String(characters[start..<position])
        if !uses.contains(where: { $0.name == name }) {
            uses.append(ProducerUse(name: name, column: start + 1))
        }
        return .producer(name)
    }

    mutating func suffix(applyingTo receiver: ActionExpression) throws(UsageError) -> ActionExpression {
        let dotColumn = column
        position += 1
        skipBlanks()
        let wordStart = position
        while let character = current, character.isASCIILetter {
            position += 1
        }
        let word = String(characters[wordStart..<position])
        guard !word.isEmpty else {
            throw UsageError("expected 'retry' or 'fallbackTo' after '.'", column: column)
        }
        guard word == "retry" || word == "fallbackTo" else {
            throw UsageError("unknown method '\(word)'; the notation has retry and fallbackTo", column: wordStart + 1)
        }
        calls += 1
        if calls > ExpressionParser.callLimit {
            throw UsageError(
                "an expression has at most \(ExpressionParser.callLimit) calls of retry and fallbackTo", column: dotColumn)
        }
        skipBlanks()
        guard current == "(" else {
            throw UsageError("expected '(' after '\(word)'", column: column)
        }
        position += 1
        if word == "retry" {
            let count = try count()
            try closeParenthesis()
            return .retry(receiver, count: count)
        }
        let fallback = try expression(nested: true)
        position += 1
        return .fallback(receiver, to: fallback)
    }

    mutating func count() throws(UsageError) -> UInt {
        skipBlanks()
        if let sign = current, sign == "-" || sign == "+" {
            throw UsageError("a count has digits only, it is not negative", column: column)
        }
        let start = position
        while let character = current, character.isASCIIDigit {
            position += 1
        }
        guard position > start else {
            throw UsageError("retry needs a count of digits", column: column)
        }
        guard let count = UInt(String(characters[start..<position])) else {
            throw UsageError("the count is larger than \(UInt.max)", column: start + 1)
        }
        return count
    }

    mutating func closeParenthesis() throws(UsageError) {
        skipBlanks()
        guard let character = current else {
            throw UsageError("missing ')'", column: column)
        }
        guard character == ")" else {
            throw UsageError("expected ')' after the count", column: column)
        }
        position += 1
    }
}

private extension Character {
    var isASCIILetter: Bool { ("a"..."z").contains(self) || ("A"..."Z").contains(self) }
    var isASCIIDigit: Bool { ("0"..."9").contains(self) }
}
