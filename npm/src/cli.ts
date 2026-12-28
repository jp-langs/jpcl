// cli.ts
// Copyright (c) 2026 Clove Twilight
// SPDX-License-Identifier: MIT

import * as fs from "node:fs";
import { parseArgs, type ParseArgsConfig } from "node:util";

import { JPConfig } from "./config.js";
import { ENCODING, JPError, loads } from "./core.js";
import { schemaResolver, writeAtomicSync } from "./files.js";
import { codecs, parseJson, toJson } from "./formats.js";
import { schemaPaths } from "./schema.js";
import { isPlainObject, type JPObject } from "./values.js";
import { writeTyped, type StringifyOptions } from "./writer.js";
import { version } from "./version.js";

/** Where the CLI reads and writes; swapped out in tests. */
export interface CliIO {
  stdout(text: string): void;
  stderr(text: string): void;
  readStdin(): string;
}

function readText(path: string | 0): string {
  const bytes = fs.readFileSync(path);
  try {
    return new TextDecoder("utf-8", { fatal: true }).decode(bytes);
  } catch {
    throw new JPError(`${path || "<stdin>"}: invalid UTF-8`);
  }
}

const processIO: CliIO = {
  stdout: (text) => void process.stdout.write(text),
  stderr: (text) => void process.stderr.write(text),
  readStdin: () => readText(0),
};

type Values = Record<string, string | boolean | undefined>;

interface Command {
  help: string;
  usage: string;
  options: NonNullable<ParseArgsConfig["options"]>;
  /** Positional names; a trailing `...` marks one-or-more. */
  positionals: string[];
  run(values: Values, positionals: string[], io: CliIO): number;
}

class UsageError extends Error {}

const FORMAT_OPTIONS = {
  indent: { type: "string" },
  width: { type: "string" },
  "sort-keys": { type: "boolean" },
} as const;

const FORMAT_HELP = `  --indent N      spaces per level (default 2)
  --width N       column budget for inline arrays (default 88)
  --sort-keys     sort keys alphabetically`;

const POINTER = { pointer: { type: "boolean" } } as const;

// Command-line arguments cannot contain NUL. Use it internally as the
// JPConfig path separator so decoded pointer segments can contain dots.
function decodePath(path: string, pointer: boolean): string {
  if (pointer && (!path.startsWith("/") || /~(?![01])/.test(path))) {
    throw new UsageError("invalid JSON pointer");
  }
  const parts = pointer ? path.slice(1).split("/") : path.split(".");
  if (parts.some(part => !part)) throw new UsageError("empty path component");
  if (!pointer) return parts.join("\0");
  return parts.map(part => part.replaceAll("~1", "/").replaceAll("~0", "~")).join("\0");
}

function listKeys(root: unknown, recursive: boolean): string[] {
  if (!isPlainObject(root)) throw new JPError("keys requires an object");
  const result: string[] = [];
  function visit(object: Record<string, unknown>, prefix: string): void {
    const keys = Object.keys(object).sort((left, right) =>
      Buffer.compare(Buffer.from(left), Buffer.from(right))
    );
    for (const key of keys) {
      const path = recursive ? prefix + key.replace(/[.\\]/g, "\\$&") : key;
      result.push(path);
      const child = object[key];
      if (recursive && isPlainObject(child)) visit(child, path + ".");
    }
  }
  visit(root, "");
  return result;
}

function valueType(value: unknown): string {
  if (value === null) return "null";
  if (Array.isArray(value)) return "array";
  if (typeof value === "bigint") return "integer";
  if (typeof value === "number") return "float";
  return typeof value;
}

const COMMANDS: Record<string, Command> = {
  check: {
    help: "validate .jp files (alias: validate)",
    usage: `usage: jpcli check [-q | --json] files...

  -q, --quiet     only report errors
  --json          write one JSON result per input`,
    options: {
      quiet: { type: "boolean", short: "q" },
      json: { type: "boolean" },
    },
    positionals: ["files..."],
    run(values, files, io) {
      if (values.quiet && values.json) throw new UsageError("choose either --quiet or --json");
      let failures = 0;
      for (const file of files) {
        let failure: string | undefined;
        try {
          read(file, io);
        } catch (error) {
          failures++;
          failure = error instanceof Error ? error.message : String(error);
        }
        if (values.json) {
          const result = {
            file,
            valid: failure === undefined,
            error: failure,
          };
          io.stdout(JSON.stringify(result) + "\n");
        } else if (failure !== undefined) {
          io.stderr(failure + "\n");
        } else if (!values.quiet) {
          io.stdout(`ok  ${file}\n`);
        }
      }
      return failures ? 1 : 0;
    },
  },

  fmt: {
    help: "reformat .jp files (alias: format)",
    usage: `usage: jpcli fmt [-w] [--indent N] [--width N] [--sort-keys] files...

  -w, --write     rewrite files in place (removes comments)
${FORMAT_HELP}`,
    options: { write: { type: "boolean", short: "w" }, ...FORMAT_OPTIONS },
    positionals: ["files..."],
    run(values, files, io) {
      if (values.write && files.includes("-")) throw new UsageError("cannot rewrite stdin");
      const format = formatOptions(values);
      let failures = 0;
      for (const path of files) {
        let data: JPObject;
        let text: string;
        try {
          data = read(path, io);
          text = writeTyped(data, format);
        } catch (error) {
          failures++;
          report(error, io);
          continue;
        }
        if (values.write && path !== "-") {
          if (fs.lstatSync(path).isSymbolicLink()) throw new JPError("cannot rewrite symlink");
          if (fs.readFileSync(path, ENCODING) === text) continue;
          writeAtomicSync(path, text);
          io.stderr(`reformatted ${path}\n`);
        } else {
          io.stdout(text);
        }
      }
      return failures ? 1 : 0;
    },
  },

  keys: {
    help: "list object keys in UTF-8 order",
    usage: "usage: jpcli keys [--json] [-r|--recursive] [--pointer] file [path]",
    options: {
      ...POINTER,
      json: { type: "boolean" },
      recursive: { type: "boolean", short: "r" },
    },
    positionals: ["file", "path?"],
    run(values, [file, path], io) {
      const root = read(file!, io);
      const target = path === undefined ? root : new JPConfig(root).getPath(path, undefined, "\0");
      if (target === undefined) throw new JPError("no such path");
      const keys = listKeys(target, !!values.recursive);
      if (values.json) io.stdout(JSON.stringify(keys) + "\n");
      else {
        for (const key of keys) {
          io.stdout(key.replaceAll("\r", "\\r").replaceAll("\n", "\\n") + "\n");
        }
      }
      return 0;
    },
  },

  type: {
    help: "show the JPCL type of a value",
    usage: "usage: jpcli type [--pointer] file path",
    options: POINTER,
    positionals: ["file", "path"],
    run(_values, [file, path], io) {
      const config = new JPConfig(read(file!, io));
      const value = config.getPath(path!, undefined, "\0");
      if (value === undefined) throw new JPError("no such path");
      io.stdout(valueType(value) + "\n");
      return 0;
    },
  },

  has: {
    help: "silently test a dotted path (0 present, 1 missing)",
    usage: "usage: jpcli has [--pointer] file path\nSilent. Exit 0 if present, 1 if missing.",
    options: POINTER,
    positionals: ["file", "path"],
    run(_values, [file, path], io) {
      const config = new JPConfig(read(file!, io));
      return config.getPath(path!, undefined, "\0") === undefined ? 1 : 0;
    },
  },

  get: {
    help: "print one value by dotted path",
    usage: `usage: jpcli get [--pointer] [-r] file path

  path            e.g. SERVER_ID.config.disabled_users
  -r, --raw       print strings unquoted`,
    options: { ...POINTER, raw: { type: "boolean", short: "r" } },
    positionals: ["file", "path"],
    run(values, [file, path], io) {
      let config: JPConfig;
      try {
        config = new JPConfig(read(file!, io));
      } catch (error) {
        report(error, io);
        return 1;
      }
      const missing = Symbol();
      const value = config.getPath(path!, missing, "\0");
      if (value === missing) {
        io.stderr(`no such path: ${path!.replaceAll("\0", ".")}\n`);
        return 1;
      }
      io.stdout(`${typeof value === "string" && values.raw ? value : toJson(value, 2)}\n`);
      return 0;
    },
  },

  set: {
    help: "set a dotted path (prints the updated document by default)",
    usage: `usage: jpcli set [--pointer] [-w] [-r] file path value

  value           JSON literal, e.g. true, 42 or '"hello"'
  -r, --raw       treat value as literal text
  -w, --write     replace file (removes comments)`,
    options: {
      ...POINTER,
      write: { type: "boolean", short: "w" },
      raw: { type: "boolean", short: "r" },
    },
    positionals: ["file", "path", "value"],
    run(values, [file, path, input], io) {
      if (values.write && file === "-") throw new UsageError("cannot rewrite stdin");
      const config = new JPConfig(read(file!, io));
      config.setPath(path!, values.raw ? input : parseJson(input!), "\0");
      const text = writeTyped(config.data);
      if (schemaPaths.has(config.data)) parseInput(file!, text);
      if (values.write) writeAtomicSync(file!, text);
      else io.stdout(text);
      return 0;
    },
  },
};

for (const [name, codec] of Object.entries(codecs)) {
  const label = name.toUpperCase();
  const outputOption = { type: "string", short: "o" } as const;
  COMMANDS[`to-${name}`] = {
    help: `convert .jp to ${label}`,
    usage: `usage: jpcli to-${name} [-o OUTPUT] [--indent N] file`,
    options: {
      output: outputOption,
      indent: { type: "string" },
    },
    positionals: ["file"],
    run(values, [file], io) {
      const indent = integer(values, "indent", 2);
      output(values, codec.encode(read(file!, io), indent), io);
      return 0;
    },
  };
  COMMANDS[`from-${name}`] = {
    help: `convert ${label} to .jp`,
    usage: `usage: jpcli from-${name} [-o OUTPUT] [--indent N] [--width N] [--sort-keys] file
${FORMAT_HELP}`,
    options: {
      output: outputOption,
      ...FORMAT_OPTIONS,
    },
    positionals: ["file"],
    run(values, [file], io) {
      const format = formatOptions(values);
      const raw = file === "-" ? io.readStdin() : readText(file!);
      if (name === "toml") {
        format.default = value => value instanceof Date ? value.toISOString() : value;
      }
      const data = codec.decode(raw);
      if (!isPlainObject(data)) throw new JPError("the top level must be an object");
      output(values, writeTyped(data, format), io);
      return 0;
    },
  };
}

const NAMES = Object.keys(COMMANDS);

const MAIN_USAGE = `usage: jpcli [-h] [--version] {${NAMES.join(",")}} ...

Work with .jp configuration files.

commands:
${NAMES.map((name) => `  ${name.padEnd(12)}${COMMANDS[name]!.help}`).join("\n")}

options:
  -h, --help      show this help message and exit
  --pointer       use /segments with ~0 and ~1 escapes for path arguments
  --version       show the version and exit
  -o, --output    conversion destination (use - for stdout)
`;

/**
 * Run the `jpcl` command with `argv` (without the `node` and script entries)
 * and return the exit code: `0` on success, `1` when a file fails, `2` for
 * invalid usage.
 */
export function main(argv: readonly string[] = process.argv.slice(2), io: CliIO = processIO, program = "jpcl"): number {
  const [requestedName, ...rest] = argv;
  let name = requestedName;
  if (name === "format") name = "fmt";
  if (name === "validate") name = "check";
  if (name === undefined) {
    io.stderr(`${MAIN_USAGE.split("\n")[0]}\n${program}: error: a command is required\n`);
    return 2;
  }
  if (name === "-h" || name === "--help") {
    io.stdout(MAIN_USAGE.replace("jpcli", program));
    return 0;
  }
  if (name === "--version") {
    io.stdout(`${program} ${version}\n`);
    return 0;
  }

  const command = Object.hasOwn(COMMANDS, name) ? COMMANDS[name] : undefined;
  if (command === undefined) {
    io.stderr(
      `${MAIN_USAGE.split("\n")[0]}\n${program}: error: invalid command '${name}' (choose from ${NAMES.join(", ")})\n`,
    );
    return 2;
  }

  try {
    // Protect a negative JSON value from option parsing without converting it.
    if (name === "set" && !rest.includes("--") && /^-\d/.test(rest.at(-1) ?? "")) {
      rest.splice(-1, 0, "--");
    }
    const { values, positionals } = parseArgs({
      args: rest,
      options: { ...command.options, help: { type: "boolean", short: "h" } },
      allowPositionals: true,
      strict: true,
    });
    if (values.help) {
      io.stdout(`${command.usage.replace("jpcli", program)}\n`);
      return 0;
    }
    checkPositionals(command, positionals);
    const options: Values = values;
    if (command.options.pointer && positionals[1] !== undefined) {
      positionals[1] = decodePath(positionals[1], !!options.pointer);
    }
    if (typeof options.output === "string") {
      checkOutput(positionals[0]!, options.output);
    }
    return command.run(values, positionals, io);
  } catch (error) {
    const known =
      error instanceof UsageError ||
      (error as { code?: string }).code?.startsWith("ERR_PARSE_ARGS") === true;
    if (!known) {
      io.stderr(`${(error as Error).message}\n`);
      return 1;
    }
    io.stderr(`${command.usage.split("\n")[0]}\n${program} ${name}: error: ${(error as Error).message}\n`);
    return 2;
  }
}

function checkPositionals(command: Command, given: string[]): void {
  const variadic = command.positionals.at(-1)?.endsWith("...") ?? false;
  const required = command.positionals.filter(key => !key.endsWith("?")).length;
  const names = command.positionals.map((p) => p.replace("...", ""));
  if (given.length < required) {
    throw new UsageError(`the following arguments are required: ${names.slice(given.length, required).join(", ")}`);
  }
  if (!variadic && given.length > command.positionals.length) {
    throw new UsageError(`unrecognized arguments: ${given.slice(command.positionals.length).join(" ")}`);
  }
}

function integer(values: Values, name: string, fallback: number): number {
  const raw = values[name];
  if (raw === undefined) return fallback;
  if (typeof raw !== "string" || !/^\d+$/.test(raw)) {
    throw new UsageError(`argument --${name}: invalid non-negative int value: '${String(raw)}'`);
  }
  return Number(raw);
}

function formatOptions(values: Values): StringifyOptions {
  return {
    indent: integer(values, "indent", 2),
    width: integer(values, "width", 88),
    sortKeys: values["sort-keys"] === true,
  };
}

/** Load a `.jp` file, or stdin when `path` is `-`. */
function read(path: string, io: CliIO): JPObject {
  return parseInput(path, path === "-" ? io.readStdin() : readText(path));
}

function parseInput(path: string, text: string): JPObject {
  return loads(text, {
    resolveSchema: schemaResolver(path),
    filename: path === "-" ? "<stdin>" : path,
    integers: "bigint",
  });
}

function checkOutput(input: string, output: string): void {
  if (!output) throw new UsageError("empty output path");
  if (input === "-" || output === "-") return;
  const source = fs.statSync(input, { bigint: true });
  const target = fs.statSync(output, {
    bigint: true,
    throwIfNoEntry: false,
  });
  if (target && source.dev === target.dev && source.ino === target.ino) {
    throw new UsageError("input and output must be different files");
  }
}

function output(values: Values, text: string, io: CliIO): void {
  if (typeof values.output === "string" && values.output !== "-") writeAtomicSync(values.output, text);
  else io.stdout(text);
}

/** Print an expected failure (bad document, unreadable file); rethrow bugs. */
function report(error: unknown, io: CliIO): void {
  const expected =
    error instanceof JPError ||
    typeof (error as { code?: unknown } | null)?.code === "string";
  if (!expected) throw error;
  io.stderr(`${(error as Error).message}\n`);
}
