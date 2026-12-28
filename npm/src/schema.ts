// schema.ts
// Copyright (c) 2026 Clove Twilight
// SPDX-License-Identifier: MIT

import { JPError } from "./errors.js";
import { isPlainObject, type JPObject, type JPValue } from "./values.js";

export class JPSchemaError extends JPError {
  override name = "JPSchemaError";
}

export const sectionNames = new WeakMap<object, Set<string>>();
export const schemaPaths = new WeakMap<object, string>();

// JS numbers alone cannot distinguish 1 from 1.0 after loading.
export const floatKeys = new WeakMap<object, Set<string>>();

export function copyMetadata(source: object, target: object): void {
  const sections = sectionNames.get(source);
  if (sections) sectionNames.set(target, sections);
  const path = schemaPaths.get(source);
  if (path) schemaPaths.set(target, path);
  const keys = floatKeys.get(source);
  if (keys) floatKeys.set(target, keys);
}

export interface SchemaSyntax {
  optional: WeakMap<JPObject, Set<string>>;
  section?: JPObject;
}

type Check = (value: JPValue, path: string) => void;

const types = [
  "any",
  "string",
  "integer",
  "float",
  "number",
  "boolean",
  "null",
  "array",
  "object",
];

function kind(value: JPValue): string {
  if (value === null) return "null";
  if (Array.isArray(value)) return "array";
  if (typeof value === "bigint") return "integer";
  if (typeof value === "number") return "float";
  return typeof value;
}

function child(path: string, key: string): string {
  return path + "/" + key.replaceAll("~", "~0").replaceAll("/", "~1");
}

/** Compile all rules before checking data, including absent optional fields. */
export function compileSchema(
  fields: JPObject,
  source: string,
  document: string,
  syntax: SchemaSyntax,
  headers: Map<string, boolean>,
): Check {
  function invalid(path: string, reason: string): never {
    throw new JPSchemaError(`${source}: ${path}: ${reason}`);
  }

  function mismatch(path: string, reason: string): never {
    throw new JPSchemaError(`${document}: ${path}: ${reason} (schema ${source})`);
  }

  function objectRules(fields: JPObject, path: string, section?: Check): Check {
    const optionalKeys = syntax.optional.get(fields);
    const checks = Object.entries(fields).map(([key, rule]) => ({
      key,
      optional: optionalKeys?.has(key) || (isPlainObject(rule) && rule.optional === true),
      check: compile(rule, child(path, key)),
    }));

    return (value, location) => {
      if (!isPlainObject(value)) return mismatch(location, "expected object");
      for (const { key, optional, check } of checks) {
        const field = child(location, key);
        if (Object.hasOwn(value, key)) check(value[key]!, field);
        else if (!optional) mismatch(field, "missing required field");
      }
      for (const key of Object.keys(value)) {
        const field = child(location, key);
        if (section && headers.has(key)) {
          if (!headers.get(key)) mismatch(field, "expected a string section name");
          section(value[key]!, field);
        } else if (!Object.hasOwn(fields, key)) {
          mismatch(field, "unknown field");
        }
      }
    };
  }

  function compile(rule: JPValue, path: string, item = false): Check {
    if (isPlainObject(rule) && !Object.hasOwn(rule, "type")) {
      return objectRules(rule, path);
    }
    const options: JPObject = isPlainObject(rule) ? rule : { type: rule };
    if (syntax.optional.has(options)) invalid(path, "only fields can be optional");
    const type = options.type;
    if (typeof type !== "string" || !types.includes(type)) {
      return invalid(path, "expected a known schema type");
    }

    const allowed = new Set(["type", "nullable"]);
    if (!item) allowed.add("optional");
    if (type === "array") allowed.add("items");
    if (type === "object") allowed.add("fields");

    const numeric = ["integer", "float", "number"].includes(type);
    if (numeric) {
      allowed.add("min");
      allowed.add("max");
    }

    for (const [key, value] of Object.entries(options)) {
      if (!allowed.has(key)) invalid(path, `unexpected option ${key}`);
      if (["optional", "nullable"].includes(key) && typeof value !== "boolean") {
        invalid(path, `${key} must be boolean`);
      }
    }

    const { min, max } = options;
    for (const bound of [min, max]) {
      if (bound !== undefined && typeof bound !== "bigint" && !Number.isFinite(bound)) {
        invalid(path, "bounds must be finite numbers");
      }
    }
    const lower = min as number | bigint | undefined;
    const upper = max as number | bigint | undefined;
    if (lower !== undefined && upper !== undefined && lower > upper) {
      invalid(path, "min exceeds max");
    }

    const items = options.items === undefined ? undefined : compile(options.items, path + "/items", true);
    let nested: Check | undefined;
    if (options.fields !== undefined) {
      if (!isPlainObject(options.fields)) return invalid(path, "fields must be an object");
      nested = objectRules(options.fields, path + "/fields");
    }

    return (value, location) => {
      if (value === null && options.nullable) return;
      const actual = kind(value);
      const number = typeof value === "number" || typeof value === "bigint";
      if (type !== "any" && actual !== type && !(type === "number" && number)) {
        mismatch(location, `expected ${type}, got ${actual}`);
      }
      if (number && lower !== undefined && !(value >= lower)) mismatch(location, `minimum is ${lower}`);
      if (number && upper !== undefined && !(value <= upper)) mismatch(location, `maximum is ${upper}`);
      if (items && Array.isArray(value)) {
        value.forEach((entry, index) => items(entry, location + "/" + index));
      }
      nested?.(value, location);
    };
  }

  const section = syntax.section && objectRules(syntax.section, "[string]");
  return objectRules(fields, "", section);
}
