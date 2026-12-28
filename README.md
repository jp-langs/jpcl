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

## Native schemas (TypeScript library and npm CLI)

Starting in npm version 3.0.0, put a single directive before the first entry or section in `config.jp`.
Comments and blank lines may precede it.

```jpcl
~schema: ./rules.jp

[server]
port: 8080
hosts: ["localhost"]
```

Write `rules.jp` in JPCL too. Each root key describes one field.

```jpcl
server: {
  type: object
  fields: {
    port: {type: integer, min: 1, max: 65535}
    hosts: {type: array, items: string}
    label?: {type: string, nullable: true}
  }
}
```

Run `jpcl validate config.jp` or call `await load("config.jp")`. Both check
the schema automatically. A bad port produces a diagnostic at `/server/port`.
The directive stays out of the returned data. Quote the key `"~schema"` to
store it as ordinary data. Schema files cannot declare another schema.

- A bare type like `string` means `{type: string}`. Types are `string`,
  `boolean`, `integer`, `float`, `number`, `"null"`, `array`, `object` and
  `any`. Quote `"null"` to keep it a type name. `number` accepts both
  integer and float tokens. `any` accepts every value, including null.
- Fields are required unless marked with `?:` or `optional: true`. Use `nullable: true`
  to allow an explicit null. Numeric bounds are inclusive.
- The root and objects with `fields` reject unknown keys. Plain `object`
  allows any keys. Array `items` takes a rule for each element.
- File loaders and the CLI resolve relative `.jp` paths from the document's
  directory or the working directory for stdin. Only use automatic resolution
  with trusted inputs. Paths can traverse parent directories and follow symlinks.
- For strings, supply a synchronous resolver. This also works in Workers.

```ts
import { loads } from "jpcl-lang/core";

const config = loads(text, {
  resolveSchema(path) {
    if (path !== "./rules.jp") throw new Error("Unknown schema");
    return rulesText;
  },
});
```

### Shared section rules

Use `[string]` in a schema to apply the same fields to every top-level
section, such as `[clove-web]` and `[clove-cdn]`. Put root fields first.
Unquoted numeric, boolean and null names fail this rule. Quote them to
use a string name, for example `["123"]`.

```jpcl
base-url: string
version: integer
port: integer
ip: string

[string]
location: string
permissions: {
  user: string
  group: string
}
settings?: {
  build-command: string
  restart-command: string
}
git-repo: string
git-branch: string
```

A rule object without a `type` key describes its fields directly. Here
each service can omit `settings`. If present, both commands are required.
Use `{type: object, fields: {...}}` when a field itself is named `type`.
Quote a key ending in a literal question mark, as in `"label?": string`.

Validation runs on read. The CLI also checks the result of `set` before
writing. Library mutations and saves do not automatically revalidate.
`dumps` preserves the reference on the original loaded object. Copying the
object with spread or serialising it to JSON discards the reference.

## Portability

All eight implementations support signed 128-bit JPCL integers. Larger integers
require a port with arbitrary precision. A valid integer outside a port's range
must produce an error. For portable TOML conversion, use signed 64-bit integers.

See the [2.5.0 conformance rules and shared tests](conformance/README.md)
for format support, scalar types and duplicate-key handling.
