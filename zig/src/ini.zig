// ini.zig
// Copyright (c) 2026 Clove Twilight
// SPDX-License-Identifier: MIT

//! Portable INI with literal section names and JSON values.
const std = @import("std");
const jpcl = @import("jpcl");
const Allocator = std.mem.Allocator;

fn checkName(name: []const u8) !void {
    if (name.len == 0 or std.mem.indexOfAny(u8, name, "[];#=:\r\n") != null or
        std.mem.trim(u8, name, " \t").len != name.len) return error.InvalidIniName;
}

pub fn decode(gpa: Allocator, source: []const u8, comptime convert: anytype) !jpcl.Object {
    if (!std.unicode.utf8ValidateSlice(source)) return error.InvalidUtf8;
    var root: jpcl.Object = .empty;
    var current = &root;
    var lines = std.mem.splitScalar(u8, source, '\n');
    while (lines.next()) |raw| {
        const line = std.mem.trim(u8, raw, " \t\r");
        if (line.len == 0 or line[0] == ';' or line[0] == '#') continue;
        if (line[0] == '[') {
            if (line[line.len - 1] != ']') return error.InvalidIniHeader;
            const name = line[1 .. line.len - 1];
            try checkName(name);
            const entry = try root.getOrPut(gpa, name);
            if (entry.found_existing) return error.DuplicateIniSection;
            entry.value_ptr.* = .{ .object = .empty };
            current = &entry.value_ptr.object;
            continue;
        }
        const separator = std.mem.indexOfScalar(u8, line, '=') orelse return error.ExpectedIniAssignment;
        const key = std.mem.trimEnd(u8, line[0..separator], " \t");
        try checkName(key);
        if (current.contains(key)) return error.DuplicateIniKey;
        const value = std.mem.trimStart(u8, line[separator + 1 ..], " \t");
        const parsed: jpcl.Value = if (try std.json.validate(gpa, value))
            try convert(gpa, try std.json.parseFromSliceLeaky(std.json.Value, gpa, value, .{}))
        else
            .{ .string = value };
        try current.put(gpa, key, parsed);
    }
    return root;
}

fn writeEntry(gpa: Allocator, out: *std.ArrayList(u8), key: []const u8, value: jpcl.Value) !void {
    try checkName(key);
    const json = try jpcl.toJson(gpa, value, 0);
    if (!try std.json.validate(gpa, json)) return error.InvalidIniValue;
    try out.print(gpa, "{s}=", .{key});
    for (json) |char| {
        if (char != '\n') try out.append(gpa, char);
    }
    try out.append(gpa, '\n');
}

pub fn encode(gpa: Allocator, root: jpcl.Object) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    for (root.keys(), root.values()) |key, value| {
        if (value != .object) try writeEntry(gpa, &out, key, value);
    }
    for (root.keys(), root.values()) |section, child| {
        if (child != .object) continue;
        try checkName(section);
        try out.print(gpa, "[{s}]\n", .{section});
        for (child.object.keys(), child.object.values()) |key, value| {
            try writeEntry(gpa, &out, key, value);
        }
    }
    return out.items;
}
