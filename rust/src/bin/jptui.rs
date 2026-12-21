// src/bin/jptui.rs
// Copyright (c) 2026 Clove Twilight
// SPDX-License-Identifier: MIT

#[path = "../app/mod.rs"]
mod app;

fn main() -> std::process::ExitCode {
    app::run()
}
