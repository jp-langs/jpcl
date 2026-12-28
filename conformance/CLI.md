<!-- conformance/CLI.md
Copyright (c) 2026 Clove Twilight
SPDX-License-Identifier: MIT
-->

# JPCL 2.5.0 command reference

This is the contract for the next release. Until the version bump, local builds
report their current package version. Examples use `jpcl`. The same commands
work with `jpcli` where that executable is provided.

## Mandatory commands

| Invocation | Result |
| --- | --- |
| `jpcl --help` or `jpcl -h` | Usage and available commands |
| `jpcl --version` | Program name and package version |
| `jpcl validate [--quiet or --json] FILE...` | Parse each file in order and report validity |
| `jpcl check FILE...` | Same as `validate`, including its flags |
| `jpcl fmt [-w] FILE...` | Print formatted JPCL, or replace each file with `--write` |
| `jpcl format FILE...` | Alias for `fmt`, including its flags |
| `jpcl has FILE PATH` | Test a path silently using the exit status |
| `jpcl get [-r] FILE PATH` | Print the value as JSON, or print a string literally with `--raw` |
| `jpcl keys [--json] [-r] FILE [PATH]` | List keys in the root or selected object |
| `jpcl type FILE PATH` | Print the canonical type and a newline |
| `jpcl set [-w] [-r] FILE PATH VALUE` | Preview a JSON assignment or save with `--write` |
| `jpcl to-ini [-o OUTPUT] FILE` | Export portable INI |
| `jpcl from-ini [-o OUTPUT] FILE` | Import INI |
| `jpcl to-json [-o OUTPUT] FILE` | Convert JPCL to JSON |
| `jpcl from-json [-o OUTPUT] FILE` | Convert a JSON object to JPCL |

Use a command followed by options and then operands. A single `-` means
standard input in the file position and standard output in the output position.
Use `./-` for a real file named `-`. Place `--` before positional arguments
that could be mistaken for options. Quote paths and values containing spaces.
Inputs must be UTF-8. Use one stdin operand per invocation.

### Presence and lookup

Paths are case-sensitive object keys separated by dots. An empty segment is
invalid. Array indexing and escaping a literal dot in a key are outside this
path syntax. Quote a path with spaces as one shell argument.

`has` writes nothing to stdout. Present values include null, false, zero, empty
strings and empty containers. A missing key, or a non-object blocking a deeper
path, returns 1 with **no diagnostic**. A malformed or unreadable file also
returns 1 and prints a diagnostic to stderr. Validate first when automation
needs to distinguish an invalid document from a missing optional key.
`get` still diagnoses a missing path.

```sh
jpcl validate -q "production settings.jp" || exit 1
if jpcl has "production settings.jp" server.port; then
    jpcl get "production settings.jp" server.port
fi
```

### Object pointers and inspection

Use `--pointer` on `get`, `has`, `type`, `keys` or `set` to opt into the
object-only subset of JSON Pointer. Start with `/`, separate nonempty keys
with `/`, encode a literal slash as `~1` and a tilde as `~0`. Decode once.
Missing leading slashes, bad escapes and empty segments are usage errors.
There is no URI decoding or array indexing. Omit the path to list root keys.

```sh
# Given a: {b: 1} and "a.b": {"x/y~": true}
jpcl type file.jp a.b                    # integer
jpcl type --pointer file.jp '/a.b/x~1y~0'  # boolean
jpcl keys --json --recursive file.jp
# ["a","a.b","a\\.b","a\\.b.x/y~"]
```

`type` prints one of `integer`, `float`, `boolean`, `null`, `string`,
`array` or `object`. A missing path fails with a diagnostic. `keys` also
fails on a non-object. Siblings sort by unsigned UTF-8 bytes. Text output
uses one name per line with LF and CR displayed as `\n` and `\r`. Use
`--json` for a lossless array of strings. Empty objects give no text or
`[]`. The `-r`/`--recursive` mode visits each key before its descendants,
stops at arrays and prints paths relative to the selected object. Only in
this display mode, literal dots and backslashes become `\.` and `\\`.
These display paths are not inputs to the dotted parser. Use pointers
to select keys containing dots.

### Editing

`set` accepts signed JSON numbers. With `--raw`
or `-r`, it stores the literal argument as a string. Missing intermediate
objects may be created. Existing non-null scalar parents block the edit.

```sh
jpcl set config.jp server.offset -25
jpcl set --raw -- config.jp server.label '-night shift'
jpcl set --write config.jp server.enabled false
```

### Validation and exit status

Validation checks JPCL syntax and default parser rules, including duplicates
and nesting. The portable contract has no schema or environment dependencies.
The npm CLI additionally validates documents that declare a
[native schema](../README.md#native-schemas-typescript-library-and-npm-cli).
With no flags, it
prints an acknowledgement for each valid input and reports failures on stderr.
`-q` or `--quiet` suppresses acknowledgements. `--json` instead writes one
JSON object per input to stdout in input order, including failures. Do not
combine the two modes. An error string may contain a source excerpt, so treat
diagnostics as potentially sensitive.

```sh
printf 'port: 8080\n' | jpcl validate --json -
```

```json
{"file":"-","valid":true}
```

A failed record has `"valid": false` and a nonempty `error` string. Use the
fields by name. Wording and JSON field order may vary.

| Exit | Meaning |
| --- | --- |
| 0 | Success, including a present path |
| 1 | Invalid data, failed conversion, I/O error, or missing path |
| 2 | Invalid arguments, unknown command or unsupported option |

Usage errors go to stderr, including with `--json`. A validation batch fails
if any input fails. Help and version output go to stdout.

## Optional capabilities

C#, Go, Lua, Python, Rust and TypeScript support the following operations.
Zig distributions provide them through the bundled Go tools. The Java and
native Zig CLIs implement editing and INI directly. They return 2 for
YAML and TOML. Neither build currently includes those codecs. Adding them
requires selecting dependencies or implementing parsers with explicit
integer, duplicate-key, tag and unsupported-value handling.

| Invocation | Result |
| --- | --- |
| `jpcli to-FORMAT [-o OUTPUT] FILE` | Export YAML or TOML |
| `jpcli from-FORMAT [-o OUTPUT] FILE` | Import YAML or TOML |

Use lowercase format names, for example
`jpcli to-yaml --output settings.yaml config.jp`.

Formatting controls such as `--indent`, `--width` and `--sort-keys` vary by
port and command. Consult command help. Lua conversions require the Python
JPCL package on the `python3` path. Terminal editor entry points also vary.
Use `jptui` where installed. Lua's interactive editor requires `whiptail`.

## File safety

Formatting and editing print a preview by default. `-w` and `--write`
authorize replacing input files and reject stdin. Both formatting and editing discard
comments, even outside the edited path. Each file is handled independently. A multi-file command is
not a transaction.

Conversions print to stdout by default. `-o` and `--output` authorize
replacement of an existing destination. Supply a distinct output path.
The CLI rejects the input path as the destination. Shell redirection occurs
before the program starts, so **never redirect output back to the input file**.

Writers finish serialization before replacing an existing file via a temporary
file in the destination directory. An invalid input or failed conversion
must leave existing data intact. Use regular files in existing directories.
On Linux, preserve the existing regular file's rwx bits. Refuse to replace
a final symlink, including a dangling link. Reading through a link is allowed.
An output alias of the input (including a hard link) is a usage error.
Replacing one name leaves other hard links pointing to the old contents.
Parent directories must be trusted. A path check cannot prevent a concurrent
change of a directory entry. Creation modes, ownership, ACLs, extended
attributes, timestamps and special permission bits have no portable guarantee.

Writers clean up their own temporary files on ordinary failure. Crashes can
leave orphans. Concurrent writes have no lock or conflict detection. The last
successful rename wins, so serialize read-modify-write operations externally.
Use a local filesystem supporting atomic rename. Windows sharing modes,
network filesystems and unsupported atomic moves can cause failures or weaker
guarantees. No guarantee covers power loss or a transaction across files.
Lua needs POSIX shell utilities including mktemp, stat and chmod.
These guarantees cover CLI writes. The Lua library's `jpcl.dump` still
writes directly, as do library methods with atomic saving disabled.

Linux tests compare input and output identities across aliases. On other
platforms Rust uses canonical paths, which can miss hard links. Native Zig
conservatively rejects matching inode numbers when it cannot compare devices.
C# uses Linux statx, Darwin stat or Windows file IDs. An unsupported platform
cannot verify existing destinations and may reject the conversion.

## Shell completions

Source the matching file from the repository in the shell's startup file.
Replace the example path with your checkout. For Zsh, load `compinit` first.

```sh
# Bash
source /path/to/jpcl/completions/jpcl.bash

# Zsh
source /path/to/jpcl/completions/jpcl.zsh

# Fish
source /path/to/jpcl/completions/jpcl.fish
```

The scripts offer shared commands for `jpcl` and extended commands for
`jpcli`. To include the extended commands for `jpcl`, set
`JPCL_EXTENDED=1` before sourcing the file. In Fish use
`set -g JPCL_EXTENDED 1`. Completion never reads configuration files.

## Compatibility notes

The aliases and `has` are additive. Scripts relying on `fmt -w -`, an empty
path component, or converting directly over the source now receive exit 2.
Use `fmt -` for a pipeline. Use a distinct output for conversion. Invalid UTF-8
is an error. On filesystems without atomic moves Java reports a write failure.
See the [format and integer compatibility rules](README.md) for data changes.
