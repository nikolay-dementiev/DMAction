import DMActionCLICore
import XCTest

final class ExpressionParserTests: XCTestCase {
    private func makeSUT() -> ExpressionParser {
        ExpressionParser()
    }

    private func parse(_ text: String, file: StaticString = #filePath, line: UInt = #line) -> ActionExpression? {
        do {
            return try makeSUT().parse(text).expression
        } catch {
            XCTFail("\(text.prefix(40)) did not parse: \(error)", file: file, line: line)
            return nil
        }
    }

    private func assertUsage(
        _ text: String, _ message: String, column: Int, file: StaticString = #filePath, line: UInt = #line
    ) {
        do {
            _ = try makeSUT().parse(text)
            XCTFail("\(text.prefix(40)) should not parse", file: file, line: line)
        } catch {
            XCTAssertEqual(error, UsageError(message, column: column),
                "the error of '\(text.prefix(40))'", file: file, line: line)
        }
    }

    // MARK: - Shapes

    func test_parse_aName_isAProducer() {
        XCTAssertEqual(parse("a"), .producer("a"), "a plain name is a producer")
        XCTAssertEqual(parse("_x1"), .producer("_x1"), "a name may start with an underscore and hold digits")
    }

    func test_parse_whitespaceBetweenTokens_isIgnored() {
        XCTAssertEqual(parse(" a . retry ( 3 ) "), .retry(.producer("a"), count: 3), "blanks between tokens do not count")
    }

    func test_parse_methodsApplyLeftToRight() {
        let first = ActionExpression.producer("a")
        let second = ActionExpression.producer("b")
        XCTAssertEqual(
            parse("a.retry(1).fallbackTo(b)"), .fallback(.retry(first, count: 1), to: second), "retry binds the receiver a")
        XCTAssertEqual(
            parse("a.fallbackTo(b.retry(2))"), .fallback(first, to: .retry(second, count: 2)), "the argument holds its own retry")
        XCTAssertEqual(
            parse("a.fallbackTo(b).retry(1)"), .retry(.fallback(first, to: second), count: 1),
            "retry applies to the whole fallback")
    }

    func test_parse_count_acceptsZeroAndTheLargestUInt() {
        XCTAssertEqual(parse("a.retry(0)"), .retry(.producer("a"), count: 0), "zero is a count")
        XCTAssertEqual(
            parse("a.retry(18446744073709551615)"), .retry(.producer("a"), count: .max), "UInt.max is the largest count")
    }

    func test_parse_uses_listsEveryNameOnceByFirstUse() throws {
        let parsed = try makeSUT().parse("b.fallbackTo(a).retry(1).fallbackTo(b)")
        XCTAssertEqual(
            parsed.uses, [ProducerUse(name: "b", column: 1), ProducerUse(name: "a", column: 14)],
            "a name used twice is listed once, at its first column")
    }

    // MARK: - Errors with their columns

    func test_parse_blank_isEmpty() {
        assertUsage("", "the expression is empty", column: 1)
        assertUsage("   ", "the expression is empty", column: 1)
    }

    func test_parse_notAName_namesTheColumn() {
        assertUsage("1a", "expected a producer name", column: 1)
        assertUsage("a.retry(1).fallbackTo()", "expected a producer name", column: 23)
    }

    func test_parse_afterAName_onlyAMethodMayFollow() {
        assertUsage("a b", "expected '.retry(' or '.fallbackTo(' after a name or ')'", column: 3)
        assertUsage("a.", "expected 'retry' or 'fallbackTo' after '.'", column: 3)
        assertUsage("a.foo(1)", "unknown method 'foo'; the notation has retry and fallbackTo", column: 3)
    }

    func test_parse_parentheses_areChecked() {
        assertUsage("a.retry", "expected '(' after 'retry'", column: 8)
        assertUsage("a.retry(1", "missing ')'", column: 10)
        assertUsage("a.fallbackTo(b", "missing ')'", column: 15)
        assertUsage("a.retry(1x)", "expected ')' after the count", column: 10)
        assertUsage("a)", "unexpected ')' after the expression", column: 2)
        assertUsage("a.retry(1))", "unexpected ')' after the expression", column: 11)
    }

    func test_parse_count_mustBeDigitsInRange() {
        assertUsage("a.retry()", "retry needs a count of digits", column: 9)
        assertUsage("a.retry(-1)", "a count has digits only, it is not negative", column: 9)
        assertUsage("a.retry(+1)", "a count has digits only, it is not negative", column: 9)
        assertUsage("a.retry(18446744073709551616)", "the count is larger than 18446744073709551615", column: 9)
    }

    // MARK: - The limit on the number of calls

    func test_parse_256Calls_isAccepted() {
        XCTAssertNotNil(parse("a" + String(repeating: ".retry(1)", count: 256)), "the limit itself is allowed")
    }

    func test_parse_257Calls_isAUsageErrorAtTheFirstCallOverTheLimit() {
        let message = "an expression has at most 256 calls of retry and fallbackTo"
        assertUsage("a" + String(repeating: ".retry(1)", count: 257), message, column: 2306)
    }

    func test_parse_hugeNesting_endsWithAnErrorAndDoesNotCrash() {
        let message = "an expression has at most 256 calls of retry and fallbackTo"
        assertUsage("a" + String(repeating: ".fallbackTo(a", count: 100_000), message, column: 3330)
    }
}
