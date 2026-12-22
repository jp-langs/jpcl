# conformance/exchange.py
# Copyright (c) 2026 Clove Twilight
# SPDX-License-Identifier: MIT

"""Pipe each YAML writer's output to every reader in a local CLI manifest."""

import argparse
import json
from pathlib import Path
import subprocess

from run import compare, integer


def convert(command, operation, source):
    result = subprocess.run(
        [*command, operation, "-"],
        input=source,
        encoding="utf-8",
        capture_output=True,
        timeout=30,
    )
    if result.returncode:
        raise RuntimeError(f"{command} {operation} failed: {result.stderr}")
    return result.stdout


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("manifest", type=Path)
    args = parser.parse_args()
    commands = json.loads(args.manifest.read_text("utf-8"))
    if len(commands) < 2:
        parser.error("supply at least two YAML-capable CLIs")

    cases = json.loads(Path(__file__).with_name("cases.json").read_text("utf-8"))
    expected = {
        "yes": cases["strings"],
        "huge": integer(cases["yamlInteger"]),
        "nested": [
            integer(cases["cliInteger"]),
            False,
            True,
            None,
            {},
            [],
        ],
    }
    source = "".join(
        f"{key}: {json.dumps(value)}\n"
        for key, value in expected.items()
    )
    for writer, command in commands.items():
        text = convert(command, "to-yaml", source)
        for reader, target in commands.items():
            document = convert(target, "from-yaml", text)
            actual = json.loads(convert(target, "to-json", document))
            try:
                compare(actual, expected)
            except AssertionError as error:
                raise AssertionError(f"{writer} to {reader}: {error}") from error
        print(f"{writer} YAML passed {len(commands)} readers")


if __name__ == "__main__":
    main()
