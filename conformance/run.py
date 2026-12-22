# conformance/run.py
# Copyright (c) 2026 Clove Twilight
# SPDX-License-Identifier: MIT

"""Run typed fixtures and file safety checks through a built JPCL executable."""

import argparse
import json
import math
from pathlib import Path
import subprocess

import yaml

from cli import check_cli


def compare(actual, expected):
    # Python equality alone conflates true, 1 and 1.0, even inside arrays.
    if type(actual) is not type(expected) or actual != expected:
        raise AssertionError(f"expected {expected!r}, got {actual!r}")
    if isinstance(expected, float) and expected == 0:
        if math.copysign(1, actual) != math.copysign(1, expected):
            raise AssertionError("lost the sign of zero")
    if isinstance(expected, dict):
        for key, value in expected.items():
            compare(actual[key], value)
    elif isinstance(expected, list):
        for item, value in zip(actual, expected):
            compare(item, value)


def integer(case):
    compare(case["type"], "integer")
    return int(case["decimal"])


def integers(case):
    compare(case["type"], "integer")
    return [int(text) for text in case["decimal"]]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("language", choices=[
        "csharp", "go", "java", "lua", "npm", "py", "rust", "zig", "zig-tools",
    ])
    parser.add_argument("command", nargs=argparse.REMAINDER)
    args = parser.parse_args()
    if not args.command:
        parser.error("provide the CLI executable and any launcher arguments")
    cases = json.loads(Path(__file__).with_name("cases.json").read_text("utf-8"))
    extended = args.language not in ("zig", "java")
    bounded = args.language in ("zig", "zig-tools", "rust")
    toml64 = args.language in ("go", "csharp", "rust", "zig-tools")
    count = check_cli(args.command, extended)

    def run(operation, source, *fields, reject=False):
        nonlocal count
        result = subprocess.run(
            [*args.command, operation, "-", *fields],
            input=source,
            capture_output=True,
            encoding="utf-8",
            timeout=30,
        )
        count += 1
        if result.returncode != int(reject) or (reject and not result.stderr):
            raise AssertionError(
                f"{operation} {source[:240]!r} expected exit {int(reject)}, "
                f"got {result.returncode}\n{result.stderr[:500]}{result.stdout[:500]}"
            )
        return result.stdout

    def verify(source, expected):
        compare(json.loads(run("to-json", source)), expected)

    def roundtrip(source, expected, formats):
        for name in formats:
            text = run("to-" + name, source)
            if name == "yaml":
                # Independent YAML 1.1 resolution catches symmetric codec bugs.
                compare(yaml.safe_load(text), expected)
            verify(run("from-" + name, text), expected)

    for case in cases["documents"]:
        source = case["source"]
        verify(source, case["expected"])
        verify(run("fmt", source), case["expected"])
        roundtrip(source, case["expected"], ["json"])

    for source in cases["invalid"]:
        run("check", source, reject=True)

    for status, depth in cases["nesting"].items():
        source = "a: " + "[" * depth + "true" + "]" * depth
        run("check", source, reject=status == "invalid")

    formats = ["json", "yaml", "ini"] if extended else ["json", "ini"]
    case = cases["wholeFloats"]
    verify(run("fmt", case["source"]), case["expected"])
    roundtrip(case["source"], case["expected"], formats)

    for case in cases["integerArrays"]:
        values = integers(case)
        source = "ids: [" + case.get("source", ", ".join(case["decimal"])) + "]\n"
        expected = {"ids": values}
        verify(source, expected)
        verify(run("fmt", source), expected)
        roundtrip(source, expected, formats)
        if extended:
            if toml64 and any(
                value < -(2**63) or value >= 2**63 for value in values
            ):
                run("to-toml", source, reject=True)
                run("from-toml", "ids=" + json.dumps(values), reject=True)
            else:
                roundtrip(source, expected, ["toml"])

    for case in cases["overflow"]:
        expected = {"id": integer(case)}
        digits = case["decimal"]
        source = "id: " + case.get("source", digits)
        if bounded:
            run("to-json", source, reject=True)
            run("from-json", '{"id":' + digits + '}', reject=True)
            run("set", "id: 0", "id", "[" + digits + "]", reject=True)
            run("from-ini", "id=" + digits, reject=True)
            if extended:
                run("from-yaml", "id: " + digits, reject=True)
        else:
            verify(source, expected)
            roundtrip(source, expected, formats)

    for sign in ("", "-"):
        digits = sign + cases["cliInteger"]["decimal"]
        expected = integer(cases["cliInteger"]) * (-1 if sign else 1)
        compare(json.loads(run("get", "id: " + digits, "id")), expected)
        verify(run("set", "id: 0", "id", digits), {"id": expected})

    for source in cases["invalidIni"]:
        run("from-ini", source, reject=True)
    case = cases["validIni"]
    verify(run("from-ini", case["source"]), case["expected"])

    if extended:
        for tag in ("", "!!int "):
            case = cases["yamlInteger"]
            source = "huge: " + tag + case["decimal"]
            verify(run("from-yaml", source), {"huge": integer(case)})

        case = cases["tomlInteger"]
        converted = run("from-toml", case["source"], reject=toml64)
        if not toml64:
            verify(converted, {"id": integer(case)})

    strings = cases["strings"]
    source = "yes: " + json.dumps(strings)
    roundtrip(source, {"yes": strings}, formats + (["toml"] if extended else []))
    print(f"{args.language} passed {count} CLI calls")


if __name__ == "__main__":
    main()
