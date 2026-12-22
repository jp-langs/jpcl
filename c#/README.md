<!-- README.md
Copyright (c) 2026 Clove Twilight
SPDX-License-Identifier: MIT
-->

# JPCL for .NET

JPCL reads and writes `.jp` configuration files, with TOML-style section
headers and JSON-style arrays and objects. Both packages target .NET 8.

## Library

```sh
dotnet add package Jpcl
```

```csharp
using Jp = Jpcl.Jpcl;

var config = Jp.Load("servers.jp");
config["version"] = 2L;
Jp.Save("servers.jp", config);
```

Use `Jp.Parse` and `Jp.Stringify` to work with text in memory.

## Command line

```sh
dotnet tool install --global Jpcl.Cli
jpcl validate --json servers.jp
jpcl has servers.jp server.port
jpcl keys --recursive --json servers.jp
jpcl type --pointer servers.jp /server/port
jpcl fmt -w servers.jp
jpcl to-json servers.jp
```

The 2.5.0 development CLI retains `check` as an alias. `has` reports presence
through its exit status and prints diagnostics only for errors. Use `fmt`
without `-w` to preview changes. `-o` requires a separate output path.
Writes reject final symbolic links. The CLI compares existing files by volume
and file ID on Windows, Linux and macOS. If native identity checks are
unavailable, conversions to existing files fail safely.

Run `dotnet run --project Jpcl.Tests -c Release` from this directory for the
regression checks. See the [CLI contract](../conformance/CLI.md).

See the [JPCL documentation](https://jpcl.is-a.wiki) for the format and API.
