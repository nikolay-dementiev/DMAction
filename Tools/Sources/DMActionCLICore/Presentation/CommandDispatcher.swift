import DevKitContract
import Foundation

/// Where the text of the tool goes.
public protocol OutputSink: Sendable {
    /// Writes to standard output. It returns false when the text did not get there.
    func standardOutput(_ text: String) -> Bool
    /// Writes to standard error.
    func standardError(_ text: String)
}

/// Reads the command line, runs the command and writes the answer. It returns the exit status of the process.
public struct CommandDispatcher: Sendable {
    private let coordinator: RunCoordinator
    private let output: any OutputSink

    /// Creates the dispatcher.
    public init(coordinator: RunCoordinator, output: any OutputSink) {
        self.coordinator = coordinator
        self.output = output
    }

    /// Runs the command line `arguments`, which do not include the name of the program.
    public func run(arguments: [String]) -> Int32 {
        let frame = Frame(arguments)
        if let mistake = frame.mistake {
            return finish(frame, mistake: mistake)
        }
        if frame.version {
            return version(frame)
        }
        guard let command = frame.command else {
            if frame.help {
                return help(frame, text: HelpCatalog.overview, catalog: HelpCatalog.catalogDocument)
            }
            return finish(frame, mistake: UsageError("no command given; dmaction --help lists them"))
        }
        guard command == "run" else {
            return finish(frame, mistake: UsageError("unknown command '\(command)'; the command is run"))
        }
        if frame.help {
            return help(frame, text: HelpCatalog.runHelp + "\n", catalog: nil)
        }
        do {
            return execute(try RunCommand.parse(frame.arguments), frame: frame)
        } catch {
            return finish(frame, mistake: error)
        }
    }

    // MARK: - Commands

    private func execute(_ command: RunCommand, frame: Frame) -> Int32 {
        let result = coordinator.run(command.request)
        let outcomes = command.expectations.map { $0.evaluate(on: result) }
        let exit = outcomes.allSatisfy(\.held) ? ExitContract.success : ExitContract.finding
        let text = ResultRenderer.text(result, expectations: outcomes)
        if frame.json {
            let resultJSON = ResultRenderer.json(result, expectations: outcomes)
            return emit(frame, exit: exit, resultJSON: resultJSON, text: text, error: nil)
        }
        return printed(text, status: exit)
    }

    private func version(_ frame: Frame) -> Int32 {
        if frame.json {
            return emit(
                frame, exit: ExitContract.success, resultJSON: "{\"version\":\"\(ToolVersion.current)\"}", text: "", error: nil)
        }
        return printed("\(ToolVersion.current)\n", status: ExitContract.success)
    }

    private func help(_ frame: Frame, text: String, catalog: String?) -> Int32 {
        guard frame.json else { return printed(text, status: ExitContract.success) }
        if let catalog {
            return printed(catalog + "\n", status: ExitContract.success)
        }
        return emit(frame, exit: ExitContract.success, resultJSON: nil, text: text, error: nil)
    }

    /// A mistake of the call: one document in JSON mode, one line on standard error otherwise. Status 2.
    private func finish(_ frame: Frame, mistake: UsageError) -> Int32 {
        let message = mistake.column.map { "\(mistake.message) (column \($0))" } ?? mistake.message
        if frame.json {
            let error = EnvelopeError(kind: .usage, message: message)
            return emit(frame, exit: ExitContract.failure, resultJSON: nil, text: "", error: error)
        }
        var lines = ["dmaction: \(message)"]
        if let expression = mistake.source, let column = mistake.column {
            lines.append("  \(expression)")
            lines.append("  " + String(repeating: " ", count: max(column - 1, 0)) + "^")
        }
        output.standardError(lines.joined(separator: "\n") + "\n")
        return ExitContract.failure
    }

    /// Writes `text` on standard output. The status of the command stands only when the text got there: a caller that
    /// reads status 0 or 1 takes the answer as delivered, so a lost one ends 2.
    private func printed(_ text: String, status: Int32) -> Int32 {
        output.standardOutput(text) ? status : ExitContract.failure
    }

    private func emit(
        _ frame: Frame, exit: Int32, resultJSON: String?, text: String, error: EnvelopeError?
    ) -> Int32 {
        let envelope = Envelope(
            tool: HelpCatalog.tool, command: frame.command, arguments: frame.arguments,
            status: EnvelopeStatus(exit: exit), exit: exit, resultJSON: resultJSON, text: text, error: error)
        return printed(EnvelopeEncoder.encode(envelope) + "\n", status: exit)
    }
}

// MARK: - The frame of a command line

/// `dmaction [--json] [--help] <command> [--json] [--help] [--] [<argument>...]`, as DMDevKit reads its own. `--version`
/// is read only as the first argument.
private struct Frame {
    var json = false
    var help = false
    var version = false
    var command: String?
    var arguments: [String] = []
    var mistake: UsageError?

    init(_ line: [String]) {
        var rest = line[...]
        if rest.first == "--version" {
            version = true
            rest = rest.dropFirst()
            while let next = rest.first {
                guard next == "--json" else {
                    mistake = UsageError("--version takes only --json")
                    return
                }
                json = true
                rest = rest.dropFirst()
            }
            return
        }
        readOptions(&rest)
        guard let word = rest.first else { return }
        guard !word.hasPrefix("-") else {
            mistake = UsageError("unknown option '\(word)'")
            return
        }
        command = word
        rest = rest.dropFirst()
        readOptions(&rest)
        arguments = Array(rest)
    }

    /// Takes `--json` and `--help` off the front, in any order. `--` ends them and is consumed.
    private mutating func readOptions(_ rest: inout ArraySlice<String>) {
        while let first = rest.first {
            switch first {
            case "--json":
                json = true
            case "--help":
                help = true
            case "--":
                rest = rest.dropFirst()
                return
            default:
                return
            }
            rest = rest.dropFirst()
        }
    }
}
