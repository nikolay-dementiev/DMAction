import Foundation

/// Writes a run for a person and for an agent: the text that goes on standard output, and the object that `result` of the
/// envelope holds.
public enum ResultRenderer {
    // MARK: - Text

    /// The facts of a run in sentences, and the calls, and what each `--expect` found. It ends with a newline.
    public static func text(_ result: RunResult, expectations: [ExpectationOutcome]) -> String {
        var lines = [summary(of: result)]
        if !result.calls.isEmpty {
            let listed = result.calls.map(describe).joined(separator: ", ")
            if result.callsTotal > result.calls.count {
                lines.append("calls: the first \(result.calls.count) of \(result.callsTotal): \(listed)")
            } else {
                lines.append("calls: \(listed)")
            }
        }
        for outcome in expectations {
            let name = outcome.key.rawValue
            if outcome.held {
                lines.append("expect \(name)=\(plain(outcome.expected)): held")
            } else {
                lines.append("expect \(name): expected \(plain(outcome.expected)), actual \(plain(outcome.actual))")
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private static func summary(of result: RunResult) -> String {
        guard result.outcome != .stalled else {
            return "stalled: nothing was delivered"
        }
        guard result.outcome != .cancelled else {
            return cancelledSummary(of: result)
        }
        var parts: [String] = []
        if result.outcome == .success {
            parts.append("success \(quoted(result.value ?? ""))")
            parts.append(result.attemptCount.map { "attempt label \($0)" } ?? "no attempt label")
        } else {
            parts.append("failure \(quoted(result.error ?? ""))")
            parts.append("no attempt label")
        }
        parts.append(result.deliveries == 1 ? "delivered once" : "delivered \(result.deliveries) times")
        if let onCallingThread = result.deliveredOnCallingThread {
            parts.append(onCallingThread ? "on the calling thread" : "on another thread")
        }
        return parts.joined(separator: ", ")
    }

    /// Names the time of the cancellation and the time the run was observed until. That no producer was called is said
    /// only when the record shows it.
    private static func cancelledSummary(of result: RunResult) -> String {
        let after = result.cancelAfterSeconds ?? 0
        var parts = [after == 0 ? "cancelled before the call" : "cancelled after \(seconds(after)) s"]
        parts.append(result.deliveries == 1 ? "delivered once" : "delivered \(result.deliveries) times")
        if after == 0, result.callsTotal == 0 {
            parts.append("no producer was called")
        }
        parts.append("observed until the deadline (\(seconds(result.timeoutSeconds)) s)")
        return parts.joined(separator: ", ")
    }

    /// A whole number without a fraction, as the person typed it, else the shortest text of the number.
    private static func seconds(_ value: Double) -> String {
        value == value.rounded() && abs(value) < 1e9 ? "\(Int(value))" : "\(value)"
    }

    private static func describe(_ call: CallRecord) -> String {
        var text = "\(call.producer)#\(call.call) \(call.played)"
        if call.played != "hold", call.completions != 1 {
            text += " (completed \(call.completions) times)"
        }
        return text
    }

    private static func quoted(_ text: String) -> String {
        "\"\(text)\""
    }

    private static func plain(_ value: ExpectationValue) -> String {
        switch value {
        case .text(let text): text
        case .number(let number): "\(number)"
        case .flag(let flag): flag ? "true" : "false"
        case .null: "null"
        }
    }

    // MARK: - JSON

    /// The object for the `result` of the envelope, on one line.
    public static func json(_ result: RunResult, expectations: [ExpectationOutcome]) -> String {
        let calls = result.calls.map { call in
            "{\"producer\":\(string(call.producer)),\"call\":\(call.call),\"played\":\(string(call.played))," +
                "\"completions\":\(call.completions)}"
        }
        let checks = expectations.map { outcome in
            "{\"key\":\(string(outcome.key.rawValue)),\"expected\":\(json(outcome.expected))," +
                "\"actual\":\(json(outcome.actual)),\"held\":\(outcome.held)}"
        }
        let fields = [
            "\"mode\":\(string(result.mode.rawValue))",
            "\"outcome\":\(string(result.outcome.rawValue))",
            "\"value\":\(result.value.map(string) ?? "null")",
            "\"error\":\(result.error.map(string) ?? "null")",
            "\"attemptCount\":\(result.attemptCount.map { "\($0)" } ?? "null")",
            "\"deliveries\":\(result.deliveries)",
            "\"deliveredOnCallingThread\":\(result.deliveredOnCallingThread.map { "\($0)" } ?? "null")",
            "\"mapperCalls\":\(result.mapperCalls.map { "\($0)" } ?? "null")",
            "\"calls\":[\(calls.joined(separator: ","))]",
            "\"callsTotal\":\(result.callsTotal)",
            "\"expectations\":[\(checks.joined(separator: ","))]"
        ]
        return "{\(fields.joined(separator: ","))}"
    }

    private static func json(_ value: ExpectationValue) -> String {
        switch value {
        case .text(let text): string(text)
        case .number(let number): "\(number)"
        case .flag(let flag): flag ? "true" : "false"
        case .null: "null"
        }
    }

    /// A JSON string literal, escaped by Foundation. A slash stays as it is.
    private static func string(_ value: String) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: [value], options: [.withoutEscapingSlashes]),
            let array = String(data: data, encoding: .utf8)
        else {
            // A Swift String is always valid Unicode, so this is not reachable. The document stays valid JSON.
            return "\"\""
        }
        return String(array.dropFirst().dropLast())
    }
}
