// src/app/formats.rs
// Copyright (c) 2026 Clove Twilight
// SPDX-License-Identifier: MIT

use super::{Cli, CliError, Flags};
use serde_json::Value;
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
    let json = jpcl::to_json(&root, 0);
    let data: Value = serde_json::from_str(&json)?;
    // Reject numbers outside the interchange representation.
    if jpcl::from_json(&data.to_string())? != root {
        return Err("value cannot be converted without loss".into());
    }
    match command {
        "to-yaml" => Ok(serde_yaml_ng::to_string(&data)?),
        "to-toml" => Ok(toml::to_string_pretty(&data)?),
        _ => to_ini(&data),
    }
}

fn import(command: &str, bytes: &[u8]) -> ResultText {
    let text = std::str::from_utf8(bytes)?;
    let data: Value = match command {
        "from-yaml" => serde_yaml_ng::from_str(text)?,
        "from-toml" => toml::from_str(text)?,
        _ => {
            let mut data = Value::Object(Default::default());
            for (section, entries) in &ini::Ini::load_from_str_opt(
                text,
                ini::ParseOption {
                    enabled_quote: false,
                    enabled_escape: false,
                    ..Default::default()
                },
            )? {
                let target = match section {
                    Some(name) => &mut data[name],
                    None => &mut data,
                };
                if target.is_null() {
                    *target = Value::Object(Default::default());
                }
                let map = target
                    .as_object_mut()
                    .ok_or("INI section conflicts with key")?;
                for (key, raw) in entries {
                    let value =
                        serde_json::from_str(raw).unwrap_or_else(|_| Value::String(raw.into()));
                    if map.insert(key.into(), value).is_some() {
                        return Err("duplicate INI key".into());
                    }
                }
            }
            data
        }
    };
    let jpcl::Value::Object(root) = jpcl::from_json(&data.to_string())? else {
        return Err("expected an object at the top level".into());
    };
    Ok(jpcl::stringify(&root, &Default::default()))
}

fn to_ini(data: &Value) -> ResultText {
    let mut output = String::new();
    let entries = data.as_object().unwrap();
    for (key, value) in entries {
        if !value.is_object() {
            append(&mut output, key, value)?;
        }
    }
    for (section, value) in entries {
        if let Some(map) = value.as_object() {
            validate(section)?;
            output.push_str(&format!("[{section}]\n"));
            for (key, field) in map {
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
    output.push_str(&format!("{key}={value}\n"));
    Ok(())
}
