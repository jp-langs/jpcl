# formats.py
# Copyright (c) 2026 Clove Twilight
# SPDX-License-Identifier: MIT

import configparser
import io
import json
import re
import tomllib
from datetime import date, time

import tomli_w
import yaml

FORMATS = ("json", "yaml", "ini", "toml")


class _DocumentLoader(yaml.SafeLoader):
    def compose_node(self, parent, index):
        if self.check_event(yaml.AliasEvent):
            raise ValueError("YAML aliases cannot be represented in JPCL")
        return super().compose_node(parent, index)


# YAML 1.2 writers can emit exponents without a decimal point or sign.
_DocumentLoader.add_implicit_resolver(
    "tag:yaml.org,2002:float",
    re.compile(r"^[-+]?(?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+)[eE][-+]?[0-9]+$"),
    list("-+0123456789."),
)


class _DocumentDumper(yaml.SafeDumper):
    def represent_str(self, value):
        return self.represent_scalar("tag:yaml.org,2002:str", value, style='"')


_DocumentDumper.add_representer(str, _DocumentDumper.represent_str)


def _ini() -> configparser.ConfigParser:
    parser = configparser.ConfigParser(
        interpolation=None,
        default_section=None,
        allow_unnamed_section=True,
    )
    parser.optionxform = str
    return parser


def _ini_value(text: str):
    try:
        return json.loads(text)
    except json.JSONDecodeError:
        return text


def _normalize(value, depth=0):
    if depth > 128:
        raise ValueError("Document too deeply nested")
    if isinstance(value, (date, time)):
        return value.isoformat()
    if isinstance(value, dict):
        if not all(isinstance(key, str) for key in value):
            raise ValueError("Keys must be strings")
        return {
            key: _normalize(child, depth + 1)
            for key, child in value.items()
        }
    if isinstance(value, list):
        return [_normalize(child, depth + 1) for child in value]
    return value


def decode(name: str, text: str):
    if name == "json":
        return json.loads(text)
    if name == "toml":
        return _normalize(tomllib.loads(text))
    if name == "yaml":
        return _normalize(yaml.load(text, Loader=_DocumentLoader))

    parser = _ini()
    parser.read_string(text)
    data = {}
    for section in parser.sections():
        entries = {
            key: _ini_value(value)
            for key, value in parser.items(section)
        }
        if section is configparser.UNNAMED_SECTION:
            data.update(entries)
        elif section in data:
            raise ValueError(f"INI section conflicts with root key: {section}")
        else:
            data[section] = entries
    return data


def encode(name: str, data: dict, indent: int) -> str:
    if name == "json":
        return json.dumps(data, indent=indent, ensure_ascii=False) + "\n"
    if name == "toml":
        return tomli_w.dumps(data, indent=indent)
    if name == "yaml":
        return yaml.dump(
            data,
            Dumper=_DocumentDumper,
            sort_keys=False,
            allow_unicode=True,
            indent=indent,
        )

    parser = _ini()
    parser.add_section(configparser.UNNAMED_SECTION)
    for section, entries in data.items():
        if not isinstance(entries, dict):
            parser.set(
                configparser.UNNAMED_SECTION,
                section,
                json.dumps(entries, ensure_ascii=False),
            )
            continue
        parser.add_section(section)
        for key, value in entries.items():
            parser.set(section, key, json.dumps(value, ensure_ascii=False))
    output = io.StringIO()
    parser.write(output)
    text = output.getvalue()
    if decode("ini", text) != data:
        raise ValueError("INI cannot represent these section names or keys")
    return text
