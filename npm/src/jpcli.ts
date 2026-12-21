#!/usr/bin/env node
// jpcli.ts
// Copyright (c) 2026 Clove Twilight
// SPDX-License-Identifier: MIT

import { main } from "./cli.js";
process.exitCode = main(process.argv.slice(2), undefined, "jpcli");
