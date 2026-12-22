<!-- README.md
Copyright (c) 2026 Clove Twilight
SPDX-License-Identifier: MIT
-->

# JPCL

JPCL is a configuration language that combines TOML-style sections with JSON-style objects and arrays.

For more information, please refer to the Documenation

[Documentation](https://jpcl.is-a.wiki) · [Website](https://jpcl.doughmination.gay) · [MIT licence](LICENSE)

## Supported languages

- C#
- Go
- Java
- JavaScript / TypeScript
- Lua
- Python
- Rust
- Zig

## Command line

The 2.5.0 development tree adds scriptable validation and a silent presence
test. All ports support these examples.

```sh
jpcl validate --quiet config.jp
jpcl validate --json config.jp other.jp
jpcl has config.jp server.port && jpcl get config.jp server.port
jpcl keys --recursive --json config.jp server
jpcl type config.jp server.port
jpcl get --pointer config.jp '/server/host.name'
jpcl set config.jp server.port 8080
jpcl fmt config.jp
```

`has` exits 0 for a present key, including null and false. An absent key
exits 1 silently. A malformed document exits 1 with a diagnostic on stderr.

Use `--pointer` to address literal dots. The example reads the single key
`host.name` inside `server`. Both `set` and `fmt` preview a new document
without comments. Review the result before using `--write`.

See the [CLI reference](conformance/CLI.md) for conversion options, safe
writes, exit codes and Bash, Zsh and Fish completions.

## Portability

All eight implementations support signed 128-bit JPCL integers. Larger integers
require a port with arbitrary precision. A valid integer outside a port's range
must produce an error. For portable TOML conversion, use signed 64-bit integers.

See the [2.5.0 conformance rules and shared tests](conformance/README.md)
for format support, scalar types and duplicate-key handling.
