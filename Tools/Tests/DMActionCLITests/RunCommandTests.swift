import DMActionCLICore
import XCTest

final class RunCommandTests: XCTestCase {
    private func parse(_ arguments: [String]) throws -> RunCommand {
        try RunCommand.parse(arguments)
    }

    private func usage(_ arguments: [String]) -> UsageError? {
        do {
            _ = try RunCommand.parse(arguments)
            return nil
        } catch {
            return error
        }
    }

    func test_parse_everyOption_isRead() throws {
        let command = try parse([
            "a.retry(1).fallbackTo(b)", "--producer", "a=fail", "--producer", "b=ok:cached", "--async", "--timeout", "0.5",
            "--expect", "outcome=success", "--expect", "attemptCount=2"
        ])
        XCTAssertEqual(command.expressionText, "a.retry(1).fallbackTo(b)", "the expression as typed")
        XCTAssertEqual(command.mode, .async, "--async selects runAsync")
        XCTAssertEqual(command.timeoutSeconds, 0.5, "the timeout in seconds")
        XCTAssertEqual(command.expectations.map(\.key), [.outcome, .attemptCount], "the expectations in order")
        XCTAssertEqual(command.request.mode, .async, "the request carries the mode")
    }

    func test_parse_defaults_areCallModeAndTwoSeconds() throws {
        let command = try parse(["a", "--producer", "a=ok"])
        XCTAssertEqual(command.mode, .call, "call syntax by default")
        XCTAssertEqual(command.timeoutSeconds, 2, "two seconds by default")
        XCTAssertTrue(command.expectations.isEmpty, "no expectation by default")
    }

    func test_parse_optionsMayComeBeforeTheExpression() throws {
        XCTAssertEqual(try parse(["--producer", "a=ok", "a"]).expressionText, "a",
            "the order of options and the expression is free")
    }

    func test_parse_mistakes_areUsageErrors() {
        XCTAssertEqual(usage([]), UsageError("run needs an expression"), "no expression")
        XCTAssertEqual(usage(["a", "b"]), UsageError("run takes one expression"), "a second expression")
        XCTAssertEqual(usage(["a", "--colour"]), UsageError("unknown option '--colour'"), "an unknown option")
        XCTAssertEqual(usage(["a", "--producer"]), UsageError("--producer needs a value"), "a missing value")
        XCTAssertEqual(usage(["a", "--help"]), UsageError("unknown option '--help'"),
            "--help is read only before the first argument")
    }

    func test_parse_timeout_mustBeInRange() {
        let message = UsageError("--timeout takes seconds above 0 and up to 3600")
        for text in ["0", "-1", "x", "3600.5", "nan", "inf"] {
            XCTAssertEqual(usage(["a", "--producer", "a=ok", "--timeout", text]), message, "--timeout \(text)")
        }
        XCTAssertNil(usage(["a", "--producer", "a=ok", "--timeout", "3600"]), "3600 is the largest timeout")
    }

    func test_parse_theExpressionIsCheckedBeforeTheBindings() {
        XCTAssertEqual(
            usage(["a.", "--producer", "a=ok"]), UsageError("expected 'retry' or 'fallbackTo' after '.'", column: 3),
            "a mistake of the expression is reported first, with its column")
        XCTAssertEqual(usage(["a"]), UsageError("'a' has no --producer binding", column: 1), "then the bindings")
    }

    // MARK: - --cancel-after

    func test_parse_cancelAfter_isReadInSecondsAndCarriedByTheRequest() throws {
        let command = try parse(["a", "--producer", "a=hold", "--async", "--cancel-after", "0.5"])
        XCTAssertEqual(command.cancelAfterSeconds, 0.5, "the seconds as typed")
        XCTAssertEqual(command.request.cancelAfterSeconds, 0.5, "the request carries them")
        XCTAssertNil(try parse(["a", "--producer", "a=ok", "--async"]).cancelAfterSeconds, "no cancellation by default")
    }

    func test_parse_cancelAfter_zeroIsAllowed() throws {
        let command = try parse(["a", "--producer", "a=ok", "--async", "--cancel-after", "0"])
        XCTAssertEqual(command.cancelAfterSeconds, 0, "0 cancels the task before the call")
    }

    func test_parse_cancelAfter_mustBeANumberInRange() {
        let message = UsageError("--cancel-after takes seconds from 0 up to 3600")
        for text in ["-1", "x", "3600.5", "nan", "inf", ""] {
            XCTAssertEqual(
                usage(["a", "--producer", "a=ok", "--async", "--timeout", "3600", "--cancel-after", text]), message,
                "--cancel-after '\(text)'")
        }
        XCTAssertEqual(usage(["a", "--async", "--cancel-after"]), UsageError("--cancel-after needs a value"), "no value")
    }

    func test_parse_cancelAfter_withoutAsync_isAUsageErrorThatNamesAsync() {
        XCTAssertEqual(
            usage(["a", "--producer", "a=ok", "--cancel-after", "0.5"]),
            UsageError("--cancel-after works only with --async"), "call syntax has no task to cancel")
        XCTAssertNil(usage(["a", "--producer", "a=ok", "--cancel-after", "0.5", "--async"]), "the order of options is free")
    }

    func test_parse_cancelAfter_mustBeBelowTheTimeout() {
        let message = UsageError("--cancel-after must be below --timeout, or the run ends before the cancellation")
        XCTAssertEqual(
            usage(["a", "--producer", "a=ok", "--async", "--timeout", "1", "--cancel-after", "1"]), message,
            "equal to the timeout")
        XCTAssertEqual(
            usage(["a", "--producer", "a=ok", "--async", "--cancel-after", "2"]), message, "equal to the default timeout")
        XCTAssertNil(
            usage(["a", "--producer", "a=ok", "--async", "--timeout", "1", "--cancel-after", "0.999"]),
            "just below the timeout")
    }
}
