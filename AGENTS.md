# Rules for changing DMAction

These rules are for anyone who changes this package, by hand or with a tool. The reasons and the
details are in [ENGINEERING.md](ENGINEERING.md) and [CONTRIBUTING.md](CONTRIBUTING.md).

- The public interface is a contract. Classify every change as none, additive or breaking, as
  ENGINEERING.md defines them. A change of observable behaviour is breaking.
- Add no dependency without the maintainer's approval. DMCore is the one that is approved.
- Test through the public API, with no `@testable import`. Every new test must be able to fail:
  name the change to the code that it fails on.
- Keep the build free of warnings, and run `Scripts/lint.sh` and `Scripts/check-api.sh` before a
  pull request.
- `Scripts/dmaction.sh run '<expression>' --producer <name>=<script>` runs an action of the library from a terminal
  and shows what it did; `Documentation/CLI.md` describes it, and `swift test --package-path Tools` tests it.
- The library never stops its host: no `fatalError`, no force unwrap, no `try!` and no `as!`.
- One topic per commit, with a conventional prefix: `test:`, `fix:`, `feat:`, `refactor:`,
  `docs:`, `chore:`, `ci:` or `perf:`.
