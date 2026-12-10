#!/bin/bash
#
# Runs the command line of this repository, `dmaction`, which Tools/ builds from the checkout, so it
# runs the library at the commit under change. Arguments, standard output and the exit status pass
# through unchanged. It is not a devkit wrapper and is not in WRAPPERS. The script goes to the
# repository root first, because Tools/ is found from there. The build runs as a step of its own
# and a failed build ends 2: `swift run` ends 1 on a build failure, which a caller would read as an
# `--expect` that did not hold. --quiet keeps the build progress off standard error.

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 2
swift build --quiet --package-path Tools --product dmaction >&2 || exit 2
exec swift run --quiet --package-path Tools dmaction "$@"
