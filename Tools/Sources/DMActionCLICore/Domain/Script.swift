/// What a producer does on one call.
public struct ScriptEntry: Equatable, Sendable {
    /// The kinds of entry.
    public enum Kind: Equatable, Sendable {
        /// Completes with a success, on the calling thread, during the call.
        case ok
        /// Completes with a failure, the same way.
        case fail
        /// Completes with a success from another thread.
        case laterOK
        /// Completes with a failure from another thread.
        case laterFail
        /// Completes with a success twice. The library delivers once.
        case twice
        /// Keeps its completion and never calls it.
        case hold
    }

    /// The kind of the entry.
    public let kind: Kind
    /// The text after the first colon, or nil.
    public let text: String?

    /// Creates the entry.
    public init(kind: Kind, text: String?) {
        self.kind = kind
        self.text = text
    }

    /// The entry as the result lists it, without its text.
    public var played: String {
        switch kind {
        case .ok: "ok"
        case .fail: "fail"
        case .laterOK: "later:ok"
        case .laterFail: "later:fail"
        case .twice: "twice"
        case .hold: "hold"
        }
    }

    /// The value of a success: the text, else `ok`.
    public var successValue: String { text ?? "ok" }
    /// The message of a failure: the text, else `fail`.
    public var failureMessage: String { text ?? "fail" }
}

/// The entries of one producer, played one per call. The last entry repeats.
public struct Script: Equatable, Sendable {
    /// The entries, never empty.
    public let entries: [ScriptEntry]

    /// The entry that the call number `call` plays, counted from 1.
    public func entry(forCall call: Int) -> ScriptEntry {
        entries[min(max(call, 1), entries.count) - 1]
    }

    /// Reads a comma-separated list of entries for the producer `producer`.
    public static func parse(_ text: String, producer: String) throws(UsageError) -> Script {
        var entries: [ScriptEntry] = []
        for part in text.split(separator: ",", omittingEmptySubsequences: false) {
            entries.append(try entry(String(part), producer: producer))
        }
        return Script(entries: entries)
    }

    private static func entry(_ text: String, producer: String) throws(UsageError) -> ScriptEntry {
        guard !text.isEmpty else {
            throw UsageError("empty script entry in '\(producer)'")
        }
        let unknown = UsageError("unknown script entry '\(text)' in '\(producer)'; entries are ok fail later twice hold")
        let (word, rest) = split(text)
        switch word {
        case "ok":
            return ScriptEntry(kind: .ok, text: rest)
        case "fail":
            return ScriptEntry(kind: .fail, text: rest)
        case "later":
            guard let kind = laterEntry(rest) else { throw unknown }
            return kind
        case "twice", "hold":
            guard rest == nil else {
                throw UsageError("'\(word)' takes no text in '\(producer)'")
            }
            return ScriptEntry(kind: word == "twice" ? .twice : .hold, text: nil)
        default:
            throw unknown
        }
    }

    /// `later`, `later:ok[:text]` or `later:fail[:text]`, or nil for anything else behind `later`.
    private static func laterEntry(_ rest: String?) -> ScriptEntry? {
        guard let rest else { return ScriptEntry(kind: .laterOK, text: nil) }
        let (mode, text) = split(rest)
        switch mode {
        case "ok": return ScriptEntry(kind: .laterOK, text: text)
        case "fail": return ScriptEntry(kind: .laterFail, text: text)
        default: return nil
        }
    }

    /// The text before the first colon, and the text after it or nil.
    private static func split(_ text: String) -> (String, String?) {
        guard let colon = text.firstIndex(of: ":") else { return (text, nil) }
        return (String(text[..<colon]), String(text[text.index(after: colon)...]))
    }
}
