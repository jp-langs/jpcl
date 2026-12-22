// src/app/tui.rs
// Copyright (c) 2026 Clove Twilight
// SPDX-License-Identifier: MIT

use super::Cli;
use crossterm::{
    cursor,
    event::{self, Event, KeyCode, KeyEventKind, KeyModifiers},
    execute,
    style::{Color, ResetColor, SetBackgroundColor, SetForegroundColor},
    terminal::{self, Clear, ClearType, EnterAlternateScreen, LeaveAlternateScreen},
};
use std::io::{self, IsTerminal, Write};

struct Screen;
impl Drop for Screen {
    fn drop(&mut self) {
        let _ = execute!(io::stdout(), ResetColor, cursor::Show, LeaveAlternateScreen);
        let _ = terminal::disable_raw_mode();
    }
}

fn draw(title: &str, lines: &[String], selected: usize, hint: &str) -> io::Result<()> {
    let mut out = io::stdout();
    let (width, height) = terminal::size()?;
    let visible = usize::from(height.saturating_sub(5));
    let start = (selected + 1).saturating_sub(visible);
    let clean = |line: &str| {
        line.chars()
            .filter(|ch| !ch.is_control())
            .take(usize::from(width.saturating_sub(4)))
            .collect::<String>()
    };
    execute!(
        out,
        SetBackgroundColor(Color::DarkBlue),
        SetForegroundColor(Color::White),
        Clear(ClearType::All),
        cursor::MoveTo(0, 0)
    )?;
    write!(out, "  {}\r\n\r\n", clean(&format!("JPCL   /   {title}")))?;
    for (index, line) in lines.iter().enumerate().skip(start).take(visible) {
        if selected == index {
            execute!(
                out,
                SetBackgroundColor(Color::Grey),
                SetForegroundColor(Color::Black)
            )?;
        }
        write!(out, "  {}  ", clean(line))?;
        execute!(
            out,
            SetBackgroundColor(Color::DarkBlue),
            SetForegroundColor(Color::White)
        )?;
        write!(out, "\r\n")?;
    }
    execute!(out, cursor::MoveTo(0, height.saturating_sub(2)))?;
    write!(out, "  {}", clean(hint))?;
    out.flush()
}

fn key() -> io::Result<KeyCode> {
    match event::read()? {
        Event::Key(key) if key.kind != KeyEventKind::Release => {
            if key.modifiers.contains(KeyModifiers::CONTROL) && key.code == KeyCode::Char('c') {
                return Err(io::ErrorKind::Interrupted.into());
            }
            Ok(key.code)
        }
        _ => Ok(KeyCode::Null),
    }
}

fn input(label: &str) -> io::Result<Option<String>> {
    let mut text = String::new();
    loop {
        draw(
            label,
            &[format!("{text}▏")],
            0,
            "Enter  Continue    Esc  Cancel",
        )?;
        match key()? {
            KeyCode::Esc => return Ok(None),
            KeyCode::Enter if !text.is_empty() => return Ok(Some(text)),
            KeyCode::Char(ch) => text.push(ch),
            KeyCode::Backspace => {
                text.pop();
            }
            _ => {}
        }
    }
}

fn preview(command: &str) -> io::Result<()> {
    let Some(file) = input(&format!("{command} / Input file"))? else {
        return Ok(());
    };
    let mut args = vec![
        command.into(),
        "--".into(),
        if file == "-" { "./-".into() } else { file },
    ];
    if matches!(command, "get" | "has" | "set") {
        let Some(path) = input("Dotted path")? else {
            return Ok(());
        };
        args.push(path);
    }
    if command == "set" {
        let Some(value) = input("New value (JSON)")? else {
            return Ok(());
        };
        args.push(value);
    }
    let mut out = Vec::new();
    let mut errors = Vec::new();
    let status = Cli {
        stdout: &mut out,
        stderr: &mut errors,
        stdin: &mut || Ok(Vec::new()),
    }
    .run(&args)?;
    if command == "has" && errors.is_empty() {
        let message = if status == 0 {
            "Path exists"
        } else {
            "Path missing"
        };
        draw("Check path", &[message.into()], 0, "Enter  Back")?;
        key()?;
        return Ok(());
    }
    let content = String::from_utf8_lossy(if status == 0 { &out } else { &errors });
    let lines: Vec<_> = content.lines().map(str::to_owned).collect();
    let mut row = 0;
    let mut title = if status == 0 { "Preview" } else { "Error" }.to_owned();
    loop {
        draw(
            &title,
            &lines,
            row,
            if status == 0 {
                "↑↓  Scroll    S  Save as    Esc  Back"
            } else {
                "Esc  Back"
            },
        )?;
        match key()? {
            KeyCode::Esc | KeyCode::Enter => return Ok(()),
            KeyCode::Down if row + 1 < lines.len() => row += 1,
            KeyCode::Up => row = row.saturating_sub(1),
            KeyCode::Char('s') if status == 0 => {
                let Some(path) = input("Output file")? else {
                    continue;
                };
                let target = std::path::Path::new(&path);
                if target.exists() {
                    draw(
                        "Replace existing file? Comments will be lost.",
                        std::slice::from_ref(&path),
                        0,
                        "Y  Replace    Any other key  Cancel",
                    )?;
                    if key()? != KeyCode::Char('y') {
                        continue;
                    }
                }
                title = match jpcl::write_atomic(target, &out) {
                    Ok(()) => format!("Saved {path}"),
                    Err(error) => format!("Save failed: {error}"),
                };
            }
            _ => {}
        }
    }
}

pub(super) fn run(cli: &mut Cli, args: &[String]) -> io::Result<u8> {
    if !args.is_empty() {
        writeln!(cli.stdout, "usage: jptui")?;
        return Ok(
            if args.len() == 1 && matches!(args[0].as_str(), "-h" | "--help") {
                0
            } else {
                2
            },
        );
    }
    if !io::stdin().is_terminal() || !io::stdout().is_terminal() {
        return Err(io::Error::other("jptui requires a terminal"));
    }
    terminal::enable_raw_mode()?;
    let _screen = Screen;
    execute!(io::stdout(), EnterAlternateScreen, cursor::Hide)?;
    match menu() {
        Err(error) if error.kind() == io::ErrorKind::Interrupted => Ok(0),
        result => result,
    }
}

fn menu() -> io::Result<u8> {
    let commands: Vec<_> = super::commands()
        .into_iter()
        .filter(|command| !matches!(command.name, "keys" | "type"))
        .collect();
    let mut labels: Vec<_> = commands
        .iter()
        .map(|command| match command.name {
            "fmt" => "Format document".to_owned(),
            "check" => "Validate document".to_owned(),
            "has" => "Check path".to_owned(),
            "get" => "Look up value".to_owned(),
            "set" => "Edit value".to_owned(),
            name => name
                .replace("to-", "JPCL → ")
                .replace("from-", "JPCL ← ")
                .to_uppercase(),
        })
        .collect();
    labels.push("Quit".into());
    let mut selected = 0;
    loop {
        draw(
            "Configuration tools",
            &labels,
            selected,
            "↑↓  Navigate    Enter  Select    Esc  Quit",
        )?;
        match key()? {
            KeyCode::Esc | KeyCode::Char('q') => return Ok(0),
            KeyCode::Up | KeyCode::BackTab => {
                selected = (selected + labels.len() - 1) % labels.len()
            }
            KeyCode::Down | KeyCode::Tab => selected = (selected + 1) % labels.len(),
            KeyCode::Enter if selected == commands.len() => return Ok(0),
            KeyCode::Enter => preview(commands[selected].name)?,
            _ => {}
        }
    }
}
