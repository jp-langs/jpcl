# tui.py
# Copyright (c) 2026 Clove Twilight
# SPDX-License-Identifier: MIT

import argparse
import curses
import io
import sys
import textwrap
from contextlib import redirect_stderr, redirect_stdout
from pathlib import Path

from . import cli, formats, jp_config

ACTIONS = {
    "Validate": "check",
    "Format": "fmt",
    "Look up a value": "get",
    "Set a JSON value": "set",
    "Set a literal string": "raw",
}
for name in formats.FORMATS:
    ACTIONS[f"JPCL → {name.upper()}"] = f"to-{name}"
    ACTIONS[f"{name.upper()} → JPCL"] = f"from-{name}"
ACTIONS["Quit"] = "quit"

ENTER = ("\n", "\r", curses.KEY_ENTER)


def _draw(screen, title, rows, footer, selected=None, offset=0):
    height, width = screen.getmaxyx()
    screen.erase()

    def line(row, text, style=0):
        if row < height and width > 2:
            safe = "".join(char if char.isprintable() else " " for char in text)
            try:
                screen.addnstr(row, 1, safe, width - 2, style)
            except curses.error:
                pass

    line(0, f" JPCL  │  {title} ", curses.A_BOLD)
    for index, label in enumerate(rows[offset:offset + max(0, height - 4)], offset):
        active = index == selected
        line(index - offset + 2, (" › " if active else "   ") + label,
             curses.A_REVERSE if active else 0)
    line(height - 1, footer, curses.A_REVERSE)
    screen.refresh()


def _prompt(screen, title, value=""):
    while True:
        width = max(1, screen.getmaxyx()[1] - 7)
        _draw(screen, title, [value[-width:] + "▏"], "Enter accept   Esc cancel")
        key = screen.get_wch()
        if key == "\x1b":
            return None
        if key in ENTER:
            return value
        if key in (curses.KEY_BACKSPACE, "\x7f", "\b"):
            value = value[:-1]
        elif key == "\x15":
            value = ""
        elif isinstance(key, str) and key.isprintable():
            value += key


def _preview(screen, command, source):
    flags = []
    if command == "raw":
        command = "set"
        flags.append("--raw")
    args = [command, *flags, "--", "./-" if source == "-" else source]
    if command in ("get", "set"):
        path = _prompt(screen, "Dotted path")
        if not path:
            return
        args.append(path)
    if command == "set":
        value = _prompt(screen, "Literal string" if flags else "JSON value")
        if value is None:
            return
        args.append(value)

    output = io.StringIO()
    with redirect_stdout(output), redirect_stderr(output):
        status = cli.main(args)
    text = output.getvalue()
    title = "Error" if status else command
    can_save = not status and command != "check"
    offset = 0
    while True:
        height, width = screen.getmaxyx()
        rows = []
        for line in text.splitlines():
            rows.extend(textwrap.wrap(line, max(1, width - 6), drop_whitespace=False) or [""])
        limit = max(0, len(rows) - max(1, height - 4))
        offset = min(limit, max(0, offset))
        footer = "↑↓ scroll   Esc back"
        if can_save:
            footer += "   S save as"
        _draw(screen, title, rows, footer, offset=offset)
        key = screen.get_wch()
        if key in ("\x1b", "q", *ENTER):
            return
        if key == curses.KEY_UP:
            offset -= 1
        if key == curses.KEY_DOWN:
            offset += 1
        if can_save and key in ("s", "S"):
            default = source if command in ("fmt", "set") else ""
            target = _prompt(screen, "Output file", default)
            if not target:
                continue
            try:
                if Path(target).exists():
                    _draw(screen, "Overwrite file? Comments will be lost", [target], "Y overwrite   Any other key cancel")
                    if screen.get_wch() not in ("y", "Y"):
                        continue
                jp_config._atomic_write(Path(target), text)
                title = f"Saved {target}"
            except OSError as exc:
                title = str(exc)


def _menu(screen):
    try:
        curses.curs_set(0)
    except curses.error:
        pass
    labels = list(ACTIONS)
    selected = 0
    source = ""
    while True:
        offset = max(0, selected - max(1, screen.getmaxyx()[0] - 4) + 1)
        _draw(screen, "Configuration tools", labels, "↑↓ select   Enter open   Q quit", selected, offset)
        key = screen.get_wch()
        if key in ("q", "\x1b"):
            return 0
        if key in (curses.KEY_UP, "k"):
            selected = (selected - 1) % len(labels)
        if key in (curses.KEY_DOWN, "j", "\t"):
            selected = (selected + 1) % len(labels)
        if key in ENTER:
            command = ACTIONS[labels[selected]]
            if command == "quit":
                return 0
            path = _prompt(screen, labels[selected] + " │ Input file", source)
            if path:
                source = path
                _preview(screen, command, source)


def run_tui() -> int:
    if not sys.stdin.isatty() or not sys.stdout.isatty():
        print("jptui requires an interactive terminal", file=sys.stderr)
        return 1
    try:
        return curses.wrapper(_menu)
    except curses.error as exc:
        print(exc, file=sys.stderr)
        return 1
    except KeyboardInterrupt:
        return 130


def main() -> int:
    argparse.ArgumentParser(prog="jptui", description="Interactive JPCL editor").parse_args()
    return run_tui()
