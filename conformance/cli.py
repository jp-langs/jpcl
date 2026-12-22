# conformance/cli.py
# Copyright (c) 2026 Clove Twilight
# SPDX-License-Identifier: MIT

"""CLI contracts tested against production executables, without a shell."""

import json
import os
import re
import subprocess
from pathlib import Path
from tempfile import TemporaryDirectory


def require(condition, detail):
    if not condition:
        raise AssertionError(detail)


def check_cli(command, extended):
    cases = json.loads(Path(__file__).with_name("cli.json").read_text("utf-8"))
    source = cases["document"]
    malformed = cases["invalid"]
    count = 0

    def invoke(*args, status=0, stdin=source, diagnostic=False, silent=False):
        nonlocal count
        count += 1
        result = subprocess.run(
            [*command, *map(str, args)],
            input=stdin.encode() if isinstance(stdin, str) else stdin,
            capture_output=True,
            timeout=30,
        )
        output = result.stdout.decode("utf-8")
        errors = result.stderr.decode("utf-8")
        detail = f"{args}: status={result.returncode}, out={output!r}, err={errors!r}"
        require(result.returncode == status, detail)
        if diagnostic:
            require(errors.strip() and not output, detail)
        elif silent:
            require(not errors and not output, detail)
        else:
            require(not errors and output.strip(), detail)
        return output

    for flag in ("--help", "-h"):
        help_text = invoke(flag)
        for name in ("validate", "check", "has", "get", "fmt", "keys", "type", "set"):
            require(name in help_text, f"{name} missing from {flag}")
    version = invoke("--version")
    require(re.fullmatch(r"jpcli? \d+\.\d+\.\d+\s*", version), version)
    for args in cases["usageErrors"]:
        invoke(*args, status=2, diagnostic=True)
    for name in ("validate", "check"):
        invoke(name, "-")
        invoke(name, "-q", "-", silent=True)
        invoke(name, "--quiet", "-", stdin=malformed, status=1, diagnostic=True)
        report = json.loads(invoke(name, "--json", "-"))
        require(report["valid"] is True and report["file"] == "-", report)

    invoke("validate", "-", "--quiet", silent=True)
    invoke("validate", "--help")
    invoke("has", "--help")
    for case in cases["paths"]:
        path = case["path"]
        status = case["status"]
        invoke("has", "-", path, status=status, silent=True)
        invoke("get", "-", path, status=status, diagnostic=status == 1)
    invoke("has", "-", "missing", stdin=malformed, status=1, diagnostic=True)
    invoke("has", "-", "app", stdin=b"app: \xff", status=1, diagnostic=True)
    invoke("validate", "-", stdin=b"app: \xff", status=1, diagnostic=True)
    raw = invoke("get", "--raw", "--", "-", "app.label")
    require(raw.rstrip("\r\n") == "Tea & snow 雪", raw)
    formatted = invoke("format", "-")
    require(formatted == invoke("fmt", "-"), "format alias differs")
    document = json.loads(invoke("to-json", "--output", "-", "-"))
    require(document["app"]["disabled"] is False, document)
    invoke("set", "-w", "-", "app.label", "true", status=2, diagnostic=True)
    if not extended:
        for unsupported in ("to-yaml", "from-yaml", "from-toml", "to-toml"):
            invoke(unsupported, "-", status=2, diagnostic=True)

    escaped = cases["escapedKeys"]
    names = invoke("keys", "--json", "-r", "-", stdin=escaped["source"])
    require(json.loads(names) == escaped["recursive"], names)
    invoke("has", "--pointer", "-", "/~01", stdin=escaped["source"], silent=True)
    inspection = cases["inspection"]
    sample = inspection["source"]
    for path, kind in inspection["types"].items():
        require(invoke("type", "-", path).splitlines() == [kind], path)
    for name in ("type", "keys"):
        invoke(name, "-", "missing", status=1, diagnostic=True)
        invoke(name, "-", "app", stdin=malformed, status=1, diagnostic=True)
    invoke("keys", "-", "app.items", status=1, diagnostic=True)
    require(invoke("keys", "-", stdin=sample).splitlines() == inspection["root"], "root keys")
    recursive = invoke("keys", "--recursive", "--json", "-", stdin=sample)
    require(json.loads(recursive) == inspection["recursive"], recursive)
    require(invoke("keys", "-r", "-", "a", stdin=sample).splitlines() == ["b", "c"], "relative keys")
    invoke("keys", "-", "雪", stdin=sample, silent=True)
    require(json.loads(invoke("keys", "--json", "-", "雪", stdin=sample)) == [], "empty keys")
    require(invoke("type", "-", "a.b", stdin=sample).strip() == "float", "whole float")
    require(invoke("type", "-", "id", stdin=sample).strip() == "integer", "large integer")
    pointer = "/a.b/k~1y~0"
    require(invoke("type", "--pointer", "-", pointer, stdin=sample).strip() == "boolean", pointer)
    invoke("has", "--pointer", "-", pointer, stdin=sample, silent=True)
    invoke("has", "--pointer", "-", "/a/c/0", stdin=sample, status=1, silent=True)
    names = invoke("keys", "--pointer", "--json", "-", "/a.b", stdin=sample)
    require(json.loads(names) == ["k/y~"], names)
    edited = invoke("set", "--pointer", "-", pointer, "false", stdin=sample)
    require(invoke("get", "--pointer", "-", pointer, stdin=edited).strip() == "false", edited)
    require(invoke("type", "-", "a.b", stdin=edited).strip() == "float", edited)
    require(json.loads(invoke("to-json", "-", stdin=edited))["id"] == int(inspection["id"]["decimal"]), edited)
    for preview in (edited, invoke("fmt", "-", stdin=sample)):
        require("keep marker" not in preview, "review comment preservation contract")

    with TemporaryDirectory() as directory:
        root = Path(directory)
        config = root / "ice tea 雪.jp"
        bad = root / "invalid.jp"
        missing = root / "missing.jp"
        target = root / "saved.json"
        config.write_text(source, encoding="utf-8")
        bad.write_text(malformed, encoding="utf-8")
        invoke("has", missing, "app", status=1, diagnostic=True)
        files = [bad, config, missing]
        lines = invoke("validate", "--json", *files, status=1).splitlines()
        require(len(lines) == len(files), lines)
        for path, line in zip(files, lines):
            record = json.loads(line)
            require(record["file"] == str(path), record)
            require(record["valid"] is (path == config), record)
            if path != config:
                require(isinstance(record.get("error"), str) and record["error"], record)

        target.write_bytes(b"preserve me")
        invoke("to-json", "-o", target, bad, status=1, diagnostic=True)
        invoke("from-json", "-o", target, "-", stdin="{", status=1, diagnostic=True)
        require(target.read_bytes() == b"preserve me", "failed conversion wrote data")
        invoke("to-json", "-o", config, config, status=2, diagnostic=True)
        require(config.read_bytes() == source.encode(), "conversion overwrote input")
        invoke("to-json", "-o", root, config, status=1, diagnostic=True)
        invoke("fmt", "-w", bad, status=1, diagnostic=True)
        require(bad.read_bytes() == malformed.encode(), "invalid input changed")

        # A hard link keeps the old inode alive and exposes truncate-in-place writes.
        previous = root / "previous"
        if os.name == "posix":
            config.chmod(0o640)
            target.chmod(0o640)
            link = root / "link"
            link.symlink_to(missing)
            invoke("to-json", "-o", link, config, status=1, diagnostic=True)
            require(link.is_symlink() and not missing.exists(), "replaced dangling link")
            link.unlink()
            link.symlink_to(target)
            invoke("to-json", "-o", link, config, status=1, diagnostic=True)
            require(link.is_symlink() and target.read_bytes() == b"preserve me", "followed output link")
            link.unlink()
            link.symlink_to(config)
            invoke("to-json", "-o", link, config, status=2, diagnostic=True)
            invoke("set", "-w", link, "app.new", "1", status=1, diagnostic=True)
            require(link.is_symlink() and config.read_bytes() == source.encode(), "followed input link")
            link.unlink()
        previous.hardlink_to(target)
        invoke("to-json", "-o", target, config, silent=True)
        require(previous.read_bytes() == b"preserve me", "conversion truncated output")
        require(json.loads(target.read_bytes()) == document, "wrong output file")
        original = root / "original"
        original.hardlink_to(config)
        invoke("to-json", "-o", original, config, status=2, diagnostic=True)
        result = subprocess.run(
            [*command, "format", "--write", str(config)],
            capture_output=True,
            timeout=30,
        )
        count += 1
        require(result.returncode == 0 and not result.stdout, result)
        require(original.read_bytes() == source.encode(), "format truncated input")
        require(config.read_text("utf-8") == formatted, "format did not save")
        snapshot = root / "before-set"
        snapshot.hardlink_to(config)
        invoke("set", "-w", config, "app.new", "{", status=1, diagnostic=True)
        require(config.read_text("utf-8") == formatted, "invalid set changed file")
        invoke("set", "--write", "--raw", "--", config, "app.new", "-a b", silent=True)
        require(snapshot.read_text("utf-8") == formatted, "set truncated input")
        invoke("has", config, "app.new", silent=True)
        value = invoke("get", "-r", config, "app.new")
        require(value.strip() == "-a b", value)
        # Two independent writers may finish in either order. No partial output
        # or shared temporary name is allowed.
        writers = [
            subprocess.Popen(
                [*command, "to-json", "-o", target, path],
                stdout=subprocess.PIPE, stderr=subprocess.PIPE, stdin=subprocess.DEVNULL,
            )
            for path in (original, config)
        ]
        for writer in writers:
            streams = writer.communicate(timeout=30)
            count += 1
            require(writer.returncode == 0 and streams == (b"", b""), streams)
        updated = {"app": {**document["app"], "new": "-a b"}}
        require(json.loads(target.read_bytes()) in (document, updated), "torn concurrent output")
        expected = {config, bad, target, previous, original, snapshot}
        if os.name == "posix":
            for file in (config, target):
                require(file.stat().st_mode & 0o777 == 0o640, f"changed permissions: {file}")
        require(set(root.iterdir()) == expected, "unexpected temporary files")
    return count
