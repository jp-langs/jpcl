// formats.ts
// Copyright (c) 2026 Clove Twilight
// SPDX-License-Identifier: MIT

import * as toml from "smol-toml";
import * as yaml from "yaml";
import { isPlainObject, type JPObject } from "./values.js";
import { formatFinite } from "./writer.js";

/** `JSON.parse`, keeping integers beyond 2^53 exact as `bigint`. */
export function parseJson(text: string): unknown {
  const reviver = (_key: string, value: unknown, context?: { source?: string }) => {
    const source = context?.source;
    if (typeof value === "number" && !Number.isSafeInteger(value) && source && /^-?\d+$/.test(source)) {
      return BigInt(source);
    }
    return value;
  };
  return JSON.parse(text, reviver as (key: string, value: unknown) => unknown);
}

/**
 * Render a value as indented JSON. Unlike `JSON.stringify` this writes a
 * `bigint` as a plain integer and non-finite numbers as `NaN` / `Infinity`,
 * matching Python's `json.dumps`, so nothing a `.jp` file holds is lost.
 */
export function toJson(value: unknown, indent: number, level = 0): string {
  if (value === null || value === undefined) return "null";
  switch (typeof value) {
    case "bigint":
      return value.toString();
    case "number":
      if (Number.isNaN(value)) return "NaN";
      if (!Number.isFinite(value)) return value > 0 ? "Infinity" : "-Infinity";
      return formatFinite(value);
    case "boolean":
    case "string":
      return JSON.stringify(value);
  }
  const inner = `\n${" ".repeat(indent * (level + 1))}`;
  const outer = `\n${" ".repeat(indent * level)}`;
  if (Array.isArray(value)) {
    if (!value.length) return "[]";
    return `[${inner}${value.map((v) => toJson(v, indent, level + 1)).join(`,${inner}`)}${outer}]`;
  }
  const entries = Object.entries(value as object).filter(([, v]) => v !== undefined);
  if (!entries.length) return "{}";
  const body = entries.map(([k, v]) => `${JSON.stringify(k)}: ${toJson(v, indent, level + 1)}`);
  return `{${inner}${body.join(`,${inner}`)}${outer}}`;
}

function parseIni(text: string): Record<string, unknown> {
  const document = Object.create(null);
  let section = document;
  for (const [index, source] of text.split("\n").entries()) {
    const line = source.trim();
    if (!line || /^[;#]/.test(line)) continue;
    const header = /^\[([^\]]+)\]$/.exec(line);
    const separator = line.indexOf("=");
    const key = header ? header[1]!.trim() : line.slice(0, separator).trim();
    const parent = header ? document : section;
    if (!key || (!header && separator < 1) || Object.hasOwn(parent, key)) {
      throw new Error(`invalid or duplicate INI entry on line ${index + 1}`);
    }
    if (header) {
      section = document[key] = Object.create(null);
      continue;
    }
    const value = line.slice(separator + 1).trim();
    try {
      section[key] = parseJson(value);
    } catch {
      section[key] = value;
    }
  }
  return document;
}

function writeIni(data: JPObject): string {
  const root: string[] = [];
  const sections: string[] = [];
  function entry(key: string, value: unknown) {
    if (!key || key.trim() !== key || /^[;#\[]|[=\r\n]/.test(key)) {
      throw new Error(`invalid INI key: ${key}`);
    }
    return `${key}=${toJson(value, 0).replaceAll("\n", "")}`;
  }
  for (const [key, value] of Object.entries(data)) {
    if (!isPlainObject(value)) {
      root.push(entry(key, value));
      continue;
    }
    if (!key || key.trim() !== key || /[\]\r\n]/.test(key)) {
      throw new Error(`invalid INI section: ${key}`);
    }
    const lines = Object.entries(value).map(([name, item]) => entry(name, item));
    sections.push([`[${key}]`, ...lines].join("\n"));
  }
  return [root.join("\n"), ...sections].filter(Boolean).join("\n\n") + "\n";
}

function checkToml(value: unknown): void {
  if (value === null) throw new Error("TOML cannot represent null values");
  if (typeof value === "object") Object.values(value).forEach(checkToml);
}

interface Codec {
  encode(data: JPObject, indent: number): string;
  decode(text: string): unknown;
}

export const codecs: Record<string, Codec> = {
  json: {
    encode: (data, indent) => toJson(data, indent) + "\n",
    decode: parseJson,
  },
  yaml: {
    encode: (data, indent) => yaml.stringify(data, { indent }),
    decode: text => yaml.parse(text, { intAsBigInt: true }),
  },
  toml: {
    encode(data) {
      checkToml(data);
      return toml.stringify(data);
    },
    decode: text => toml.parse(text, { integersAsBigInt: "asNeeded" }),
  },
  ini: {
    encode: writeIni,
    decode: parseIni,
  },
};
