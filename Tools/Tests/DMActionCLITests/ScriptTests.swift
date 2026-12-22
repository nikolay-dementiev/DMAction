import DMActionCLICore
import XCTest

final class ScriptTests: XCTestCase {
    private func parse(_ text: String, file: StaticString = #filePath, line: UInt = #line) -> Script? {
        do {
            return try Script.parse(text, producer: "a")
        } catch {
            XCTFail("'\(text)' did not parse: \(error)", file: file, line: line)
            return nil
        }
    }

    private func assertUsage(_ text: String, _ message: String, file: StaticString = #filePath, line: UInt = #line) {
        do {
            _ = try Script.parse(text, producer: "a")
            XCTFail("'\(text)' should not parse", file: file, line: line)
        } catch {
            XCTAssertEqual(error, UsageError(message), "the error of '\(text)'", file: file, line: line)
        }
    }

    // MARK: - Entries

    func test_parse_okAndFail_takeAnOptionalText() {
        XCTAssertEqual(parse("ok")?.entries, [ScriptEntry(kind: .ok, text: nil)], "ok alone has no text")
        XCTAssertEqual(parse("ok:cached")?.entries, [ScriptEntry(kind: .ok, text: "cached")], "ok keeps its text")
        XCTAssertEqual(parse("fail:boom")?.entries, [ScriptEntry(kind: .fail, text: "boom")], "fail keeps its text")
        XCTAssertEqual(parse("ok:a:b=c")?.entries, [ScriptEntry(kind: .ok, text: "a:b=c")],
            "the text is everything after the first colon")
    }

    func test_parse_later_defaultsToASuccessAndTakesAnOutcomeAndText() {
        XCTAssertEqual(parse("later")?.entries, [ScriptEntry(kind: .laterOK, text: nil)], "later alone is a later success")
        XCTAssertEqual(parse("later:fail")?.entries, [ScriptEntry(kind: .laterFail, text: nil)], "later:fail is a later failure")
        XCTAssertEqual(
            parse("later:ok:cached")?.entries, [ScriptEntry(kind: .laterOK, text: "cached")], "later:ok keeps its text")
    }

    func test_parse_later_takesAnOptionalPauseBeforeTheOutcome() {
        XCTAssertEqual(
            parse("later:2")?.entries, [ScriptEntry(kind: .laterOK, text: nil, delaySeconds: 2)],
            "a pause alone is a later success")
        XCTAssertEqual(
            parse("later:2:ok")?.entries, [ScriptEntry(kind: .laterOK, text: nil, delaySeconds: 2)], "a pause, then ok")
        XCTAssertEqual(
            parse("later:0.5:fail:boom")?.entries, [ScriptEntry(kind: .laterFail, text: "boom", delaySeconds: 0.5)],
            "a pause, a failure and its text")
        XCTAssertEqual(
            parse("later:0")?.entries, [ScriptEntry(kind: .laterOK, text: nil, delaySeconds: 0)], "0 is a pause of none")
        XCTAssertEqual(
            parse("later:ok:5")?.entries, [ScriptEntry(kind: .laterOK, text: "5")],
            "a number behind the outcome is a text, not a pause")
    }

    func test_parse_laterPause_mustBeInRangeAndBeFollowedByAnOutcome() {
        let range = "later takes seconds from 0 up to 3600 in 'a'"
        for text in ["later:-1", "later:3600.5", "later:nan", "later:inf"] {
            assertUsage(text, range)
        }
        assertUsage("later:2:maybe", "unknown script entry 'later:2:maybe' in 'a'; entries are ok fail later twice hold")
        XCTAssertNotNil(parse("later:3600"), "3600 is the longest pause")
    }

    func test_parse_twiceAndHold_takeNoText() {
        XCTAssertEqual(
            parse("twice,hold")?.entries, [ScriptEntry(kind: .twice, text: nil), ScriptEntry(kind: .hold, text: nil)],
            "twice and hold are plain entries")
    }

    func test_parse_badEntries_areUsageErrors() {
        let unknown = { (entry: String) in "unknown script entry '\(entry)' in 'a'; entries are ok fail later twice hold" }
        assertUsage("fial", unknown("fial"))
        assertUsage("later:maybe", unknown("later:maybe"))
        assertUsage("ok,,fail", "empty script entry in 'a'")
        assertUsage("ok,", "empty script entry in 'a'")
        assertUsage("twice:x", "'twice' takes no text in 'a'")
        assertUsage("hold:x", "'hold' takes no text in 'a'")
    }

    // MARK: - The call that plays an entry

    func test_entry_forCall_playsOneEntryPerCallAndRepeatsTheLast() throws {
        let script = try Script.parse("fail,fail:two,ok", producer: "a")
        XCTAssertEqual(script.entry(forCall: 1), ScriptEntry(kind: .fail, text: nil), "call 1 plays the first entry")
        XCTAssertEqual(script.entry(forCall: 2), ScriptEntry(kind: .fail, text: "two"), "call 2 plays the second entry")
        XCTAssertEqual(script.entry(forCall: 3), ScriptEntry(kind: .ok, text: nil), "call 3 plays the last entry")
        XCTAssertEqual(script.entry(forCall: 4), ScriptEntry(kind: .ok, text: nil),
            "the last entry repeats at the call after it, not the first")
        XCTAssertEqual(script.entry(forCall: 99), ScriptEntry(kind: .ok, text: nil),
            "the last entry repeats for every later call")
    }

    func test_entry_playedAndDefaults_followTheDocumentedNames() {
        XCTAssertEqual(ScriptEntry(kind: .laterOK, text: "x").played, "later:ok", "played has no text, later success")
        XCTAssertEqual(ScriptEntry(kind: .laterFail, text: "x").played, "later:fail", "played has no text, later failure")
        XCTAssertEqual(ScriptEntry(kind: .laterOK, text: nil, delaySeconds: 2).played, "later:ok", "played has no pause")
        XCTAssertEqual(ScriptEntry(kind: .twice, text: nil).successValue, "ok", "a success without a text has the value ok")
        XCTAssertEqual(ScriptEntry(kind: .fail, text: nil).failureMessage, "fail", "a failure without a text has the error fail")
        XCTAssertEqual(ScriptEntry(kind: .ok, text: "cached").successValue, "cached", "a text is the value")
    }
}
