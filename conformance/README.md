<!-- conformance/README.md
Copyright (c) 2026 Clove Twilight
SPDX-License-Identifier: MIT
-->

# JPCL 2.5.0 conformance

These rules supplement the [JPCL syntax reference](https://jpcl.is-a.wiki/format/syntax/).
They describe the default parser and the conversions available in this repository.

## Shared rules

- A valid decimal, hexadecimal, octal or binary integer denotes an exact mathematical
  integer. A writer may normalize it to decimal. A reader must report overflow
  if it cannot represent the value. Quoting a number makes it a string.
- Use a single underscore between digits or immediately after a radix prefix.
  Malformed numeric tokens such as `1__0` and `0xf_` remain bare strings.
  A decimal point or exponent denotes a floating-point value.
- Duplicate keys in the same object and repeated section headers fail by default.
  JPCL library callers may explicitly choose the existing first or last policy.
- The JPCL container limit is 200 nested arrays or objects below the root.
  External codecs can impose tighter limits.
- Formatting and conversion preserve values and types within the supported
  range. Comments, key order, numeric spelling and quotation style can change.
  JSON consumers must read decimal integer tokens exactly. Passing large IDs
  through a floating-point JSON reader can lose precision before JPCL sees them.

## Implementation limits

| Port | JPCL integer representation | CLI formats beyond JSON | TOML integer range |
| --- | --- | --- | --- |
| C# | `long`, then `BigInteger` | YAML, INI, TOML | signed 64-bit |
| Go | `int64`, then `*big.Int` | YAML, INI, TOML | signed 64-bit |
| Java | `Value.Int(BigInteger)` | INI | — |
| Lua | native integer, then an exact decimal object | YAML, INI, TOML via Python | Python limits |
| Python | `int` | YAML, INI, TOML | Python limits |
| Rust | signed `i128` | YAML, INI, TOML | signed 64-bit |
| TypeScript | safe `number`, then `bigint` by default | YAML, INI, TOML | supports wider integers |
| Zig | signed `i128` | INI in native `jpcl` | — |

The Go `jpcli` and `jptui` bundled by `zig build tools` and Zig releases
enforce the same signed 128-bit range as native Zig. Their extra converters
follow Go's format rules. Standalone Go has no fixed integer width.

Arbitrary precision is subject to runtime resources and conversion limits.
Python honors the interpreter's decimal digit limit. Lua uses the Python
package for importing JSON and for other format conversions. Use
`jpcl.is_bigint(value)` and `tostring(value)` in Lua to identify and read the
exact decimal value. The wrapper provides no arithmetic. Java's
`Value.Int.fits` still tests signed 128-bit portability.

In TypeScript, `integers: "number"` throws `RangeError` if conversion would
round the integer. Use the default mode or `"bigint"` for IDs. JavaScript
represents both `1` and `1.0` as the same number. The TypeScript CLI uses bigint for
integer tokens internally so whole floats retain their decimal marker.
TypeScript TOML export rejects negative floating zero to prevent sign loss.

## Interchange

**YAML.** Writers must protect strings that either YAML 1.1 or 1.2 could
resolve as another type. This includes keys, empty strings, legacy boolean
words, null markers, numbers, dates and timestamps. Quote ambiguous strings
when supplying external YAML. Unquoted third-party scalars still follow each
loader's schema. Use decimal integers and a single document with string keys
for interoperability. Rust emits quoted JSON flow syntax valid in YAML 1.2.
Rust and Python reject aliases. Go rejects merge keys combined with oversized
integers. Support for explicit YAML tags varies by loader.

**INI.** Imports reject repeated keys within a section, repeated section
headers and collisions between root keys and section names. This includes
identical and empty values. The JPCL parser's duplicate options do not
override INI imports. Names are case-sensitive. The same key may occur in
different sections. An explicit `[DEFAULT]` is an ordinary named section.
For portable names avoid leading or trailing whitespace, brackets,
colon, equals, line breaks, semicolon and hash. Use `key=value` with JSON literals for portable typed values. Quote strings
such as `"true"` or `"123"`. Other INI dialects can differ in their handling
of comments, whitespace, escapes and unusual key names.

**TOML.** Signed 64-bit integers are the portable range. Wider values are
an implementation extension. TOML cannot encode null.

## CLI conformance

The [command reference](CLI.md) defines the shared CLI and optional commands.
The [CLI fixtures](cli.json) and [runner](cli.py) exercise the same executable
as the format checks. They verify both streams, exit codes, silent path probes,
UTF-8 failures, JSON Lines batches, typed inspection, pointers, comment loss,
link behavior, permissions and concurrent file replacement. Hard links keep the
old inode observable to catch truncate-in-place writes. Run these checks on
a filesystem supporting hard links, as in the Linux CI jobs.

## Running the suite

Use Python 3.14 with PyYAML 6.0.3. The repository's Python environment includes
both. Build the target CLI first. From the repository root, run for example

```sh
uv sync --project py --locked
export PATH="$PWD/py/.venv/bin:$PATH"
python conformance/run.py py jpcli
python conformance/run.py lua lua lua/jpcli
python conformance/run.py npm node npm/dist/jpcli.js
python conformance/run.py rust rust/target/debug/jpcli
python conformance/run.py zig zig/zig-out/bin/jpcl
python conformance/run.py zig-tools zig/zig-out/bin/jpcli
```

The remaining profiles are `go`, `java` and `csharp`. Pass the executable
and any launcher arguments after the profile. Each CI workflow builds and
tests its own port. Fixture changes trigger every implementation's workflow.

[The shared cases](cases.json) use JSON types for containers, strings,
booleans, null and floating-point values. Integer cases use `"type": "integer"`
and decimal strings, including each element of an integer array. The runner
derives expected range errors from the table above. It checks exit codes,
typed output, formatting, conversion in both directions, and CLI reads and edits.
PyYAML independently checks exported YAML with legacy scalar resolution.

For direct YAML exchange, create a local JSON file mapping port names to
command arrays, for example

```json
{
  "py": ["jpcli"],
  "npm": ["node", "npm/dist/jpcli.js"]
}
```

Run `python -B conformance/exchange.py path/to/commands.json` from the repository
root. Each writer sends a mixed document to every listed reader, including itself.

See the [Kiln comparison](Kiln-review.md) and [design proposals](PROPOSALS.md).
