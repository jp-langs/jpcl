// src/app/mod.rs
// Copyright (c) 2026 Clove Twilight
// SPDX-License-Identifier: MIT

//! Shared configuration commands.

use std::collections::HashMap;
use std::fs;
use std::io::{self, Read, Write};
use std::path::Path;
use std::process::ExitCode;

use jpcl::{Object, ParseOptions, StringifyOptions, Value};

mod formats;
mod tui;
mod yaml;

const PROGRAM: &str = env!("CARGO_BIN_NAME");

fn usage(text: &str) -> String {
    text.replacen("usage: jpcl ", &format!("usage: {PROGRAM} "), 1)
}

const MAIN_USAGE: &str =
    "usage: jpcl [-h] [--version] {check,validate,fmt,get,has,keys,type,set,to-FORMAT,from-FORMAT} ...

Work with .jp configuration files.

commands:
  check       validate .jp files (alias: validate, -q or --json)
  fmt         reformat .jp files (alias: format)
  get         print one value by dotted path
  keys        list object keys (--json, -r/--recursive)
  type        print the canonical JPCL type
  --pointer   use /key/subkey with ~0 and ~1 in path commands
  has         silently test a dotted path (0 present, 1 missing)
  to-json     convert .jp to JSON
  from-json   convert JSON to .jp
  set         set a dotted path to a JSON value (--raw for strings, -w to save)
  to-yaml / from-yaml
  to-toml / from-toml
  to-ini  / from-ini

Run jptui for the interactive editor.

options:
  -h, --help      show this help message and exit
  --version       show the version and exit
";

const FORMAT_HELP: &str = "  --indent N      spaces per level (default 2)
  --width N       column budget for inline arrays (default 88)
  --sort-keys     sort keys alphabetically";

struct Opt {
    long: &'static str,
    short: Option<char>,
    takes_value: bool,
}

const fn flag(long: &'static str, short: Option<char>) -> Opt {
    Opt {
        long,
        short,
        takes_value: false,
    }
}

const fn valued(long: &'static str, short: Option<char>) -> Opt {
    Opt {
        long,
        short,
        takes_value: true,
    }
}

type Run = fn(&mut Cli, &Flags, &[String]) -> Result<u8, CliError>;

struct Command {
    name: &'static str,
    usage: String,
    options: Vec<Opt>,
    // Positional names; a trailing `...` marks one or more
    positionals: &'static [&'static str],
    run: Run,
}

fn format_options() -> [Opt; 3] {
    [
        valued("indent", None),
        valued("width", None),
        flag("sort-keys", None),
    ]
}

fn commands() -> Vec<Command> {
    vec![
        Command {
            name: "set",
            usage: "usage: jpcl set [-w] [-r] file path value\n\n  -r, --raw       treat value as literal text instead of JSON\n  -w, --write     rewrite file in place (removes comments)".into(),
            options: vec![flag("pointer", None), flag("write", Some('w')), flag("raw", Some('r'))],
            positionals: &["file", "path", "value"],
            run: run_set,
        },
        Command {
            name: "check",
            usage: "usage: jpcl check [-q | --json] files...\n\n  -q, --quiet     only report errors\n  --json          one JSON result per file".into(),
            options: vec![flag("quiet", Some('q')), flag("json", None)],
            positionals: &["files..."],
            run: run_check,
        },
        Command {
            name: "fmt",
            usage: format!(
                "usage: jpcl fmt [-w] [--indent N] [--width N] [--sort-keys] files...\n\n  -w, --write     rewrite files in place (removes comments)\n{FORMAT_HELP}"
            ),
            options: [flag("write", Some('w'))].into_iter().chain(format_options()).collect(),
            positionals: &["files..."],
            run: run_fmt,
        },
        Command {
            name: "get",
            usage: "usage: jpcl get [-r] file path\n\n  path            e.g. SERVER_ID.config.disabled_users\n  -r, --raw       print strings unquoted".into(),
            options: vec![flag("pointer", None), flag("raw", Some('r'))],
            positionals: &["file", "path"],
            run: run_get,
        },
        Command {
            name: "has",
            usage: "usage: jpcl has file path".into(),
            options: vec![flag("pointer", None), ],
            positionals: &["file", "path"],
            run: run_has,
        },
        Command {
            name: "keys",
            usage: "usage: jpcl keys [--pointer] [--json] [-r|--recursive] file [path]".into(),
            options: vec![flag("pointer", None), flag("json", None), flag("recursive", Some('r'))],
            positionals: &["file", "path"],
            run: run_keys,
        },
        Command {
            name: "type",
            usage: "usage: jpcl type [--pointer] file path".into(),
            options: vec![flag("pointer", None)],
            positionals: &["file", "path"],
            run: run_type,
        },
        Command {
            name: "to-yaml",
            usage: "usage: jpcl to-yaml [-o OUTPUT] file".into(),
            options: vec![valued("output", Some('o'))],
            positionals: &["file"],
            run: |cli, flags, files| formats::convert(cli, flags, &files[0], "to-yaml"),
        },
        Command {
            name: "from-yaml",
            usage: "usage: jpcl from-yaml [-o OUTPUT] file".into(),
            options: vec![valued("output", Some('o'))],
            positionals: &["file"],
            run: |cli, flags, files| formats::convert(cli, flags, &files[0], "from-yaml"),
        },
        Command {
            name: "to-toml",
            usage: "usage: jpcl to-toml [-o OUTPUT] file".into(),
            options: vec![valued("output", Some('o'))],
            positionals: &["file"],
            run: |cli, flags, files| formats::convert(cli, flags, &files[0], "to-toml"),
        },
        Command {
            name: "from-toml",
            usage: "usage: jpcl from-toml [-o OUTPUT] file".into(),
            options: vec![valued("output", Some('o'))],
            positionals: &["file"],
            run: |cli, flags, files| formats::convert(cli, flags, &files[0], "from-toml"),
        },
        Command {
            name: "to-ini",
            usage: "usage: jpcl to-ini [-o OUTPUT] file".into(),
            options: vec![valued("output", Some('o'))],
            positionals: &["file"],
            run: |cli, flags, files| formats::convert(cli, flags, &files[0], "to-ini"),
        },
        Command {
            name: "from-ini",
            usage: "usage: jpcl from-ini [-o OUTPUT] file".into(),
            options: vec![valued("output", Some('o'))],
            positionals: &["file"],
            run: |cli, flags, files| formats::convert(cli, flags, &files[0], "from-ini"),
        },
        Command {
            name: "to-json",
            usage: "usage: jpcl to-json [-o OUTPUT] [--indent N] file\n\n  -o, --output    write to a file instead of stdout\n  --indent N      spaces per level (default 2)".into(),
            options: vec![valued("output", Some('o')), valued("indent", None)],
            positionals: &["file"],
            run: run_to_json,
        },
        Command {
            name: "from-json",
            usage: format!(
                "usage: jpcl from-json [-o OUTPUT] [--indent N] [--width N] [--sort-keys] file\n\n  -o, --output    write to a file instead of stdout\n{FORMAT_HELP}"
            ),
            options: [valued("output", Some('o'))].into_iter().chain(format_options()).collect(),
            positionals: &["file"],
            run: run_from_json,
        },
    ]
}

enum CliError {
    Usage(String),
    Io(io::Error),
}

impl From<io::Error> for CliError {
    fn from(error: io::Error) -> Self {
        CliError::Io(error)
    }
}

/// Parsed `--flag` values for one command, by long name.
#[derive(Default)]
struct Flags {
    map: HashMap<&'static str, Option<String>>,
}

impl Flags {
    fn has(&self, name: &str) -> bool {
        self.map.contains_key(name)
    }

    fn value(&self, name: &str) -> Option<&str> {
        self.map.get(name)?.as_deref()
    }

    fn integer(&self, name: &str, fallback: usize) -> Result<usize, CliError> {
        let Some(raw) = self.value(name) else {
            return Ok(fallback);
        };
        let digits_only = !raw.is_empty() && raw.bytes().all(|byte| byte.is_ascii_digit());

        match raw.parse() {
            Ok(number) if digits_only => Ok(number),
            _ => Err(CliError::Usage(format!(
                "argument --{name}: invalid non-negative int value: '{raw}'"
            ))),
        }
    }

    fn format(&self) -> Result<StringifyOptions, CliError> {
        Ok(StringifyOptions {
            indent: self.integer("indent", 2)?,
            width: self.integer("width", 88)?,
            sort_keys: self.has("sort-keys"),
            ensure_ascii: false,
        })
    }
}

struct Cli<'a> {
    stdout: &'a mut dyn Write,
    stderr: &'a mut dyn Write,
    stdin: &'a mut dyn FnMut() -> io::Result<Vec<u8>>,
}

fn first_line(text: &str) -> &str {
    text.lines().next().unwrap_or_default()
}

impl Cli<'_> {
    /// Exit code: 0 on success, 1 when a file fails, 2 for invalid usage.
    fn run(&mut self, argv: &[String]) -> io::Result<u8> {
        let Some(name) = argv.first() else {
            writeln!(
                self.stderr,
                "{}\n{PROGRAM}: error: a command is required",
                first_line(&usage(MAIN_USAGE))
            )?;
            return Ok(2);
        };

        match name.as_str() {
            "-h" | "--help" => {
                self.stdout.write_all(usage(MAIN_USAGE).as_bytes())?;
                return Ok(0);
            }
            "--version" => {
                writeln!(self.stdout, "{PROGRAM} {}", jpcl::VERSION)?;
                return Ok(0);
            }
            _ => {}
        }

        let name = match name.as_str() {
            "format" => "fmt",
            "validate" => "check",
            other => other,
        };
        let all = commands();
        let Some(command) = all.iter().find(|command| command.name == name) else {
            writeln!(
                self.stderr,
                "{}\n{PROGRAM}: error: invalid command '{name}'",
                first_line(&usage(MAIN_USAGE)),
            )?;
            return Ok(2);
        };

        let outcome = parse_args(command, &argv[1..]).and_then(|(flags, positionals)| {
            if flags.has("help") {
                writeln!(self.stdout, "{}", usage(&command.usage))?;
                return Ok(0);
            }

            check_positionals(command, &positionals)?;
            if let Some(target) = flags.value("output") {
                if target.is_empty() {
                    return Err(CliError::Usage("empty output path".into()));
                }
                let input = &positionals[0];
                if input != "-" && target != "-" && same_file(input, target) {
                    return Err(CliError::Usage("output must differ from input".into()));
                }
            }
            (command.run)(self, &flags, &positionals)
        });

        match outcome {
            Ok(code) => Ok(code),
            Err(CliError::Io(error)) => Err(error),
            Err(CliError::Usage(message)) => {
                writeln!(
                    self.stderr,
                    "{}\n{PROGRAM} {}: error: {message}",
                    first_line(&usage(&command.usage)),
                    command.name
                )?;
                Ok(2)
            }
        }
    }

    fn input(&mut self, path: &str) -> Result<Vec<u8>, String> {
        let bytes = if path == "-" {
            (self.stdin)()
        } else {
            fs::read(path)
        };
        bytes.map_err(|error| format!("{path}: cannot read file: {}", describe(&error)))
    }

    fn document(&mut self, path: &str) -> Result<Object, String> {
        let bytes = self.input(path)?;
        let filename = if path == "-" { "<stdin>" } else { path };
        jpcl::parse_bytes(&bytes, &ParseOptions::default())
            .map_err(|error| error.with_filename(filename).to_string())
    }

    fn report<T>(&mut self, result: Result<T, String>) -> io::Result<Option<T>> {
        match result {
            Ok(value) => Ok(Some(value)),
            Err(message) => {
                writeln!(self.stderr, "{message}")?;
                Ok(None)
            }
        }
    }

    fn read_bytes(&mut self, path: &str) -> io::Result<Option<Vec<u8>>> {
        let result = self.input(path);
        self.report(result)
    }

    fn read(&mut self, path: &str) -> io::Result<Option<Object>> {
        let result = self.document(path);
        self.report(result)
    }

    fn output(&mut self, flags: &Flags, text: &str) -> io::Result<u8> {
        let Some(path) = flags.value("output").filter(|name| *name != "-") else {
            self.stdout.write_all(text.as_bytes())?;
            return Ok(0);
        };

        if let Err(error) = jpcl::write_atomic(Path::new(path), text.as_bytes()) {
            writeln!(
                self.stderr,
                "{path}: cannot write file: {}",
                describe(&error)
            )?;
            return Ok(1);
        }

        Ok(0)
    }
}

#[cfg(unix)]
fn same_file(input: &str, target: &str) -> bool {
    use std::os::unix::fs::MetadataExt;

    match (fs::metadata(input), fs::metadata(target)) {
        (Ok(left), Ok(right)) => left.dev() == right.dev() && left.ino() == right.ino(),
        _ => input == target,
    }
}

#[cfg(not(unix))]
fn same_file(input: &str, target: &str) -> bool {
    match (fs::canonicalize(input), fs::canonicalize(target)) {
        (Ok(left), Ok(right)) => left == right,
        _ => input == target,
    }
}

fn describe(error: &io::Error) -> String {
    match error.kind() {
        io::ErrorKind::NotFound => "no such file or directory".into(),
        io::ErrorKind::PermissionDenied => "permission denied".into(),
        io::ErrorKind::IsADirectory => "is a directory".into(),
        _ => error.to_string(),
    }
}

fn find_option<'c>(
    command: &'c Command,
    long: Option<&str>,
    short: Option<char>,
) -> Option<&'c Opt> {
    const HELP: Opt = flag("help", Some('h'));

    if long == Some("help") || short == Some('h') {
        return Some(&HELP);
    }

    command.options.iter().find(|option| match long {
        Some(name) => option.long == name,
        None => short.is_some() && option.short == short,
    })
}

fn parse_args(command: &Command, argv: &[String]) -> Result<(Flags, Vec<String>), CliError> {
    let mut flags = Flags::default();
    let mut positionals = Vec::new();
    let mut options_done = false;
    let mut args = argv.iter();

    while let Some(arg) = args.next() {
        let negative_value = command.name == "set"
            && positionals.len() == 2
            && arg.starts_with('-')
            && arg.as_bytes().get(1).is_some_and(u8::is_ascii_digit);
        if options_done || negative_value || arg.len() < 2 || !arg.starts_with('-') {
            positionals.push(arg.clone());
            continue;
        }

        if arg == "--" {
            options_done = true;
            continue;
        }

        let (option, inline_value) = if let Some(body) = arg.strip_prefix("--") {
            let (name, value) = match body.split_once('=') {
                Some((name, value)) => (name, Some(value)),
                None => (body, None),
            };
            (find_option(command, Some(name), None), value)
        } else {
            let mut chars = arg[1..].chars();
            let short = chars.next();
            let single = chars.next().is_none();
            (
                if single {
                    find_option(command, None, short)
                } else {
                    None
                },
                None,
            )
        };
        let Some(option) = option else {
            return Err(CliError::Usage(format!("unrecognized arguments: {arg}")));
        };

        if !option.takes_value {
            if let Some(value) = inline_value {
                return Err(CliError::Usage(format!(
                    "argument --{}: ignored explicit argument '{value}'",
                    option.long
                )));
            }

            flags.map.insert(option.long, None);
            continue;
        }

        let value = match inline_value {
            Some(value) => value.to_string(),
            None => args.next().cloned().ok_or_else(|| {
                CliError::Usage(format!("argument --{}: expected one argument", option.long))
            })?,
        };
        flags.map.insert(option.long, Some(value));
    }

    Ok((flags, positionals))
}

fn check_positionals(command: &Command, given: &[String]) -> Result<(), CliError> {
    if command.name == "keys" && given.len() == 1 {
        return Ok(());
    }
    let names = command.positionals;
    let variadic = names.last().is_some_and(|name| name.ends_with("..."));

    if given.len() < names.len() {
        let missing: Vec<&str> = names[given.len()..]
            .iter()
            .map(|name| name.trim_end_matches('.'))
            .collect();
        return Err(CliError::Usage(format!(
            "the following arguments are required: {}",
            missing.join(", ")
        )));
    }

    if !variadic && given.len() > names.len() {
        return Err(CliError::Usage(format!(
            "unrecognized arguments: {}",
            given[names.len()..].join(" ")
        )));
    }

    Ok(())
}

// Commands

fn run_check(cli: &mut Cli, flags: &Flags, files: &[String]) -> Result<u8, CliError> {
    if flags.has("quiet") && flags.has("json") {
        return Err(CliError::Usage("--quiet conflicts with --json".into()));
    }
    let mut failures = 0;
    for path in files {
        let result = cli.document(path);
        failures += usize::from(result.is_err());
        if flags.has("json") {
            let mut record = serde_json::json!({
                "file": path,
                "valid": result.is_ok(),
            });
            if let Err(message) = result {
                record["error"] = message.into();
            }
            writeln!(cli.stdout, "{record}")?;
        } else if let Err(message) = result {
            writeln!(cli.stderr, "{message}")?;
        } else if !flags.has("quiet") {
            writeln!(cli.stdout, "ok  {path}")?;
        }
    }
    Ok(u8::from(failures > 0))
}

fn run_fmt(cli: &mut Cli, flags: &Flags, files: &[String]) -> Result<u8, CliError> {
    if flags.has("write") && files.iter().any(|path| path == "-") {
        return Err(CliError::Usage("cannot rewrite stdin".into()));
    }
    let format = flags.format()?;
    let mut failures = 0;

    for path in files {
        let Some(root) = cli.read(path)? else {
            failures += 1;
            continue;
        };
        let text = jpcl::stringify(&root, &format);

        if !flags.has("write") || path == "-" {
            cli.stdout.write_all(text.as_bytes())?;
            continue;
        }

        let Some(current) = cli.read_bytes(path)? else {
            failures += 1;
            continue;
        };

        if current == text.as_bytes() {
            continue;
        }

        if let Err(error) = jpcl::write_atomic(Path::new(path), text.as_bytes()) {
            writeln!(
                cli.stderr,
                "{path}: cannot write file: {}",
                describe(&error)
            )?;
            failures += 1;
            continue;
        }

        writeln!(cli.stderr, "reformatted {path}")?;
    }

    Ok(u8::from(failures > 0))
}

fn run_set(cli: &mut Cli, flags: &Flags, args: &[String]) -> Result<u8, CliError> {
    let file = &args[0];
    if flags.has("write") && file == "-" {
        return Err(CliError::Usage("cannot rewrite stdin".into()));
    }
    let decoded = path_parts(&args[1], flags)?;
    let Some(mut root) = cli.read(file)? else {
        return Ok(1);
    };
    let value = if flags.has("raw") {
        Value::String(args[2].clone())
    } else {
        match jpcl::from_json(&args[2]) {
            Ok(value) => value,
            Err(error) => {
                writeln!(cli.stderr, "{error}")?;
                return Ok(1);
            }
        }
    };

    let mut current = &mut root;
    let mut parts = decoded.iter().map(String::as_str).peekable();
    while let Some(key) = parts.next() {
        if parts.peek().is_none() {
            current.insert(key, value);
            break;
        }
        if matches!(current.get(key), None | Some(Value::Null)) {
            current.insert(key, Value::Object(Object::new()));
        }
        let Some(Value::Object(child)) = current.get_mut(key) else {
            writeln!(cli.stderr, "cannot descend into '{key}'")?;
            return Ok(1);
        };
        current = child;
    }
    let text = jpcl::stringify(&root, &flags.format()?);
    if flags.has("write") {
        jpcl::write_atomic(Path::new(file), text.as_bytes())?;
        return Ok(0);
    }
    Ok(cli.output(flags, &text)?)
}

fn path_parts(path: &str, flags: &Flags) -> Result<Vec<String>, CliError> {
    let pointer = flags.has("pointer");
    let (text, delimiter) = if pointer {
        (
            path.strip_prefix('/')
                .ok_or_else(|| CliError::Usage("expected /key".into()))?,
            '/',
        )
    } else {
        (path, '.')
    };
    text.split(delimiter)
        .map(|part| {
            if part.is_empty() {
                return Err(CliError::Usage("empty key in path".into()));
            }
            if !pointer {
                return Ok(part.to_owned());
            }
            if part
                .split('~')
                .skip(1)
                .any(|suffix| !suffix.starts_with(['0', '1']))
            {
                return Err(CliError::Usage("invalid pointer escape".into()));
            }
            Ok(part.replace("~1", "/").replace("~0", "~"))
        })
        .collect()
}

fn lookup<'a>(root: &'a Object, parts: &[String]) -> Option<&'a Value> {
    let mut value = root.get(parts.first()?)?;
    for part in &parts[1..] {
        value = value.as_object()?.get(part)?;
    }
    Some(value)
}

fn list_keys(object: &Object, prefix: &str, recursive: bool, result: &mut Vec<String>) {
    let mut entries: Vec<_> = object.iter().collect();
    entries.sort_by_key(|(key, _)| *key);
    for (key, value) in entries {
        if !recursive {
            result.push(key.to_string());
            continue;
        }
        let name = format!("{prefix}{}", key.replace('\\', "\\\\").replace('.', "\\."));
        result.push(name.clone());
        if let Value::Object(child) = value {
            list_keys(child, &format!("{name}."), true, result);
        }
    }
}

fn run_keys(cli: &mut Cli, flags: &Flags, args: &[String]) -> Result<u8, CliError> {
    let parts = args
        .get(1)
        .map(|path| path_parts(path, flags))
        .transpose()?;
    let Some(root) = cli.read(&args[0])? else {
        return Ok(1);
    };
    let object = if let Some(parts) = parts {
        let Some(Value::Object(object)) = lookup(&root, &parts) else {
            writeln!(cli.stderr, "expected object at {}", args[1])?;
            return Ok(1);
        };
        object
    } else {
        &root
    };
    let mut keys = Vec::new();
    list_keys(object, "", flags.has("recursive"), &mut keys);
    if flags.has("json") {
        writeln!(
            cli.stdout,
            "{}",
            serde_json::to_string(&keys).expect("string array")
        )?;
    } else {
        for key in keys {
            writeln!(
                cli.stdout,
                "{}",
                key.replace('\n', "\\n").replace('\r', "\\r")
            )?;
        }
    }
    Ok(0)
}

fn run_type(cli: &mut Cli, flags: &Flags, args: &[String]) -> Result<u8, CliError> {
    let parts = path_parts(&args[1], flags)?;
    let Some(root) = cli.read(&args[0])? else {
        return Ok(1);
    };
    let Some(value) = lookup(&root, &parts) else {
        writeln!(cli.stderr, "no such path: {}", args[1])?;
        return Ok(1);
    };
    writeln!(cli.stdout, "{}", type_name(value))?;
    Ok(0)
}

fn run_has(cli: &mut Cli, flags: &Flags, args: &[String]) -> Result<u8, CliError> {
    let parts = path_parts(&args[1], flags)?;
    let Some(root) = cli.read(&args[0])? else {
        return Ok(1);
    };
    Ok(u8::from(lookup(&root, &parts).is_none()))
}

fn run_get(cli: &mut Cli, flags: &Flags, positionals: &[String]) -> Result<u8, CliError> {
    let path = &positionals[1];
    let parts = path_parts(path, flags)?;
    let Some(root) = cli.read(&positionals[0])? else {
        return Ok(1);
    };
    let Some(value) = lookup(&root, &parts) else {
        writeln!(cli.stderr, "no such path: {path}")?;
        return Ok(1);
    };

    match value {
        Value::String(text) if flags.has("raw") => writeln!(cli.stdout, "{text}")?,
        _ => writeln!(cli.stdout, "{}", jpcl::to_json(value, 2))?,
    }

    Ok(0)
}

fn run_to_json(cli: &mut Cli, flags: &Flags, positionals: &[String]) -> Result<u8, CliError> {
    let indent = flags.integer("indent", 2)?;
    let Some(root) = cli.read(&positionals[0])? else {
        return Ok(1);
    };
    let json = jpcl::to_json(&Value::Object(root), indent) + "\n";
    Ok(cli.output(flags, &json)?)
}

fn run_from_json(cli: &mut Cli, flags: &Flags, positionals: &[String]) -> Result<u8, CliError> {
    let format = flags.format()?;
    let Some(bytes) = cli.read_bytes(&positionals[0])? else {
        return Ok(1);
    };
    let parsed = std::str::from_utf8(&bytes)
        .map_err(|_| "invalid JSON: not UTF-8".to_string())
        .and_then(jpcl::from_json);
    let root = match parsed {
        Ok(Value::Object(root)) => root,
        Ok(other) => {
            writeln!(
                cli.stderr,
                "the top level of a .jp document must be an object, got '{}'",
                type_name(&other),
            )?;
            return Ok(1);
        }
        Err(message) => {
            writeln!(cli.stderr, "{message}")?;
            return Ok(1);
        }
    };
    Ok(cli.output(flags, &jpcl::stringify(&root, &format))?)
}

fn type_name(value: &Value) -> &'static str {
    match value {
        Value::Null => "null",
        Value::Bool(_) => "boolean",
        Value::Integer(_) => "integer",
        Value::Float(_) => "float",
        Value::String(_) => "string",
        Value::Array(_) => "array",
        Value::Object(_) => "object",
    }
}

pub fn run() -> ExitCode {
    let argv: Vec<String> = std::env::args().skip(1).collect();
    let stdout = io::stdout();
    let stderr = io::stderr();
    let mut stdout = stdout.lock();
    let mut stderr = stderr.lock();
    let mut stdin = || {
        let mut bytes = Vec::new();
        io::stdin().read_to_end(&mut bytes)?;
        Ok(bytes)
    };
    let mut cli = Cli {
        stdout: &mut stdout,
        stderr: &mut stderr,
        stdin: &mut stdin,
    };
    let result = if PROGRAM == "jptui" {
        tui::run(&mut cli, &argv)
    } else if argv.first().is_some_and(|command| command == "tui") {
        tui::run(&mut cli, &argv[1..])
    } else {
        cli.run(&argv)
    };
    let code = match result {
        Ok(code) => code,
        // A closed stdout, as in `jpcl to-json file | head`, is not an error worth a panic
        Err(error) if error.kind() == io::ErrorKind::BrokenPipe => 0,
        Err(error) => {
            let _ = writeln!(io::stderr(), "{PROGRAM}: {error}");
            1
        }
    };
    ExitCode::from(code)
}

#[cfg(test)]
mod tests {
    use super::*;

    struct TestRun {
        code: u8,
        stdout: String,
        stderr: String,
    }

    fn run(argv: &[&str], input: &str) -> TestRun {
        let argv: Vec<String> = argv.iter().map(|arg| arg.to_string()).collect();
        let mut stdout = Vec::new();
        let mut stderr = Vec::new();
        let mut stdin = || Ok(input.as_bytes().to_vec());
        let code = Cli {
            stdout: &mut stdout,
            stderr: &mut stderr,
            stdin: &mut stdin,
        }
        .run(&argv)
        .unwrap();
        TestRun {
            code,
            stdout: String::from_utf8(stdout).unwrap(),
            stderr: String::from_utf8(stderr).unwrap(),
        }
    }

    #[test]
    fn check_reports_the_first_error_with_a_caret() {
        let result = run(&["check", "-"], "[s]\nprefix \"!\"\n");
        assert_eq!(result.code, 1);
        assert_eq!(
            result.stderr,
            "<stdin>:2:8: expected ':' after key 'prefix', found '\"'\n    prefix \"!\"\n           ^\n",
        );
    }

    #[test]
    fn fmt_prints_canonical_text() {
        let result = run(&["fmt", "--indent=4", "-"], "[s]\nk: {a: 1}\n");
        assert_eq!(result.code, 0);
        assert_eq!(result.stdout, "[s]\nk: {\n    a: 1\n}\n");
    }

    #[test]
    fn get_and_to_json() {
        assert_eq!(
            run(&["get", "-r", "-", "s.name"], "[s]\nname: hello\n").stdout,
            "hello\n"
        );
        let missing = run(&["get", "-", "s.nope"], "[s]\nname: hello\n");
        assert_eq!(
            (missing.code, missing.stderr.as_str()),
            (1, "no such path: s.nope\n")
        );
        assert_eq!(
            run(&["to-json", "-"], "a: [1]\n").stdout,
            "{\n  \"a\": [\n    1\n  ]\n}\n"
        );
    }

    #[test]
    fn from_json_keeps_big_integers_and_key_order() {
        let result = run(
            &["from-json", "-"],
            "{\"z\": 1, \"s\": {\"id\": 123456789012345678901234}}",
        );
        assert_eq!(result.stdout, "z: 1\n\n[s]\nid: 123456789012345678901234\n");
    }

    #[test]
    fn edit_and_convert() {
        let document = "[app]\nport: 80\nname: \"true\"\n";
        for format in ["ini", "toml", "yaml"] {
            let exported = run(&[&format!("to-{format}"), "-"], document);
            assert_eq!(exported.code, 0, "{}", exported.stderr);
            let imported = run(&[&format!("from-{format}"), "-"], &exported.stdout);
            assert_eq!(imported.stdout, document, "{}", imported.stderr);
        }
        assert_eq!(
            run(&["set", "-", "app.port", "90"], document).stdout,
            "[app]\nport: 90\nname: \"true\"\n"
        );
        assert_eq!(run(&["set", "-", "app.port.bad", "90"], document).code, 1);
        assert_eq!(run(&["from-toml", "-"], "[bad").code, 1);
    }

    #[test]
    fn usage_errors_exit_with_2() {
        assert_eq!(run(&[], "").code, 2);
        let bad = run(&["fmt", "--indent", "x", "-"], "");
        assert_eq!(bad.code, 2);
        assert_eq!(
            bad.stderr,
            "usage: jpcl fmt [-w] [--indent N] [--width N] [--sort-keys] files...\njpcl fmt: error: argument --indent: invalid non-negative int value: 'x'\n",
        );
        assert_eq!(
            run(&["get"], "").stderr,
            "usage: jpcl get [-r] file path\njpcl get: error: the following arguments are required: file, path\n",
        );
    }
}
