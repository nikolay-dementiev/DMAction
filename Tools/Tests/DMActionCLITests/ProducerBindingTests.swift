import DMActionCLICore
import XCTest

final class ProducerBindingTests: XCTestCase {
    private func usage(_ body: () throws -> Void) -> UsageError? {
        do {
            try body()
            return nil
        } catch {
            return error as? UsageError
        }
    }

    // MARK: - One argument

    func test_parse_splitsAtTheFirstEquals() throws {
        let binding = try ProducerBinding.parse("a=ok:x=y")
        XCTAssertEqual(binding.name, "a", "the name is before the first equals sign")
        XCTAssertEqual(binding.script.entries, [ScriptEntry(kind: .ok, text: "x=y")], "a text may hold an equals sign")
    }

    func test_parse_badArguments_areUsageErrors() {
        let shape = UsageError("--producer takes <name>=<script>")
        XCTAssertEqual(usage { _ = try ProducerBinding.parse("a") }, shape, "no equals sign")
        XCTAssertEqual(usage { _ = try ProducerBinding.parse("=ok") }, shape, "no name")
        XCTAssertEqual(usage { _ = try ProducerBinding.parse("a=") }, shape, "no script")
        XCTAssertEqual(
            usage { _ = try ProducerBinding.parse("1a=ok") }, UsageError("'1a' is not a producer name"),
                "a name starts with a letter")
    }

    // MARK: - The bindings against an expression

    private func bindings(_ arguments: [String], for expression: String) throws -> ProducerBindings {
        let parsed = try ExpressionParser().parse(expression)
        return try ProducerBindings(bindings: arguments.map { try ProducerBinding.parse($0) }, for: parsed)
    }

    func test_bindings_everyNameBoundOnce_isAccepted() throws {
        let bound = try bindings(["b=ok", "a=fail"], for: "a.fallbackTo(b)")
        XCTAssertEqual(bound.script(for: "a")?.entries, [ScriptEntry(kind: .fail, text: nil)], "a keeps its script")
        XCTAssertEqual(bound.script(for: "b")?.entries, [ScriptEntry(kind: .ok, text: nil)], "b keeps its script")
        XCTAssertNil(bound.script(for: "c"), "an unknown name has no script")
    }

    func test_bindings_aNameUsedTwice_isOneProducer() throws {
        let bound = try bindings(["a=fail,ok"], for: "a.fallbackTo(a)")
        XCTAssertNotNil(bound.script(for: "a"), "one binding serves every use of the name")
    }

    func test_bindings_mistakes_areUsageErrors() {
        XCTAssertEqual(
            usage { _ = try self.bindings(["a=ok"], for: "a.fallbackTo(b)") },
            UsageError("'b' has no --producer binding", column: 14), "an unbound name is reported at its first use")
        XCTAssertEqual(
            usage { _ = try self.bindings(["a=ok", "a=fail"], for: "a") },
            UsageError("'a' is bound twice"), "a name bound twice")
        XCTAssertEqual(
            usage { _ = try self.bindings(["a=ok", "c=ok"], for: "a") },
            UsageError("--producer 'c' is not used by the expression"), "a binding that nothing uses")
    }
}
