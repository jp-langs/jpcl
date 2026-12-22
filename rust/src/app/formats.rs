// src/app/formats.rs
// Copyright (c) 2026 Clove Twilight
// SPDX-License-Identifier: MIT

use super::{Cli, CliError, Flags};
use jpcl::{Object, Value};
use std::io::Error;

type ResultText = Result<String, Box<dyn std::error::Error>>;

pub(super) fn convert(
    cli: &mut Cli,
    flags: &Flags,
    path: &str,
    command: &str,
) -> Result<u8, CliError> {
    let result = if command.starts_with("to-") {
        let Some(root) = cli.read(path)? else {
            return Ok(1);
        };
        export(command, jpcl::Value::Object(root))
    } else {
        let Some(bytes) = cli.read_bytes(path)? else {
            return Ok(1);
        };
        import(command, &bytes)
    };
    match result {
        Ok(text) => Ok(cli.output(flags, &text)?),
        Err(error) => {
            writeln!(cli.stderr, "{error}")?;
            Ok(1)
        }
    }
}

fn export(command: &str, root: jpcl::Value) -> ResultText {
    if command == "to-ini" {
        return to_ini(&root);
    }
    // JSON is YAML 1.2 flow syntax and quotes all strings, including keys.
    if command == "to-yaml" {
        let output = jpcl::to_json(&root, 2);
        if super::yaml::decode(&output)? != root {
            return Err("value cannot be converted without loss".into());
        }
        return Ok(output + "\n");
    }
    let json = jpcl::to_json(&root, 0);
    let data: serde_json::Value = serde_json::from_str(&json)?;
    if jpcl::from_json(&data.to_string())? != root {
        return Err("value cannot be converted without loss".into());
    }
    Ok(toml::to_string_pretty(&data)?)
}

fn import(command: &str, bytes: &[u8]) -> ResultText {
    let text = std::str::from_utf8(bytes)?;
    let data = match command {
        "from-yaml" => super::yaml::decode(text)?,
        "from-toml" => {
            let data: serde_json::Value = toml::from_str(text)?;
            jpcl::from_json(&data.to_string())?
        }
        _ => {
            let mut data = Object::new();
            for (section, entries) in &ini::Ini::load_from_str_opt(
                text,
                ini::ParseOption {
                    enabled_quote: false,
                    enabled_escape: false,
                    ..Default::default()
                },
            )? {
                let mut map = Object::new();
                for (key, raw) in entries {
                    // Check JSON syntax without interpreting numbers. A valid
                    // JSON value outside JPCL's range must not become a string.
                    let value = if serde_json::from_str::<&serde_json::value::RawValue>(raw).is_ok()
                    {
                        jpcl::from_json(raw)?
                    } else {
                        Value::String(raw.into())
                    };
                    if map.insert(key, value).is_some() {
                        return Err("duplicate INI key".into());
                    }
                }
                if let Some(name) = section {
                    if data.insert(name, Value::Object(map)).is_some() {
                        return Err("duplicate INI section or conflicting key".into());
                    }
                } else {
                    data = map;
                }
            }
            Value::Object(data)
        }
    };
    let Value::Object(root) = data else {
        return Err("expected an object at the top level".into());
    };
    Ok(jpcl::stringify(&root, &Default::default()))
}

fn to_ini(data: &Value) -> ResultText {
    let mut output = String::new();
    let entries = data.as_object().unwrap();
    for (key, value) in entries.iter() {
        if value.as_object().is_none() {
            append(&mut output, key, value)?;
        }
    }
    for (section, value) in entries.iter() {
        if let Some(map) = value.as_object() {
            validate(section)?;
            output.push_str(&format!("[{section}]\n"));
            for (key, field) in map.iter() {
                append(&mut output, key, field)?;
            }
        }
    }
    Ok(output)
}

fn validate(key: &str) -> std::io::Result<()> {
    if key.trim().is_empty()
        || key.trim() != key
        || key.contains(['\n', '\r', '[', ']', '=', ':', ';', '#'])
    {
        return Err(Error::other(format!("invalid INI key: {key}")));
    }
    Ok(())
}

fn append(output: &mut String, key: &str, value: &Value) -> std::io::Result<()> {
    validate(key)?;
    let json = jpcl::to_json(value, 0).replace('\n', "");
    if jpcl::from_json(&json).as_ref() != Ok(value) {
        return Err(Error::other("value cannot be converted without loss"));
    }
    output.push_str(&format!("{key}={json}\n"));
    Ok(())
}
