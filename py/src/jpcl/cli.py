# cli.py
# Copyright (c) 2026 Clove Twilight
# SPDX-License-Identifier: MIT

"""Command line interface for JPCL files."""

from __future__ import annotations

import argparse
import configparser
import json
import sys
from pathlib import Path
from typing import Sequence

from yaml import YAMLError

from . import __version__, formats, jp_config
from .errors import JPError

_MISSING = object()


def _read(path: str) -> dict:
    """Load a ``.jp`` file, or stdin when *path* is ``-``."""
    if path == "-":
        return jp_config.loads(sys.stdin.read(), filename="<stdin>")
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
        try:
            _read(path)
        except (JPError, OSError) as exc:
            failures += 1
            print(exc, file=sys.stderr)
        else:
            if not args.quiet:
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


def _cmd_get(args: argparse.Namespace) -> int:
    try:
        config = jp_config.JPConfig(_read(args.file))
    except (JPError, OSError) as exc:
        print(exc, file=sys.stderr)
        return 1
    value = config.get_path(args.path, _MISSING)
    if value is _MISSING:
        print(f"no such path: {args.path}", file=sys.stderr)
        return 1
    if isinstance(value, str) and args.raw:
        print(value)
    else:
        print(json.dumps(value, indent=2, ensure_ascii=False))
    return 0


def _cmd_set(args: argparse.Namespace) -> int:
    if not all(args.path.split(".")):
        raise ValueError("Expected a non-empty dotted path")
    if args.write and args.file == "-":
        raise ValueError("--write requires a file")
    config = jp_config.JPConfig(_read(args.file))
    value = args.value if args.raw else json.loads(args.value)
    config.set_path(args.path, value)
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
        raw = sys.stdin.read() if args.file == "-" else Path(args.file).read_text(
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

    check = subcommands.add_parser("check", help="validate .jp files")
    check.add_argument("files", nargs="+")
    check.add_argument("-q", "--quiet", action="store_true", help="only report errors")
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

    edit = subcommands.add_parser("set", help="set a dotted path and print JPCL")
    edit.add_argument("file")
    edit.add_argument("path")
    edit.add_argument("value", help="JSON value or literal text with --raw")
    edit.add_argument("-r", "--raw", action="store_true")
    edit.add_argument(
        "-w", "--write", action="store_true", help="replace input (removes comments)"
    )
    edit.set_defaults(func=_cmd_set)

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
    args = build_parser().parse_args(argv)
    try:
        return args.func(args)
    except (JPError, OSError, ValueError, TypeError, configparser.Error, YAMLError, RecursionError) as exc:
        print(exc, file=sys.stderr)
        return 1


if __name__ == "__main__":  # pragma: no cover
    raise SystemExit(main())
