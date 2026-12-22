<!-- conformance/Kiln-review.md
Copyright (c) 2026 Clove Twilight
SPDX-License-Identifier: MIT
-->

# CLI comparison for JPCL 2.5.0

Kiln is a direct competitor. The local checkout at `5ce4eed` still uses
its former name YASL. The observations below apply to this revision only.
They do not establish the behavior of a newer Kiln release.
The review covered the README, the Go CLI and terminal interface, the Go
library, editor integration, tests and CI. No Kiln code was run or reused.
The findings describe this checkout only. There are no benchmark claims.

## Adopt for 2.5.0

| Finding | JPCL implementation |
| --- | --- |
| Kiln lists root keys and queries a root entry’s type. | JPCL adds nested `keys`, JSON and ordered recursive output, `type` and optional object pointers. These use the same traversal as `get`. |
| Kiln exposes a presence query in addition to value retrieval. Its CLI checks a root key and prints a boolean. | `has FILE PATH` uses JPCL object traversal, keeps false and null distinct from absence and returns a silent shell predicate. |
| The separate Kiln CLI parser reports some syntax failures with line and column information. Several error paths print to stdout or return without a failing status. | JPCL uses the port's parser for validation. Human errors go to stderr. `validate --json` reports one result per file and fails the batch if any input fails. |
| The CLI presents a broad menu of tasks. Its short README makes syntax and installation easy to scan, though the language overview and CLI support differ. | A command reference separates mandatory features from optional converters and editors. Shell completions expose commands without writing into editor directories. |
| Kiln formatting and editing can write directly to the input file. Its CLI's JSON mapping skips some node kinds, including arrays and null, and its reverse conversion uses generic string rendering. | Keep previews by default, check output paths, serialize before replacement and test types and failed writes. The tests exercise executables, including the packaged C# tool. |

The new JPCL commands and tests were implemented independently. Existing JPCL
features include JSON import and export, dotted lookup, formatting, interactive
editing, Highlight.js integration and optional YAML, INI and TOML conversion.

## Evaluate after 2.5.0

1. **Semantic comparison.** Kiln provides flattening and a diff that compares
   formatted representations of common values in `cmdDiff`. That comparison
   can conflate an integer and a string containing its digits. JPCL lacks a
   diff command. Compare typed trees and produce deterministic paths, as
   outlined in the [design proposals](PROPOSALS.md).
2. **Comment-preserving edits.** Kiln's syntax tree stores source positions
   and comments. JPCL's current value writers drop comments. Preserving source
   text would need a syntax tree or a validated source-edit model, especially
   for deletion, merging and repeated sections. Avoid regex-based edits.
3. **Editor tooling.** Kiln embeds a TextMate grammar and has installation
   paths for VS Code, JetBrains and Neovim. JPCL could distribute its own
   grammar, editor tests and diagnostics adapters as opt-in packages.
4. **Composition.** Kiln documents includes, anchors, references and
   environment expansion. Its Go library separates parsing and resolution.
   Any JPCL resolver needs an explicit opt-in, a file access policy, cycle
   and depth checks, missing-value semantics and a way to avoid exposing
   secrets through previews. No syntax or resolver change is proposed here.
5. **Performance and regression testing.** The reviewed CLI reads whole
   files and its watch mode polls once per second. The CI jobs mix compilation,
   sample execution, type checks and CLI help. The Java tree includes a parity
   test. No reproducible benchmark suite was found. Measure throughput,
   allocations, peak memory and process startup separately using original
   JPCL fixtures, including deep documents and large integers.

## Omit from the core

- Automatic interpolation, implicit file reads and syntax changes that would
  reinterpret existing bare strings or JPCL section headers.
- Automatic formatting on save while comments are discarded, destructive
  default edits, and implicit installation into user editor directories.
- Dedicated hashing and minification commands without a demonstrated need.
  Standard tools already hash files. A compact serialization would require
  explicit guarantees about ordering, comments and type preservation.

## Review pointers

The CLI dispatcher, file operations and JSON conversion are in Kiln's
`CLI/main.go`. Its parsing and terminal code live in `CLI/parser.go` and
`CLI/tui.go`. The library parser and reference expansion live separately
in `Go/parser.go` and `Go/resolve.go`. The documentation and test findings
come from `README.md`, `TypeScript/test.ts`, `Java/ParityTest.java` and
`.github/workflows/test.yml`.
