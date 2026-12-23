# DMAction

Compose completion-based actions with retries and fallbacks, and get one result back.

[![CI](https://github.com/nikolay-dementiev/DMAction/actions/workflows/ci.yml/badge.svg)](https://github.com/nikolay-dementiev/DMAction/actions/workflows/ci.yml)
[![Swift 6.2+](https://img.shields.io/badge/Swift-6.2%2B-orange?style=flat-square)](#requirements)
[![Platforms](https://img.shields.io/badge/Platforms-iOS_18%2B_%7C_watchOS_10%2B_%7C_macOS_13%2B-yellowgreen?style=flat-square)](#requirements)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue?style=flat-square)](LICENSE)
[![FOSSA Status](https://app.fossa.com/api/projects/git%2Bgithub.com%2Fnikolay-dementiev%2FDMAction.svg?type=shield)](https://app.fossa.com/projects/git%2Bgithub.com%2Fnikolay-dementiev%2FDMAction?ref=badge_shield)
[![Commit activity](https://img.shields.io/github/commit-activity/y/nikolay-dementiev/DMAction)](https://github.com/nikolay-dementiev/DMAction/graphs/commit-activity)
[![Last commit](https://img.shields.io/github/last-commit/nikolay-dementiev/DMAction)](https://github.com/nikolay-dementiev/DMAction/commits/main/)
[![DeepSource](https://app.deepsource.com/gh/nikolay-dementiev/DMAction.svg/?label=active+issues&show_trend=true)](https://app.deepsource.com/gh/nikolay-dementiev/DMAction/)
[![Codecov](https://codecov.io/gh/nikolay-dementiev/DMAction/branch/main/graph/badge.svg)](https://codecov.io/gh/nikolay-dementiev/DMAction)

<p align="center">
  <img src="./Documentation/DMAction-main.svg?raw=true" alt="DMAction: compose actions, retry and fall back, with one result per run. Three panels: Action with a play button, Retry with a circular arrow, and Fallback with a bent arrow." style="max-height: 400px; aspect-ratio: 1536/1024; object-fit: scale-down;">
</p>

- [What it is](#what-it-is)
- [Requirements](#requirements)
- [Installation](#installation)
- [Quick start](#quick-start)
- [Usage](#usage)
- [Behaviour your app must know](#behaviour-your-app-must-know)
- [Example app and tests](#example-app-and-tests)
- [Command line](#command-line)
- [Versions and migration](#versions-and-migration)
- [The family](#the-family)
- [Contributing, security, licence](#contributing-security-licence)

## What it is

An action wraps a producer: a closure that receives a completion and calls it once with a
`Result`. `retry(_:)` and `fallbackTo(_:)` combine actions into new actions without running
anything. Running an action calls its producers in order until one succeeds and delivers one
result. A success carries an attempt label: the action's `currentAttempt`, 0 unless it was set,
plus how many attempts of that run failed before the success.

Use it when work reports its result through a completion handler, from an SDK, a network client
or your own code, and a failure should be tried again or replaced by another source.

It is not a fit when:

- your code is `async` and the work already has an `async` form: a loop around `try await` says
  the same with less. `runAsync` waits for one action from `async` code; it does not make the
  producer `async`;
- a retry must wait, back off or look at the error first: DMAction retries right away, after any
  error;
- the work has to be cancelled: an action has no cancellation. Cancelling the task of `runAsync`
  ends the wait with `CancellationError`, and the producer keeps working.

## Requirements

- Swift 6.2 or later, which is Xcode 26 or later.
- iOS 18 or later, watchOS 10 or later, or macOS 13 or later.

What each platform is verified with:

| Platform | How |
|---|---|
| iOS 26.5 (Xcode 26.6) | the tests run on a simulator in CI, for the library and the example app |
| iOS 18.6 (Xcode 26.3) | the library's tests run on a simulator in CI |
| iOS 18.0 | declared, not run: the oldest iOS runtime the tests run on is 18.6 |
| macOS, the host | the tests run in CI on macOS 26 under the Thread Sanitizer |
| macOS 13 | declared, not run: the oldest macOS the tests run on is 26 |
| watchOS 26.5 (Xcode 26.6) | the library's tests run on a simulator in CI, and CI builds the library for the watchOS device SDK |
| watchOS 10 | declared, not run: the oldest watchOS runtime the tests run on is 26.5 |

## Installation

### Swift Package Manager

Add the package and the product to your `Package.swift`:

```swift
// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "MyApp",
    platforms: [.iOS(.v18), .macOS(.v13)],
    dependencies: [
        .package(url: "https://github.com/nikolay-dementiev/DMAction.git", from: "2.1.0"),
    ],
    targets: [
        .target(
            name: "MyApp",
            dependencies: [.product(name: "DMAction", package: "DMAction")]
        ),
    ]
)
```

In Xcode, choose File > Add Package Dependencies and enter
`https://github.com/nikolay-dementiev/DMAction.git`.

### CocoaPods

```ruby
pod 'DMAction', '1.1.0'
```

Version 1.1.0 is the last release published to the CocoaPods trunk. Later releases come through
Swift Package Manager only.

## Quick start

```swift
import DMAction
import Foundation

var calls = 0
let fresh = DMButtonAction { completion in
    calls += 1
    if calls < 3 {
        completion(.failure(URLError(.timedOut)))
    } else {
        completion(.success("Fresh quote"))
    }
}
let cached = DMButtonAction { completion in
    completion(.success("Cached quote"))
}

let quote = fresh.retry(2).fallbackTo(cached)
quote { result in
    switch result.unwrapValue() {
    case .success(let text):
        print(text, "after", result.attemptCount ?? 0, "failed attempts")
    case .failure(let error):
        print("Failed:", error)
    }
}
// Prints "Fresh quote after 2 failed attempts"
```

The fetch is tried up to three times. Had the third attempt failed too, the cached quote would
have been delivered, labelled 3.

## Usage

### Results and attempt labels

A run delivers a `DMAction.ResultType`, a `Result<any Copyable, any Error>`. A success comes
wrapped in a `DMActionResultValue`: `unwrapValue()` gives the payload a producer delivered, and
`attemptCount` gives the label. Read the label on the result as it was delivered: the result of
`unwrapValue()` has none. A failure is the error of the last attempt, the same instance, without a
label.

The label is the action's `currentAttempt` plus the attempts of the run that failed before the
success. The table is for actions whose `currentAttempt` is 0, as it is for every `DMButtonAction`;
`DMActionWithFallback(currentAttempt:_:_:)` and your own conformer can start from another value.

| Action | Success at | Label |
|---|---|---|
| `a` | its first call | 0 |
| `a.retry(n)` | call 1, 2, 3, ... n + 1 | 0, 1, 2, ... n |
| `a.fallbackTo(b)` | `a`, `b` | 0, 1 |
| `a.retry(1).fallbackTo(b)` | `a`, `a`, `b` | 0, 1, 2 |
| `a.fallbackTo(b).retry(1)` | `a`, `b`, `a`, `b` | 0, 1, 2, 3 |

`retry(n)` runs the action again up to n more times, right after each failure, whatever the
error. `retry(0)` returns the action itself. Any count of retries, `UInt.max` included, costs the
same to build. A chain of n actions built one `fallbackTo(_:)` at a time copies its steps each
time, which adds up to O(n²) copies.

### Running without a result

`simpleAction()` runs an action and drops its result, a failure included. An action made from a
closure without a completion cannot fail:

```swift
import DMAction

let tap = DMButtonAction {
    print("Tapped")
}
tap.simpleAction()
```

### From `async` code

`runAsync(mapSuccess:)` runs an action as the library runs it for call syntax, waits for the
result and returns it mapped, with the attempt label. A failure is thrown as it is.

```swift
import DMAction

let greeting = DMButtonAction { completion in
    completion(.success("Hello"))
}
let outcome = try await greeting.retry(2).runAsync { payload in "\(payload), world" }
print(outcome.value, outcome.attemptCount) // Hello, world 0
```

The mapper turns the payload into a `Sendable` value. It runs on the thread where the result
arrives, before the caller resumes, so keep it quick and free of state. Cancelling the task ends
the wait with `CancellationError` and nothing else: the producer, a request it started, and the
retries of the run go on. If the cancellation arrives while the mapper runs, it wins and the
mapped value is dropped; a result that arrives after the wait ended is mapped once and dropped.
The first producer runs on the calling thread, and an action owned by an actor stays usable after
the `await`. Running Actions, in the DocC catalog, has the whole contract.

### UIKit

```swift
import DMAction
import Foundation
import UIKit

final class QuoteViewController: UIViewController {
    private let label = UILabel()

    override func viewDidLoad() {
        super.viewDidLoad()
        let button = UIButton(type: .system, primaryAction: UIAction(title: "Load") { [weak self] _ in
            self?.load()
        })
        let stack = UIStackView(arrangedSubviews: [label, button])
        stack.axis = .vertical
        stack.frame = view.bounds
        view.addSubview(stack)
    }

    private func load() {
        let fresh = DMButtonAction { completion in
            completion(.failure(URLError(.timedOut)))
        }
        let cached = DMButtonAction { completion in
            completion(.success("Kept from the last visit"))
        }
        fresh.retry(2).fallbackTo(cached).action { [weak self] result in
            switch result.unwrapValue() {
            case .success(let quote):
                self?.label.text = "\(quote)"
            case .failure(let error):
                self?.label.text = error.localizedDescription
            }
        }
    }
}
```

### SwiftUI

```swift
import DMAction
import Foundation
import SwiftUI

@MainActor
@Observable
final class QuoteModel {
    private(set) var text = "Nothing loaded yet"

    func load() {
        let fresh = DMButtonAction { completion in
            completion(.failure(URLError(.timedOut)))
        }
        let cached = DMButtonAction { completion in
            completion(.success("Kept from the last visit"))
        }
        fresh.retry(2).fallbackTo(cached).action { [weak self] result in
            switch result.unwrapValue() {
            case .success(let quote):
                self?.text = "\(quote)"
            case .failure(let error):
                self?.text = error.localizedDescription
            }
        }
    }
}

struct QuoteView: View {
    @State private var model = QuoteModel()

    var body: some View {
        VStack {
            Text(model.text)
            Button("Load") {
                model.load()
            }
        }
    }
}
```

The producers in these two examples complete on the main thread. A producer that completes on
another thread has the result delivered there: hand it to the main thread before you touch the
interface.

## Behaviour your app must know

- **One result per run.** The first completion of an attempt moves the run on; a later one is
  ignored and written to the unified log at fault level (subsystem `DMAction`). The completion you
  pass is called at most once by `DMButtonAction` and `DMActionWithFallback`, however you run them,
  by call syntax on any action, and by an action built with `fallbackTo(_:)` or with `retry(_:)`
  and a positive count. Your own conformer's `action` and `simpleAction` are its own closures,
  also after `retry(0)`, which returns the conformer itself: nothing guards them.
- **No answer, no result.** A producer that never calls its completion stalls its run. Nothing
  times out.
- **Signposts.** Each of those runs records its attempts, retries and fallbacks as signposts,
  subsystem `DMAction`, category `ActionRun`, which Instruments shows on a timeline. They hold
  numbers and constant names only, never a value of your app.
- **Order.** The first producer runs on your thread before the call returns. When a producer calls
  its completion on that thread before it returns, the next attempt starts after the producer has
  returned, and if every producer works that way, the result arrives on your thread before the call
  that started the run returns. A producer that calls its completion on its own thread must not
  then wait for something your completion does: it would wait forever.
- **Threads.** The result arrives on the thread of the last completion. An action and its result
  are not `Sendable`: use an action inside one isolation domain, such as the main actor. What
  `runAsync` hands back, a `DMActionOutcome`, is `Sendable`.
- **Stack.** A run needs no stack per attempt, unless a producer blocks its thread until a
  completion it handed to another thread has returned: then every such attempt takes one level.
- **A compiler crash.** Swift 6.3 crashes when call syntax is applied directly to the value that
  `retry(_:)` returns, as in `action.retry(1)(completion: handle)`. Store the action in a constant
  first, or call `action.retry(1).action(handle)`.

The full contract, with what a producer must do, what the library enforces and what it cannot
promise, is the article Running Actions in the documentation catalog
(`Sources/DMAction/DMAction.docc`). Build it in Xcode with Product > Build Documentation.

<p align="center">
  <img src="Documentation/Retry-Mechanism.svg" alt="Diagram: an action that fails is run again, up to the retry count, before its result is delivered" height="300">
  <img src="Documentation/Fallback-Behavior.svg" alt="Diagram: when the primary action fails, the fallback action runs and its result is delivered" height="300">
</p>

## Example app and tests

`Examples/DMActionExample` is an app that loads a quote with two retries and a cached fallback,
and shows the outcome with its attempt label. Open
`Examples/DMActionExample/DMActionExample.xcodeproj` and run the `DMActionExample` scheme. Its
tests cover the view model, a UIKit button that runs an action, and the screen through a UI test
with the accessibility audit.

The library's tests run on iOS simulators and on the host, with the Thread Sanitizer, and their
line coverage is a gate in CI. CI also checks that the public interface matches its baseline, that
a consumer of the package builds, that the documentation builds without a warning, and that every
Swift example, in this README, the documentation catalog and the doc comments, compiles as
written. `CONTRIBUTING.md` lists the commands.

## Command line

<!-- cli:begin -->
One copy-paste example for each command that a script in `Scripts/` forwards to, from the
repository root, at the DMDevKit release that `Tools/Package.resolved` pins. Usage, options, output
and exit statuses are in the
[command reference on DMDevKit's main branch](https://github.com/nikolay-dementiev/DMDevKit/blob/main/Documentation/CLI.md).
`devkit <command> --help` prints the usage of a command, and `devkit --json <command> ...` prints its result as one JSON document; the reference describes both.

The examples of `export-coverage` and `count-tests` read the result bundle that this command writes,
and the example of `check-warnings` reads its log, which must come from a clean build: a log in
which nothing was compiled proves nothing. It stops when the bundle already exists.

```sh
mkdir -p .build && xcodebuild test -scheme DMAction -destination 'platform=iOS Simulator,name=iPhone 17,OS=26.5' -enableCodeCoverage YES -resultBundlePath .build/DMAction.xcresult 2>&1 | tee .build/DMAction.log
```

<details>
<summary><code>devkit lint</code>: lints the repository with the pinned SwiftLint</summary>

```sh
swift run --package-path Tools devkit lint
```

</details>

<details>
<summary><code>devkit check-lint-contract</code>: proves that the lint rules fire where expected</summary>

```sh
swift run --package-path Tools devkit check-lint-contract
```

</details>

<details>
<summary><code>devkit check-lint-tool</code>: proves that the lint tool is fetched safely</summary>

```sh
swift run --package-path Tools devkit check-lint-tool
```

</details>

<details>
<summary><code>devkit prepare-simulator</code>: boots a simulator and prints its UDID</summary>

```sh
swift run --package-path Tools devkit prepare-simulator "iPhone 17" 26.5
```

</details>

<details>
<summary><code>devkit check-api</code>: compares the public interface with the baseline</summary>

```sh
swift run --package-path Tools devkit check-api
```

</details>

<details>
<summary><code>devkit check-release</code>: checks a version against the changelog and the interface</summary>

```sh
swift run --package-path Tools devkit check-release 2.1.0
```

</details>

<details>
<summary><code>devkit export-coverage</code>: exports the line coverage of a result bundle to LCOV</summary>

```sh
swift run --package-path Tools devkit export-coverage .build/DMAction.xcresult DMAction .build/coverage.lcov
```

</details>

<details>
<summary><code>devkit count-tests</code>: checks that every test ran and passed in a result bundle</summary>

```sh
swift run --package-path Tools devkit count-tests .build/DMAction.xcresult 'Tests/DMActionTests/*.swift'
```

</details>

<details>
<summary><code>devkit check-wrappers</code>: checks that the wrapper scripts forward to devkit</summary>

```sh
swift run --package-path Tools devkit check-wrappers
```

</details>

<details>
<summary><code>devkit check-warnings</code>: fails when a build log holds a warning in a file of the repository</summary>

```sh
swift run --package-path Tools devkit check-warnings .build/DMAction.log
```

</details>

<details>
<summary><code>dmaction run</code>: runs an action of the library from a terminal and shows what the library did</summary>

The command runs the library at the commit that is checked out, not a release. Its reference is
[Documentation/CLI.md](Documentation/CLI.md).

<!-- cli:run -->
```sh
swift run --quiet --package-path Tools dmaction run 'a.retry(1).fallbackTo(b)' --producer a=fail --producer b=ok:cached
swift run --quiet --package-path Tools dmaction --json run 'a.retry(1).fallbackTo(b)' --producer a=fail --producer b=ok:cached
```

```json
{
  "schema": 2,
  "tool": {
    "name": "dmaction",
    "version": "0.2.0"
  },
  "command": "run",
  "arguments": [
    "a.retry(1).fallbackTo(b)",
    "--producer",
    "a=fail",
    "--producer",
    "b=ok:cached"
  ],
  "status": "ok",
  "exit": 0,
  "result": {
    "mode": "call",
    "outcome": "success",
    "value": "cached",
    "error": null,
    "attemptCount": 2,
    "deliveries": 1,
    "deliveredOnCallingThread": true,
    "mapperCalls": null,
    "calls": [
      {
        "producer": "a",
        "call": 1,
        "played": "fail",
        "completions": 1
      },
      {
        "producer": "a",
        "call": 2,
        "played": "fail",
        "completions": 1
      },
      {
        "producer": "b",
        "call": 1,
        "played": "ok",
        "completions": 1
      }
    ],
    "callsTotal": 3,
    "expectations": []
  },
  "text": "success \"cached\", attempt label 2, delivered once, on the calling thread\ncalls: a#1 fail, a#2 fail, b#1 ok\n",
  "error": null
}
```

</details>

<!-- cli:end -->

## Versions and migration

DMAction follows semantic versioning. `CHANGELOG.md` records every release. From the release after
1.1.0 on, every breaking change, as ENGINEERING.md defines it, needs a major version, and a fix
of behaviour is one; [ENGINEERING.md](ENGINEERING.md) has the rules. The one exception they allow
is the rise of the iOS floor to iOS 18, which 2.1.0 makes.

Coming from 1.0.x: no declaration changed, but some behaviour did, and `CHANGELOG.md` lists each
change with a table. The ones most likely to matter:

- attempt labels are the action's `currentAttempt` plus the attempts that failed before the
  success, so `a.retry(1)` labels a success on its second call 1, not 2;
- when a producer calls its completion on its own thread before it returns, the next attempt
  starts after it has returned, not inside the completion call;
- a producer that calls its completion twice no longer runs the rest of the chain twice.

## The family

DMAction is one of a family of packages that share their conventions:

- [DMCore](https://github.com/nikolay-dementiev/DMCore): the runtime core of the family. DMAction
  depends on it to record its signposts.
- [DMVariableBlurView](https://github.com/nikolay-dementiev/DMVariableBlurView): variable blur
  effects for SwiftUI.
- [DMUnLoader](https://github.com/nikolay-dementiev/DMUnLoader): loading, error and success
  states for SwiftUI and UIKit. It depends on DMAction.

## Contributing, security, licence

- [CONTRIBUTING.md](CONTRIBUTING.md): how to build, test and propose a change.
- [ENGINEERING.md](ENGINEERING.md): the architecture, and the compatibility and release policy.
- [SECURITY.md](SECURITY.md): how to report a vulnerability. Not in a public issue.
- DMAction is available under the MIT License. See [LICENSE](LICENSE).
- [The Challenges of Retry Logic and Fallback Mechanisms in App Development](Documentation/Article_sdk_for_handling_actions_in_swift_using_retry_and_fallback_feature.md),
  an article about the ideas behind the package.

[![FOSSA Status](https://app.fossa.com/api/projects/git%2Bgithub.com%2Fnikolay-dementiev%2FDMAction.svg?type=large)](https://app.fossa.com/projects/git%2Bgithub.com%2Fnikolay-dementiev%2FDMAction?ref=badge_large)

<sub><strong>Codecov Snapshot</strong></sub><br/>
<a href="https://codecov.io/gh/nikolay-dementiev/DMAction">
  <img
    src="https://codecov.io/gh/nikolay-dementiev/DMAction/graphs/icicle.svg"
    height="80"
    alt="Code coverage snapshot by file and module (Codecov tree graph)"
  />
</a>

![Visitors](https://api.visitorbadge.io/api/visitors?path=https%3A%2F%2Fgithub.com%2Fnikolay-dementiev%2FDMAction)
