# cli.py
# Copyright (c) 2026 Clove Twilight
# SPDX-License-Identifier: MIT

"""Command line interface for JPCL files."""

from __future__ import annotations

import argparse
import configparser
import json
import re
import sys
from pathlib import Path
from typing import Sequence

from yaml import YAMLError

from . import __version__, formats, jp_config
from .errors import JPError

_MISSING = object()


def _stdin_text() -> str:
    # Avoid surrogate escapes or replacement characters on malformed input.
    if hasattr(sys.stdin, "buffer"):
        return sys.stdin.buffer.read().decode("utf-8")
    return sys.stdin.read()


def _read(path: str) -> dict:
    """Load a ``.jp`` file, or stdin when *path* is ``-``."""
    if path == "-":
        return jp_config.loads(_stdin_text(), filename="<stdin>")
    return jp_config.load(path)


def _write_options(args: argparse.Namespace) -> dict:
    return {
        "indent": args.indent,
        "width": args.width,
        "sort_keys": args.sort_keys,
    }


def _cmd_check(args: argparse.Namespace) -> int:
    failures = 0
    for path in args.files:
        record = {
            "file": path,
            "valid": True,
        }
        try:
            _read(path)
        except (JPError, OSError, UnicodeError) as exc:
            failures += 1
            record["valid"] = False
            record["error"] = str(exc)

        if args.json:
            print(json.dumps(record))
        elif not record["valid"]:
            print(record["error"], file=sys.stderr)
        elif not args.quiet:
            print(f"ok  {path}")
    return 1 if failures else 0


def _cmd_fmt(args: argparse.Namespace) -> int:
    failures = 0
    for path in args.files:
        try:
            data = _read(path)
            text = jp_config.dumps(data, **_write_options(args))
        except (JPError, OSError) as exc:
            failures += 1
            print(exc, file=sys.stderr)
            continue
        if args.write and path != "-":
            target = Path(path)
            if target.read_text(encoding=jp_config.ENCODING) == text:
                continue
            jp_config.dump(data, target, **_write_options(args))
            print(f"reformatted {path}", file=sys.stderr)
        else:
            sys.stdout.write(text)
    return 1 if failures else 0


def _keys(data: dict, recursive: bool, prefix: str = ""):
    for key in sorted(data):
        segment = key.replace("\\", "\\\\").replace(".", "\\.") if recursive else key
        name = prefix + segment
        yield name
        if recursive and isinstance(data[key], dict):
            yield from _keys(data[key], True, name + ".")


def _cmd_get(args: argparse.Namespace) -> int:
    try:
        config = jp_config.JPConfig(_read(args.file))
    except (JPError, OSError) as exc:
        print(exc, file=sys.stderr)
        return 1
    value = (
        config.get_path(args.lookup, _MISSING, sep=args.separator)
        if args.path is not None else config.to_dict()
    )
    if args.command == "has":
        return int(value is _MISSING)
    if value is _MISSING:
        print(f"no such path: {args.path}", file=sys.stderr)
        return 1
    if args.command == "type":
        names = {int: "integer", float: "float", str: "string", bool: "boolean",
                 type(None): "null", list: "array", dict: "object"}
        print(names[type(value)])
    elif args.command == "keys":
        if not isinstance(value, dict):
            print("keys requires an object", file=sys.stderr)
            return 1
        names_iter = _keys(value, args.recursive)
        if args.json:
            print(json.dumps(list(names_iter), ensure_ascii=False))
        else:
            for key in names_iter:
                print(key.replace("\n", "\\n").replace("\r", "\\r"))
    elif isinstance(value, str) and args.raw:
        print(value)
    else:
        print(json.dumps(value, indent=2, ensure_ascii=False))
    return 0


def _cmd_set(args: argparse.Namespace) -> int:
    config = jp_config.JPConfig(_read(args.file))
    value = args.value if args.raw else json.loads(args.value)
    config.set_path(args.lookup, value, sep=args.separator)
    if args.write:
        jp_config.dump(config.to_dict(), args.file)
    else:
        sys.stdout.write(config.dumps())
    return 0


def _cmd_convert(args: argparse.Namespace) -> int:
    direction, name = args.command.split("-")
    if direction == "to":
        text = formats.encode(name, _read(args.file), args.indent)
    else:
        raw = _stdin_text() if args.file == "-" else Path(args.file).read_text(
            encoding="utf-8"
        )
        text = jp_config.dumps(formats.decode(name, raw), **_write_options(args))
    if args.output and args.output != "-":
        jp_config._atomic_write(Path(args.output), text)
    else:
        sys.stdout.write(text)
    return 0


def build_parser() -> argparse.ArgumentParser:
    """Construct the argument parser for the ``jpcl`` command."""
    parser = argparse.ArgumentParser(
        prog="jpcli" if Path(sys.argv[0]).stem == "jpcli" else "jpcl", description="Work with .jp configuration files."
    )
    parser.add_argument("--version", action="version", version=f"%(prog)s {__version__}")
    subcommands = parser.add_subparsers(dest="command", required=True)

    def add_format_flags(sub: argparse.ArgumentParser) -> None:
        sub.add_argument("--indent", type=int, default=2, help="spaces per level")
        sub.add_argument(
            "--width", type=int, default=88, help="column budget for inline arrays"
        )
        sub.add_argument(
            "--sort-keys", action="store_true", help="sort keys alphabetically"
        )

    check = subcommands.add_parser(
        "check", aliases=["validate"], help="validate .jp files"
    )
    check.add_argument("files", nargs="+")
    mode = check.add_mutually_exclusive_group()
    mode.add_argument("-q", "--quiet", action="store_true", help="only report errors")
    mode.add_argument("--json", action="store_true", help="one JSON result per file")
    check.set_defaults(func=_cmd_check)

    fmt = subcommands.add_parser(
        "fmt", aliases=["format"], help="reformat .jp files"
    )
    fmt.add_argument("files", nargs="+")
    fmt.add_argument(
        "-w", "--write", action="store_true", help="rewrite files in place (removes comments)"
    )
    add_format_flags(fmt)
    fmt.set_defaults(func=_cmd_fmt)

    get = subcommands.add_parser("get", help="print one value by dotted path")
    get.add_argument("file")
    get.add_argument("path", help="e.g. SERVER_ID.config.disabled_users")
    get.add_argument(
        "-r", "--raw", action="store_true", help="print strings unquoted"
    )
    get.set_defaults(func=_cmd_get)

    has = subcommands.add_parser("has", help="silently test a dotted path (0 present, 1 missing)")
    has.add_argument("file")
    has.add_argument("path")
    has.set_defaults(func=_cmd_get)

    edit = subcommands.add_parser("set", help="set a dotted path and print JPCL")
    edit.add_argument("file")
    edit.add_argument("path")
    edit.add_argument("value", help="JSON value or literal text with --raw")
    edit.add_argument("-r", "--raw", action="store_true")
    edit.add_argument(
        "-w", "--write", action="store_true", help="replace input (removes comments)"
    )
    edit.set_defaults(func=_cmd_set)

    keys = subcommands.add_parser("keys", help="list keys of an object")
    keys.add_argument("file")
    keys.add_argument("path", nargs="?")
    keys.add_argument("-r", "--recursive", action="store_true")
    keys.add_argument("--json", action="store_true")
    keys.set_defaults(func=_cmd_get)
    kind = subcommands.add_parser("type", help="print the JPCL type at a path")
    kind.add_argument("file")
    kind.add_argument("path")
    kind.set_defaults(func=_cmd_get)
    for command in (keys, kind, get, has, edit):
        command.add_argument("--pointer", action="store_true", help="use /key/subkey with ~0 and ~1 escapes")

    for name in formats.FORMATS:
        for direction in ("to", "from"):
            convert = subcommands.add_parser(
                f"{direction}-{name}", help=f"convert JPCL {direction} {name.upper()}"
            )
            convert.add_argument("file")
            convert.add_argument("-o", "--output")
            if direction == "from":
                add_format_flags(convert)
            else:
                convert.add_argument("--indent", type=int, default=2)
            convert.set_defaults(func=_cmd_convert)

    tui = subcommands.add_parser("tui", help="open the interactive editor")
    tui.set_defaults(func=_cmd_tui)

    return parser


def _cmd_tui(_args: argparse.Namespace) -> int:
    from .tui import run_tui

    return run_tui()


def main(argv: Sequence[str] | None = None) -> int:
    """Entry point for the ``jpcl`` console script."""
    parser = build_parser()
    args = parser.parse_args(argv)
    if getattr(args, "indent", 0) < 0 or getattr(args, "width", 0) < 0:
        parser.error("indent and width must be non-negative")
    if getattr(args, "path", None) is not None:
        args.lookup, args.separator = args.path, "."
        if args.pointer:
            if not args.path.startswith("/") or re.search(r"~(?![01])", args.path):
                parser.error("invalid object pointer")
            # NUL cannot occur in argv, so decoded keys cannot collide with it.
            args.separator = "\0"
            args.lookup = args.separator.join(
                part.replace("~1", "/").replace("~0", "~")
                for part in args.path[1:].split("/")
            )
        if not all(args.lookup.split(args.separator)):
            parser.error("empty key in path")
    try:
        if getattr(args, "write", False):
            files = args.files if hasattr(args, "files") else [args.file]
            if "-" in files:
                parser.error("--write requires a file")
        output = getattr(args, "output", None)
        if output == "":
            parser.error("expected a non-empty output path")
        if output is not None and output != "-" and args.file != "-":
            target = Path(output)
            if target.exists() and target.samefile(args.file):
                parser.error("output must differ from input")
        return args.func(args)
    except (JPError, OSError, ValueError, TypeError, configparser.Error, YAMLError, RecursionError) as exc:
        print(exc, file=sys.stderr)
        return 1


if __name__ == "__main__":  # pragma: no cover
    raise SystemExit(main())
