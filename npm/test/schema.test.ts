// schema.test.ts
// Copyright (c) 2026 Clove Twilight
// SPDX-License-Identifier: MIT

import { afterEach, expect, test } from "bun:test";
import * as fs from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

import { main } from "../src/cli.js";
import { dumps, JPConfig, JPSchemaError, load, loads, loadSync } from "../src/index.js";

const schema = `
port: {type: integer, min: 1, max: 65535}
hosts: {type: array, items: {type: object, fields: {name: string}}}
note: {type: string, optional: true, nullable: true}
`;
const document = `~~ deployment
~schema: ./rules.jp
port: 443
hosts: [{name: example}]
`;

function parse(text: string, rules = schema) {
  return loads(text, { resolveSchema: () => rules });
}

test("a directive is metadata, quoted keys remain ordinary data", () => {
  const data = parse(document + "note: null");
  expect(data).toEqual({
    port: 443,
    hosts: [{ name: "example" }],
    note: null,
  });
  expect(parse(dumps(data))).toEqual(data);
  expect(loads('"~schema": ordinary')).toEqual({ "~schema": "ordinary" });
  expect(loads("~schemaVersion: 1")).toEqual({ "~schemaVersion": 1 });
  expect(() => loads(document)).toThrow("resolveSchema");
  expect(() => parse("~schema: 42")).toThrow("schema path");
  expect(() => parse(document + "~schema: ./rules.jp")).toThrow("once");
  expect(() => parse("x: 1\n" + document)).toThrow("at the start");
});

test("strict recursive checks report the affected path", () => {
  expect(() => parse(document.replace("443", "443.0"))).toThrow("/port: expected integer");
  expect(() => parse(document.replace("443", "65536"))).toThrow("maximum");
  expect(() => parse(document.replace("example", "true"))).toThrow("/hosts/0/name");
  expect(() => parse(document.replace("name: example", ""))).toThrow("missing required");
  expect(() => parse(document + "constructor: 1")).toThrow("unknown field");
  expect(() => parse(document.replace("443", "null"))).toThrow(JPSchemaError);
});

test("schema definitions are checked even for missing fields and empty arrays", () => {
  const empty = "~schema: rules.jp\n";
  for (const rule of [
    "{type: typo, optional: true}",
    "{type: integer, min: 2, max: 1}",
    "{type: array, items: typo}",
    "{type: string, optional: yesplease}",
    "{type: boolean, min: 0}",
  ]) {
    expect(() => parse(empty, "x: " + rule)).toThrow(JPSchemaError);
  }
  expect(() => parse(empty, empty)).toThrow("~schema");
});

test("exact integer bounds and float tokens", () => {
  const rules = "id: {type: integer, min: 9007199254740993}\nratio: float";
  const text = "~schema: rules.jp\nid: 9007199254740993\nratio: 1.0";
  expect(parse(dumps(parse(text, rules)), rules).ratio).toBe(1);
  expect(parse(text, rules).id).toBe(9007199254740993n);
  expect(() => parse(text.replace("993", "992"), rules)).toThrow("minimum");
  expect(() => parse(text.replace("1.0", "1"), rules)).toThrow("expected float");
});

const folders: string[] = [];
function fixture() {
  const folder = fs.mkdtempSync(join(tmpdir(), "jpcl-schema-"));
  folders.push(folder);
  const file = join(folder, "config.jp");
  fs.writeFileSync(join(folder, "rules.jp"), schema);
  fs.writeFileSync(file, document);
  return file;
}

afterEach(() => {
  for (const folder of folders.splice(0)) fs.rmSync(folder, { recursive: true });
});

test("file loaders resolve relative to the config and preserve metadata through save", async () => {
  const file = fixture();
  expect((await load(file)).port).toBe(443);
  expect(loadSync(file, { integers: "bigint" }).port).toBe(443n);
  const config = await JPConfig.load(file);
  config.saveSync();
  expect(fs.readFileSync(file, "utf8")).toContain("~schema:");
  expect(loadSync(file).port).toBe(443);
  fs.writeFileSync(file, "~schema: ./missing.jp");
  expect(() => loadSync(file)).toThrow("cannot read schema");
  await expect(JPConfig.load(file, { missingOk: true })).rejects.toThrow("cannot read schema");
});

test("CLI preserves directives and rejects invalid edits without writing", () => {
  const file = fixture();
  let output = "";
  let errors = "";
  const io = {
    stdout(text: string) { output += text; },
    stderr(text: string) { errors += text; },
    readStdin() { return ""; },
  };
  expect(main(["fmt", "-w", file], io)).toBe(0);
  const formatted = fs.readFileSync(file, "utf8");
  expect(formatted).toContain("~schema:");
  expect(main(["set", "-w", file, "port", "0"], io)).toBe(1);
  expect(errors).toContain("/port");
  expect(fs.readFileSync(file, "utf8")).toBe(formatted);
  expect(main(["set", "-w", file, "port", "80"], io)).toBe(0);
  expect(loadSync(file).port).toBe(80);
  fs.writeFileSync(file, document.replace("443", "0"));
  expect(main(["validate", "--json", file], io)).toBe(1);
  expect(JSON.parse(output).error).toContain("/port");
});

const serviceRules = `
base-url: string
version: integer
port: integer
ip: string

[string]
location: string
permissions: {
  user: string
  group: string
}
settings?: {
  build-command: string
  restart-command: string
}
git-repo: string
git-branch: string
`;

const services = `
~schema: "./schema.jp"
base-url: "example.org"
version: 1
port: 3032
ip: 127.0.2.1

[clove-web]
location: "/srv/web"
permissions: {user: "web", group: "staff"}
settings: {
  build-command: "bun run build"
  restart-command: "systemctl restart web"
}
git-repo: "https://example.org/web"
git-branch: "main"

[clove-cdn]
location: "/cdn"
permissions: {user: "cdn", group: "staff"}
git-repo: "https://example.org/cdn"
git-branch: "main"
`;

test("every string section follows the same rules and may omit settings", () => {
  const data = parse(services, serviceRules);
  expect(parse(dumps(data), serviceRules)).toEqual(data);
  expect(() => parse(services.replace("restart-command:", "other:"), serviceRules))
    .toThrow("/clove-web/settings/restart-command");
  expect(() => parse(services.replace('"/cdn"', "false"), serviceRules))
    .toThrow("/clove-cdn/location");
  expect(() => parse(services.replace("port: 3032", "extra: 1"), serviceRules))
    .toThrow("/port");
});

test("string header rules distinguish quoted names and leave root objects intact", () => {
  const rules = "defaults: {enabled: boolean}\n[string]\nname: string";
  const text = '~schema: rules.jp\ndefaults: {enabled: true}\n["123"]\nname: service';
  const data = parse(text, rules);
  expect(parse(dumps(data), rules)).toEqual(data);
  for (const name of ["123", "false", "null"]) {
    expect(() => parse(text.replace('"123"', name), rules)).toThrow("string section name");
  }
  expect(() => parse(text.replace('["123"]\nname: service', 'other: {name: service}'), rules))
    .toThrow("unknown field");
});

test("optional keys may be absent but still enforce types when present", () => {
  const text = "~schema: rules.jp\n";
  const rules = "label?: string";
  expect(parse(text, rules)).toEqual({});
  expect(() => parse(text + "label: null", rules)).toThrow("/label");
  expect(() => parse(text, rules + "\nlabel: string")).toThrow("duplicate key");
  expect(parse(text + '"label?": hello', '"label?": string')).toEqual({ "label?": "hello" });
  expect(loads("label?: hello")).toEqual({ "label?": "hello" });
});
