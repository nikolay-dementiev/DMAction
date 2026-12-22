import DevKitContract

/// The help of the tool: for a person on the terminal, and for an agent as the catalog of `--help --json`.
public enum HelpCatalog {
    /// The identity that every document of the tool names.
    public static let tool = ToolIdentity(name: "dmaction", version: ToolVersion.current)

    /// The entry of `run`. It is a Swift command, so it has no interpreter.
    public static let runEntry = CatalogEntry(
        name: "run", summary: "Run an action of DMAction from a terminal and show what the library did", interpreter: nil,
        help: runHelp)

    /// The catalog document of `dmaction --help --json`.
    public static var catalogDocument: String {
        CommandCatalog.document(tool: tool, entries: [runEntry])
    }

    /// The text of `dmaction --help`.
    public static var overview: String {
        """
        dmaction \(ToolVersion.current): runs the library DMAction from a terminal.

        usage: dmaction [--json] [--help] <command> [--json] [--help] [--] [<argument>...]
               dmaction --version [--json]

        commands:
          run   \(runEntry.summary)

        --json prints one JSON document instead of text. dmaction <command> --help describes a command.
        A run ended by a signal prints no document and ends with 128 + n.

        exit status:
        \(exitTable)
        """ + "\n"
    }

    /// The text of `dmaction run --help`.
    public static let runHelp = """
        usage: dmaction run <expression> --producer <name>=<script>... [--async] [--cancel-after <seconds>] \
        [--timeout <seconds>] [--expect <key>=<value>]...

        Builds the action of the expression with the library's own retry and fallbackTo, runs it, and shows what the
        library delivered. Nothing is computed by dmaction: a label, an order or a thread comes from the library.

        expression   a producer name, then .retry(n) and .fallbackTo(expression) applied from left to right, as in
                     RunningActions.md: a.retry(1).fallbackTo(b). At most 256 calls. A name used twice is one producer.
                     n is a number from 0 to 18446744073709551615.
        --producer   binds a name to a script: a comma-separated list of entries, one played per call of that producer,
                     the last repeating. A text cannot hold a comma. The name and the script are split at the first =.
                       ok[:text]         completes with a success on the calling thread, during the call
                       fail[:text]       completes with a failure the same way
                       later[:<seconds>][:ok|:fail][:text]   completes from another thread, after that many seconds
                                         when given (0 up to 3600)
                       twice             completes with a success twice (the library delivers once)
                       hold              never completes: the run stalls
                     A success without a text has the value ok, a failure the error fail.
        --async      runs runAsync instead of call syntax.
        --cancel-after  only with --async: cancels the task of runAsync after that many seconds, from 0 up to 3600 and
                     below --timeout. 0 cancels it before the call, so no producer starts. The run is cancelled when the
                     library throws CancellationError to the caller (a producer that fails with an error of its own is
                     a failure). It is then watched until --timeout, to show what the library does after the
                     cancellation, so a cancelled run lasts until --timeout: a smaller --timeout makes it short.
        --timeout    seconds to wait for a delivery, above 0 and up to 3600, default 2. A run that delivered and returned
                     does not wait. At the deadline the run is stalled, also when producers complete without end.
        --expect     a fact the run must show, key=value. Keys: outcome (success, failure, stalled, cancelled), value,
                     attemptCount (a number, or null for no label), deliveries, deliveredOnCallingThread (true, false),
                     mapperCalls (how often the mapper of runAsync ran; null in call syntax). A fact that the run does
                     not have is null and does not match a value.

        A failed, stalled or cancelled run is a result: it ends 0 when every --expect holds.
        exit status:
        \(exitTable)
        """

    private static let exitTable = """
          0    the run was shown, and every --expect held
          1    an --expect did not hold
          2    usage: a bad expression, script, expectation or option; the error says which. Also 2: the answer
               could not be written to standard output; then there is no document, only a line on standard error
          128+n  ended by signal n
        """
}
