#!/usr/bin/env node
// tui.ts
// Copyright (c) 2026 Clove Twilight
// SPDX-License-Identifier: MIT

import { existsSync, realpathSync, writeFileSync } from "node:fs";
import { emitKeypressEvents, type Key } from "node:readline";

import { main } from "./cli.js";
import { codecs } from "./formats.js";
import { writeAtomicSync } from "./files.js";
import { version } from "./version.js";

const actions = new Map([
  ["check", "Validate"],
  ["fmt", "Format"],
  ["get", "Look up a value"],
  ["set", "Set a JSON value"],
  ["raw", "Set a literal string"],
]);
for (const format of Object.keys(codecs)) {
  actions.set(`to-${format}`, `JPCL → ${format.toUpperCase()}`);
  actions.set(`from-${format}`, `${format.toUpperCase()} → JPCL`);
}
actions.set("quit", "Quit");

const stdin = process.stdin;
const stdout = process.stdout;
const menu = [...actions.keys()];
const clean = (text: string) => text.replace(/\p{Cc}/gu, " ");

type Screen = "menu" | "form" | "preview" | "save" | "overwrite";

function runTui() {
  let screen: Screen = "menu";
  let selected = 0;
  let field = 0;
  let fields: string[] = [];
  let answers = [""];
  let scroll = 0;
  let preview = "";
  let message = "";
  let canSave = false;
  let target = "";
  const command = () => menu[selected]!;
  const title = () => actions.get(command())!;
  const height = () => Math.max(1, stdout.rows - 8);
  const width = () => Math.max(10, Math.min(76, stdout.columns - 8));

  function draw() {
    const size = width();
    const rows = height();
    let heading = title();
    let footer = "Tab / ↑↓ Move   Enter Accept   Esc Back";
    let active = -1;
    let lines: string[];

    switch (screen) {
      case "menu":
        heading = "Configuration tools";
        active = selected;
        lines = [...actions.values()];
        footer = "↑↓ Move   Enter Select   Q Quit";
        break;
      case "form":
        active = field;
        lines = fields.map((label, index) =>
          label + "   " + (answers[index] ?? "").slice(-Math.max(1, size - label.length - 8))
          + (index === field ? "▏" : ""));
        break;
      case "preview":
        lines = preview.split("\n").flatMap(line => {
          const safe = clean(line);
          const wrapped = [];
          for (let start = 0; start < safe.length; start += size - 4) {
            wrapped.push(safe.slice(start, start + size - 4));
          }
          return wrapped.length ? wrapped : [""];
        });
        scroll = Math.min(Math.max(0, scroll), Math.max(0, lines.length - rows));
        footer = "↑↓ Scroll   Esc Back" + (canSave ? "   S Save as" : "");
        break;
      case "save":
        heading = "Save as";
        lines = [target.slice(5 - size) + "▏"];
        active = 0;
        footer = "Enter Save   Ctrl+U Clear   Esc Cancel";
        break;
      case "overwrite":
        heading = "Replace existing file?";
        lines = [target, "Comments and original formatting will be lost."];
        footer = "Y Replace   Any other key Cancel";
        break;
    }

    const offset = active < 0 ? (screen === "preview" ? scroll : 0) : Math.max(0, active - rows + 1);
    const margin = " ".repeat(Math.max(0, Math.floor((stdout.columns - size) / 2)));
    const panel: string[] = [];
    function row(text: string, style = "30;47") {
      panel.push(margin + "\x1b[" + style + "m" + clean(text).slice(0, size).padEnd(size) + "\x1b[0m");
    }
    row("  JPCL   │   " + heading, "1;97;44");
    row("");
    for (let index = offset; index < offset + rows; index++) {
      const focus = index === active;
      row((focus ? " › " : "   ") + (lines[index] ?? ""), focus ? "1;97;41" : "30;47");
    }
    row("  " + message);
    row("  " + footer, "1;97;44");
    stdout.write("\x1b[H\x1b[2J\r\n" + panel.join("\r\n"));
  }

  function execute() {
    const [file, ...args] = answers;
    const flags = command() === "raw" ? ["set", "--raw"] : [command()];
    preview = "";
    scroll = 0;
    const status = main([...flags, "--", file === "-" ? "./-" : file!, ...args], {
      readStdin: () => "",
      stdout: text => { preview += text; },
      stderr: text => { preview += text; },
    });
    canSave = status === 0 && command() !== "check";
    message = status ? "Error" : "";
    screen = "preview";
  }

  function save(replace: boolean) {
    if (!replace && existsSync(target)) {
      screen = "overwrite";
      return;
    }
    try {
      if (replace) writeAtomicSync(realpathSync(target), preview);
      else writeFileSync(target, preview, {
        flag: "wx",
        mode: 0o600,
      });
      message = "Saved " + target;
    } catch (error) {
      message = (error as Error).message;
    }
    screen = "preview";
  }

  function handle(text: string | undefined, key: Key) {
    const name = key.name;
    const accept = name === "return" || name === "enter";
    const back = name === "escape";
    const step = name === "up" || (name === "tab" && key.shift) ? -1
      : name === "down" || name === "tab" ? 1 : 0;
    message = "";
    if (key.ctrl && name === "c") return close();

    if (screen === "menu") {
      if (back || name === "q" || (accept && command() === "quit")) return close();
      selected = (selected + step + menu.length) % menu.length;
      if (accept) {
        fields = ["File"];
        if (["get", "set", "raw"].includes(command())) fields.push("Dotted path");
        if (command() === "set") fields.push("JSON value");
        if (command() === "raw") fields.push("Text");
        answers = fields.map((_, index) => index === 0 ? answers[0]! : "");
        field = 0;
        screen = "form";
      }
    } else if (screen === "preview") {
      scroll += step;
      if (name === "pagedown") scroll += height();
      if (name === "pageup") scroll -= height();
      if (back || accept || name === "q") screen = "menu";
      if (canSave && name === "s") {
        target = ["fmt", "set", "raw"].includes(command()) ? answers[0]! : "";
        screen = "save";
      }
    } else if (screen === "overwrite") {
      if (name === "y") save(true);
      else screen = "preview";
    } else if (back) {
      screen = screen === "save" ? "preview" : "menu";
    } else if (accept) {
      if (screen === "save") {
        if (target) save(false);
      } else if (field + 1 < fields.length) {
        field++;
      } else if (!answers[0]) {
        field = 0;
        message = "Enter a file path";
      } else {
        execute();
      }
    } else if (step && screen === "form") {
      field = (field + step + fields.length) % fields.length;
    } else {
      let value = screen === "save" ? target : answers[field]!;
      if (key.ctrl && name === "u") value = "";
      else if (name === "backspace") value = [...value].slice(0, -1).join("");
      else if (text && !key.ctrl && !key.meta && !/\p{Cc}/u.test(text)) value += text;
      if (screen === "save") target = value;
      else answers[field] = value;
    }
    draw();
  }

  function close() {
    stdin.off("keypress", handle);
    stdout.off("resize", draw);
    stdin.setRawMode(false);
    stdin.pause();
    stdout.write("\x1b[0m\x1b[?25h\x1b[?1049l");
    process.off("exit", close);
    process.off("SIGTERM", close);
    process.off("SIGINT", close);
  }

  emitKeypressEvents(stdin);
  process.once("exit", close);
  process.once("SIGTERM", close);
  process.once("SIGINT", close);
  stdin.setRawMode(true);
  stdin.on("keypress", handle);
  stdout.on("resize", draw);
  stdout.write("\x1b[?1049h\x1b[?25l");
  draw();
}

const args = process.argv.slice(2);
if (args.length === 1 && args[0] === "--version") {
  console.log("jptui " + version);
} else if (args.length === 1 && ["-h", "--help"].includes(args[0]!)) {
  console.log("usage: jptui\nOpen the interactive JPCL configuration tools.");
} else if (args.length || !stdin.isTTY || !stdout.isTTY) {
  console.error("usage: jptui (requires an interactive terminal)");
  process.exitCode = 2;
} else {
  runTui();
}
