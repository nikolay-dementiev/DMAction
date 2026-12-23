# Command line reference

The commands that this repository runs besides `devkit`. For `devkit`, see the
[command reference on DMDevKit's main branch](https://github.com/nikolay-dementiev/DMDevKit/blob/main/Documentation/CLI.md).

## dmaction

`dmaction` runs the library DMAction from a terminal, at the commit that is checked out. It is built from `Tools/`, a
package apart from the library: it is not a product of the package and adds nothing to what a consumer resolves. Run it
with `Scripts/dmaction.sh`, or `swift run --quiet --package-path Tools dmaction`.

```text
dmaction [--json] [--help] <command> [--json] [--help] [--] [<argument>...]
dmaction --version [--json]
```

`--json` and `--help` are read before the command and at the start of its arguments, in any order; `--` ends them and is
consumed. `--version` is read only as the first argument. With `--json`, standard output holds one JSON document on one
line, on every path that read `--json`, usage errors included (put `--json` before the expression, as in the grammar
above): the envelope of schema 2 of DMDevKit, with `tool` `{"name": "dmaction", "version": ...}`. `version` is the
release of the tool, not of the library. `dmaction --help --json` prints the catalog.

A run ended by a signal prints no document and ends with 128 + n, the status that the shell gives the caller.

### dmaction run

```text
dmaction run <expression> --producer <name>=<script>... [--async] [--cancel-after <seconds>] [--timeout <seconds>] [--expect <key>=<value>]...
```

Builds the action of the expression with the library's own `retry(_:)` and `fallbackTo(_:)`, runs it, and shows what the
library delivered. The tool computes no label, no order and no thread: they come from the library.

**Expression.** A producer name, then `.retry(n)` and `.fallbackTo(expression)` applied from left to right, the notation of
the table of attempt labels in `RunningActions.md`. `n` is a number from 0 to 18446744073709551615. At most 256 calls of
`retry` and `fallbackTo` in all. A name used twice is one producer with one script and one call count. A mistake ends 2
with the column of the first one.

**Script.** `--producer <name>=<script>` binds a name to a comma-separated list of entries, one played per call of that
producer, the last repeating. The name and the script are split at the first `=`. A text cannot hold a comma.

| Entry | The producer |
|---|---|
| `ok` or `ok:<text>` | completes with a success on the calling thread, during the call |
| `fail` or `fail:<text>` | completes with a failure the same way |
| `later`, `later:ok`, `later:fail`, each with an optional `:<text>` | completes from another thread |
| `later:<seconds>`, `later:<seconds>:ok`, `later:<seconds>:fail`, each with an optional `:<text>` | the same, after a pause of that many seconds, from 0 up to 3600. A number right after `later:` is a pause; behind `ok` or `fail` it is a text |
| `twice` | completes with a success twice; the library delivers once |
| `hold` | never completes; the run stalls |

A success without a text has the value `ok`, a failure the error `fail`.

**Options.**

| Option | Meaning |
|---|---|
| `--async` | runs `runAsync` instead of call syntax |
| `--cancel-after <seconds>` | only with `--async`: cancels the task of `runAsync` after that long. From 0 up to 3600 and below `--timeout`, or status 2. `0` cancels it before the call, so no producer starts. The run is `cancelled` when the library throws `CancellationError` to the caller; a producer that fails with an error of its own is a `failure`. A cancelled run is then watched until `--timeout`, to show what the library does after the cancellation, so it lasts as long as `--timeout`; a smaller `--timeout` makes it short |
| `--timeout <seconds>` | how long to wait for a delivery: above 0 and up to 3600, default 2. A run that delivered and returned does not wait. At the deadline the run is `stalled`, also when producers complete without end |
| `--expect <key>=<value>` | a fact that the run must show; repeat for more |

**Expectations.** The keys are `outcome` (`success`, `failure`, `stalled` or `cancelled`), `value`, `attemptCount` (a number, or `null` for no
label), `deliveries`, `deliveredOnCallingThread` (`true` or `false`) and `mapperCalls` (a number, or `null` in call syntax, which has no mapper). A fact that the run does not have, such as the thread
of an async run or the value of a stalled run, is `null` and does not match a value. A failure has no label, so its
`attemptCount` is `null`.

**Result.** With `--json` the `result` of the envelope holds `mode`, `outcome`, `value`, `error`, `attemptCount`, `deliveries`,
`deliveredOnCallingThread`, `mapperCalls`, `calls` (the first 1000 calls: `producer`, `call`, `played`, `completions`), `callsTotal` and
`expectations` (`key`, `expected`, `actual`, `held`). `deliveries` counts the calls of the consumer's
completion up to the moment the first delivery has arrived and the call that started the run has returned (a later
one is not counted). A producer that completes twice does so inside its call, and the library delivers after that
call has returned, so the run shows `completions` 2 and `deliveries` 1. `deliveredOnCallingThread` is `null` in
async mode. `mapperCalls` counts the calls of the mapper that the tool gives `runAsync`: 1 for a run that mapped its
result, also when the producer completed twice. On a `cancelled` run `deliveries` 1 is the `CancellationError` that
reached the caller. A completion after the cancellation raises `completions` and, once, `mapperCalls`, never
`deliveries`: the library maps a late result and drops it.

**Cancelling.** `--cancel-after` shows the rules of "Running from async code" in `RunningActions.md` that no other run
can show. With `a=hold` the run ends `cancelled`, not `stalled`: the cancellation stops the wait. With `0` no producer
starts. A producer that takes time shows that the cancellation stops nothing else: the retry after the pause still
calls the producer, and the late result is mapped once.

```sh
dmaction run 'a.retry(1)' --producer a=later:1:fail,ok --async --cancel-after 0.2 --timeout 2 --expect mapperCalls=1
```

```text
cancelled after 0.2 s, delivered once, observed until the deadline (2 s)
calls: a#1 later:fail, a#2 ok
expect mapperCalls=1: held
```

The run is watched until `--timeout`, not until the cancellation, so that the second call and the late result are
seen; a cancelled run therefore lasts as long as `--timeout`. The text for `0` says that no producer was called only when
the record shows it.

**Exit status.**

| Status | Meaning |
|---|---|
| 0 | the run was shown and every `--expect` held; a failed, stalled or cancelled run is a result |
| 1 | an `--expect` did not hold; each is named with the expected and the actual value |
| 2 | usage: a bad expression, script, expectation or option; the envelope has `status` `usage`. Also 2: the answer could not be written to standard output; then there is no document, only a line on standard error |
| 128+n | ended by signal n |
