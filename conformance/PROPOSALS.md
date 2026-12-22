<!-- conformance/PROPOSALS.md
Copyright (c) 2026 Clove Twilight
SPDX-License-Identifier: MIT
-->

# Proposals for review after the 2.5.0 CLI changes

These designs require approval. They add no syntax, parser behavior or public API
to the current release candidate.

## Preserve source during editing

The shared CLI fixture exercises a leading comment on every port. Both
`fmt` and `set` parse to values and serialize a new document. The value
tree has no record of comment placement. An unrelated edit removes that
comment. Quoting, whitespace, numeric spellings and layout can change too.

Start with an opt-in source document for single existing-value edits. Keep
the original immutable UTF-8 bytes, newline convention and BOM. In an
optional parser mode, record byte spans for keys, delimiters, scalars and
containers. Keep the whitespace and comment gaps between tokens as slices.
Map paths to occurrences, including section headers. Ordinary parse and
dump APIs retain their current return types and allocation behavior.

1. Resolve a path against the typed tree. Require exactly one source range.
   Reject missing paths, repeated definitions and replacements that would
   remove internal comments until insertion and attachment rules exist.
2. Serialize only the replacement in its local context. Splice it into a
   preview. Parse the result again and compare the complete typed tree to
   the requested edit. Reject changes to unrelated values or types.
3. Check the original file identity and bytes again before saving. Abort
   on change and offer a fresh preview. This is an optimistic check. True
   exclusion needs a lock shared by cooperating writers. Use the existing
   atomic writer. Never fall back silently to a lossy rewrite.
4. For formatting, add a full concrete syntax tree retaining every token.
   Keep same-line comments with the previous token, leading groups with
   the next token, and trailing groups with the containing scope. Disable
   key reordering across comments until attachment is unambiguous. Test
   idempotence, comment order, empty values, section boundaries, Unicode,
   mixed line endings, trailing commas and comment markers inside strings.

Span recording costs O(tokens) memory plus retained input. Splicing and
revalidation cost O(bytes) per edit. Use one source buffer and integer offsets.
Measure peak memory and latency against ordinary parsing before broad rollout.

| Port | Suggested work | Estimated complexity |
| --- | --- | --- |
| Go | Retain byte offsets across lexer and section assembly | Medium |
| Rust | Borrow source and use ranges independent of value lifetimes | Medium |
| Zig | Tie span storage to the document arena and test ownership | High |
| Python | Map code-point offsets to UTF-8 once, use compact span records | Medium |
| Lua | Keep byte ranges in packed tables and budget table overhead | Medium |
| Java | Map UTF-16 positions to bytes including surrogate pairs | High |
| C# | Map UTF-16 spans to original bytes and preserve line endings | High |
| TypeScript | Track UTF-16 offsets and numeric token kinds through edits | High |

Prototype one byte-indexed and one UTF-16 port first. Expand only when the
same fixtures prove byte identity outside edited ranges. A full formatter
is a separate high-complexity project in all eight ports.

## Semantic diff

Compare two independently parsed trees without interpolation. Compare
objects by key, arrays by index and floats by parsed value with signed zero
distinguished. Keep integer and float distinct. Treat absence separately
from null. Emit deterministic additions, removals, replacements and type
changes. Use arrays of key strings and index numbers as paths. Return
decimal strings with type metadata for integers. Hide values by default.
Use exit 0 for successful comparisons with an explicit changed field,
1 for input errors and 2 for usage. Consider a separate CI predicate only
after deciding how scripts should distinguish failure from differences.

## Independent editor support

Publish an original grammar and shared highlighting corpus based on the
JPCL specification. Test escaped keys, section names, numbers and comment
boundaries. Start with opt-in VS Code and Neovim packages. Follow with
a language server using one reference parser, explicit UTF-16 position
mapping, cancellation and diagnostics for unsaved documents. Disable
format-on-save until source retention is reliable. No implicit installation,
network access or evaluation of opened documents.

## Reproducible measurement

Use generated JPCL documents with recorded generator version, seed, size
and checksum. Include small startup cases, wide objects, deep arrays,
Unicode, integer boundaries and invalid inputs. Verify typed results before
timing. Measure process startup, warm parse, write and conversion separately.
Record OS, CPU, compiler, runtime, flags, dependency locks and fixture hashes.
Warm up JITs, run at least 30 measured repetitions, report median, p95,
peak RSS and allocations where available. Retain raw observations. Compare
against the same port on the same runner. Avoid CI performance gates until
variance is known. Kiln is outside this measurement plan.

## Explicit composition

Keep ordinary parsing, validation and formatting inert. Prototype a separate
resolver with an explicit manifest listing includes, target paths and typed
references. Ordinary strings never become instructions. Start with caller-
supplied input buffers. A file adapter must restrict reads to an approved
root, prevent symlink escapes and reject absolute paths and network URIs.
Reject duplicate destinations, missing targets and cycles. Bound file count,
depth, total bytes and expanded nodes. Resolve in deterministic order with
source provenance and no implicit overwrite. Avoid logging values. Exclude
ambient environment access. Any later variable support should accept only
a caller-provided allowlist of values. Test that ordinary parsing performs
zero external reads even on documents containing reference-like strings.
