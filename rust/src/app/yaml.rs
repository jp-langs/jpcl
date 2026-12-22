// src/app/yaml.rs
// Copyright (c) 2026 Clove Twilight
// SPDX-License-Identifier: MIT

use jpcl::{Object, Value};
use yaml_rust2::parser::{Event, Parser};
use yaml_rust2::scanner::TScalarStyle;

type Result<T> = std::result::Result<T, Box<dyn std::error::Error>>;

// Resolve integer tokens before any YAML number conversion can round them.
fn scalar(text: String) -> Result<Value> {
    match text.as_str() {
        "" | "~" | "null" | "Null" | "NULL" => return Ok(Value::Null),
        "true" | "True" | "TRUE" => return Ok(Value::Bool(true)),
        "false" | "False" | "FALSE" => return Ok(Value::Bool(false)),
        _ => {}
    }

    let body = text.strip_prefix(['-', '+']).unwrap_or(&text);
    let (digits, base) = if let Some(hex) = body.strip_prefix("0x") {
        (hex, 16)
    } else if let Some(octal) = body.strip_prefix("0o") {
        (octal, 8)
    } else {
        (body, 10)
    };
    if !digits.is_empty() && digits.chars().all(|ch| ch.is_digit(base)) {
        let sign = if text.starts_with('-') { "-" } else { "" };
        let value = i128::from_str_radix(&format!("{sign}{digits}"), base)?;
        return Ok(Value::Integer(value));
    }
    if let Ok(float) = text.parse::<f64>() {
        if float.is_finite() {
            return Ok(Value::Float(float));
        }
    }
    Ok(Value::String(text))
}

fn read(parser: &mut Parser<std::str::Chars<'_>>, depth: usize) -> Result<Value> {
    if depth > jpcl::MAX_DEPTH + 1 {
        return Err("YAML nesting limit exceeded".into());
    }
    match parser.next_token()?.0 {
        Event::MappingStart(_, None) => {
            let mut object = Object::new();
            while parser.peek()?.0 != Event::MappingEnd {
                let Event::Scalar(key, _, _, None) = parser.next_token()?.0 else {
                    return Err("expected a scalar YAML key".into());
                };
                if object.insert(key, read(parser, depth + 1)?).is_some() {
                    return Err("duplicate YAML key".into());
                }
            }
            parser.next_token()?;
            Ok(Value::Object(object))
        }
        Event::SequenceStart(_, None) => {
            let mut array = Vec::new();
            while parser.peek()?.0 != Event::SequenceEnd {
                array.push(read(parser, depth + 1)?);
            }
            parser.next_token()?;
            Ok(Value::Array(array))
        }
        Event::Scalar(text, _, _, Some(tag)) if tag.handle == "tag:yaml.org,2002:" => {
            if tag.suffix == "str" {
                return Ok(Value::String(text));
            }
            match (tag.suffix.as_str(), scalar(text)?) {
                ("int", value @ Value::Integer(_))
                | ("float", value @ Value::Float(_))
                | ("bool", value @ Value::Bool(_))
                | ("null", value @ Value::Null) => Ok(value),
                _ => Err("invalid or unsupported YAML scalar tag".into()),
            }
        }
        Event::Scalar(text, TScalarStyle::Plain, _, None) => scalar(text),
        Event::Scalar(text, _, _, None) => Ok(Value::String(text)),
        _ => Err("unsupported YAML event, alias or tag".into()),
    }
}

pub(super) fn decode(text: &str) -> Result<Value> {
    let mut parser = Parser::new_from_str(text);
    if parser.next_token()?.0 != Event::StreamStart
        || parser.next_token()?.0 != Event::DocumentStart
    {
        return Err("missing YAML document".into());
    }
    let data = read(&mut parser, 0)?;
    if parser.next_token()?.0 != Event::DocumentEnd || parser.next_token()?.0 != Event::StreamEnd {
        return Err("expected a single YAML document".into());
    }
    Ok(data)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn explicit_integer_tags_are_checked_before_conversion() {
        let document = decode("id: !!int '12345678901234567890123456'").unwrap();
        let id = document.as_object().unwrap().get("id");
        assert_eq!(id, Some(&Value::Integer(12345678901234567890123456)));
        assert!(decode("id: !!int 1.5").is_err());
        assert!(decode("id: !!int 999999999999999999999999999999999999999999999").is_err());
    }
}
