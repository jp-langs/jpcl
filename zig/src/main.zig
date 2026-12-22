// main.zig
// Copyright (c) 2026 Clove Twilight
// SPDX-License-Identifier: MIT

//! Native JPCL command line.

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;

const jpcl = @import("jpcl");

pub fn main(init: std.process.Init) !u8 {
    const io = init.io;
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);

    var stdout_buffer: [4096]u8 = undefined;
    var stdout_file = Io.File.stdout().writer(io, &stdout_buffer);
    var stderr_buffer: [1024]u8 = undefined;
    var stderr_file = Io.File.stderr().writer(io, &stderr_buffer);

    var cli: Cli = .{
        .gpa = arena,
        .io = io,
        .stdout = &stdout_file.interface,
        .stderr = &stderr_file.interface,
        .stdin = readStdin,
    };
    const code = try cli.run(args[1..]);
    try cli.stdout.flush();
    try cli.stderr.flush();
    return code;
}

fn readStdin(gpa: Allocator, io: Io) ![]u8 {
    var buffer: [4096]u8 = undefined;
    var reader = Io.File.stdin().readerStreaming(io, &buffer);
    return reader.interface.allocRemaining(gpa, .limited(jpcl.max_file_size));
}

const main_usage =
    \\usage: jpcl [-h] [--version] {check,validate,fmt,get,has,type,keys,set,to-json,from-json,to-ini,from-ini} ...
    \\
    \\Work with .jp configuration files.
    \\
    \\commands:
    \\  check       validate .jp files (alias: validate, --json for JSON Lines)
    \\  fmt         reformat .jp files (alias: format)
    \\  get         print one value by dotted path
    \\  has         silent path test (0 present, 1 missing)
    \\  type        print the value type
    \\  keys        list object keys
    \\  set         set a path to a JSON value
    \\  to-ini      convert .jp to INI
    \\  from-ini    convert INI to .jp
    \\  to-json     convert .jp to JSON
    \\  from-json   convert JSON to .jp
    \\
    \\options:
    \\  -h, --help      show this help message and exit
    \\  --version       show the version and exit
    \\
;

const format_help =
    \\  --indent N      spaces per level (default 2)
    \\  --width N       column budget for inline arrays (default 88)
    \\  --sort-keys     sort keys alphabetically
;

const Option = struct {
    long: []const u8,
    short: ?u8 = null,
    takes_value: bool = false,
};

const format_options = [_]Option{
    .{ .long = "indent", .takes_value = true },
    .{ .long = "width", .takes_value = true },
    .{ .long = "sort-keys" },
};

const Handler = *const fn (*Cli, *const Flags, []const []const u8) anyerror!u8;

const Command = struct {
    name: []const u8,
    usage: []const u8,
    options: []const Option,
    /// Positional names; a trailing `...` marks one or more.
    positionals: []const []const u8,
    run: Handler,
};

const commands = [_]Command{
    .{
        .name = "check",
        .usage =
        \\usage: jpcl check [-q | --json] files...
        \\
        \\  -q, --quiet     only report errors
        \\  --json          emit one JSON result per file
        ,
        .options = &.{ .{ .long = "quiet", .short = 'q' }, .{ .long = "json" } },
        .positionals = &.{"files..."},
        .run = runCheck,
    },
    .{
        .name = "fmt",
        .usage = "usage: jpcl fmt [-w] [--indent N] [--width N] [--sort-keys] files...\n\n" ++
            "  -w, --write     rewrite files in place (removes comments)\n" ++ format_help,
        .options = &([_]Option{.{ .long = "write", .short = 'w' }} ++ format_options),
        .positionals = &.{"files..."},
        .run = runFmt,
    },
    .{
        .name = "get",
        .usage =
        \\usage: jpcl get [-r] file path
        \\
        \\  --pointer       use an object pointer
        \\  path            e.g. SERVER_ID.config.disabled_users
        \\  -r, --raw       print strings unquoted
        ,
        .options = &.{ .{ .long = "raw", .short = 'r' }, .{ .long = "pointer" } },
        .positionals = &.{ "file", "path" },
        .run = inspect(.get),
    },
    .{
        .name = "has",
        .usage = "usage: jpcl has [--pointer] file path\nSilent path test (0 present, 1 missing).",
        .options = &.{.{ .long = "pointer" }},
        .positionals = &.{ "file", "path" },
        .run = inspect(.has),
    },
    .{
        .name = "type",
        .usage = "usage: jpcl type [--pointer] file path",
        .options = &.{.{ .long = "pointer" }},
        .positionals = &.{ "file", "path" },
        .run = inspect(.type),
    },
    .{
        .name = "keys",
        .usage = "usage: jpcl keys [--json] [-r|--recursive] [--pointer] file [path]",
        .options = &.{ .{ .long = "pointer" }, .{ .long = "json" }, .{ .long = "recursive", .short = 'r' } },
        .positionals = &.{ "file", "path" },
        .run = inspect(.keys),
    },
    .{
        .name = "set",
        .usage = "usage: jpcl set [--pointer] [-w|--write] [-r|--raw] file path value",
        .options = &.{ .{ .long = "pointer" }, .{ .long = "write", .short = 'w' }, .{ .long = "raw", .short = 'r' } },
        .positionals = &.{ "file", "path", "value" },
        .run = runSet,
    },
    .{
        .name = "to-ini",
        .usage = "usage: jpcl to-ini [-o|--output OUTPUT] file",
        .options = &.{.{ .long = "output", .short = 'o', .takes_value = true }},
        .positionals = &.{"file"},
        .run = runToIni,
    },
    .{
        .name = "from-ini",
        .usage = "usage: jpcl from-ini [-o|--output OUTPUT] file",
        .options = &.{.{ .long = "output", .short = 'o', .takes_value = true }},
        .positionals = &.{"file"},
        .run = runFromIni,
    },
    .{
        .name = "to-json",
        .usage =
        \\usage: jpcl to-json [-o OUTPUT] [--indent N] file
        \\
        \\  -o, --output    write to a file instead of stdout
        \\  --indent N      spaces per level (default 2)
        ,
        .options = &.{
            .{ .long = "output", .short = 'o', .takes_value = true },
            .{ .long = "indent", .takes_value = true },
        },
        .positionals = &.{"file"},
        .run = runToJson,
    },
    .{
        .name = "from-json",
        .usage = "usage: jpcl from-json [-o OUTPUT] [--indent N] [--width N] [--sort-keys] file\n\n" ++
            "  -o, --output    write to a file instead of stdout\n" ++ format_help,
        .options = &([_]Option{.{ .long = "output", .short = 'o', .takes_value = true }} ++ format_options),
        .positionals = &.{"file"},
        .run = runFromJson,
    },
};

/// Parsed `--flag` values for one command, by long name.
const Flags = struct {
    map: std.StringHashMapUnmanaged(?[]const u8) = .empty,

    fn has(self: *const Flags, name: []const u8) bool {
        return self.map.contains(name);
    }

    fn value(self: *const Flags, name: []const u8) ?[]const u8 {
        return self.map.get(name) orelse null;
    }

    fn integer(self: *const Flags, name: []const u8, fallback: usize) UsageError!usize {
        const raw = self.value(name) orelse return fallback;
        const parsed = std.fmt.parseUnsigned(usize, raw, 10) catch null;
        const all_digits = raw.len > 0 and for (raw) |char| {
            if (!std.ascii.isDigit(char)) break false;
        } else true;
        if (parsed == null or !all_digits) {
            return usageFail("argument --{s}: invalid non-negative int value: '{s}'", .{ name, raw });
        }
        return parsed.?;
    }

    fn format(self: *const Flags) UsageError!jpcl.StringifyOptions {
        return .{
            .indent = try self.integer("indent", 2),
            .width = try self.integer("width", 88),
            .sort_keys = self.has("sort-keys"),
        };
    }
};

const UsageError = error{Usage};

// The message for the UsageError being raised; the CLI is single-threaded
var usage_buffer: [512]u8 = undefined;
var usage_message: []const u8 = "";

fn usageFail(comptime format: []const u8, args: anytype) UsageError {
    usage_message = std.fmt.bufPrint(&usage_buffer, format, args) catch "invalid arguments";
    return error.Usage;
}

const Cli = struct {
    gpa: Allocator,
    io: Io,
    stdout: *Io.Writer,
    stderr: *Io.Writer,
    stdin: *const fn (gpa: Allocator, io: Io) anyerror![]u8,

    /// Exit code: 0 on success, 1 when a file fails, 2 for invalid usage.
    pub fn run(self: *Cli, argv: []const []const u8) !u8 {
        const first_line = comptime main_usage[0..std.mem.indexOfScalar(u8, main_usage, '\n').?];
        if (argv.len == 0) {
            try self.stderr.print("{s}\njpcl: error: a command is required\n", .{first_line});
            return 2;
        }
        const name = if (std.mem.eql(u8, argv[0], "format")) "fmt" else if (std.mem.eql(u8, argv[0], "validate")) "check" else argv[0];
        if (std.mem.eql(u8, name, "-h") or std.mem.eql(u8, name, "--help")) {
            try self.stdout.writeAll(main_usage);
            return 0;
        }
        if (std.mem.eql(u8, name, "--version")) {
            try self.stdout.print("jpcl {s}\n", .{jpcl.version});
            return 0;
        }

        const command = for (&commands) |*command| {
            if (std.mem.eql(u8, command.name, name)) break command;
        } else {
            try self.stderr.print(
                "{s}\njpcl: error: invalid command '{s}' (choose from check, validate, fmt, get, has, type, keys, set, to-json, from-json, to-ini, from-ini)\n",
                .{ first_line, name },
            );
            return 2;
        };

        var flags: Flags = .{};
        var positionals: std.ArrayList([]const u8) = .empty;
        parseArgs(self.gpa, command, argv[1..], &flags, &positionals) catch |err| switch (err) {
            error.Usage => return self.usageError(command),
            else => |other| return other,
        };
        if (flags.has("help")) {
            try self.stdout.print("{s}\n", .{command.usage});
            return 0;
        }
        checkPositionals(command, positionals.items) catch return self.usageError(command);
        return command.run(self, &flags, positionals.items) catch |err| switch (err) {
            error.Usage => self.usageError(command),
            else => |other| other,
        };
    }

    fn usageError(self: *Cli, command: *const Command) !u8 {
        const first_line = command.usage[0 .. std.mem.indexOfScalar(u8, command.usage, '\n') orelse command.usage.len];
        try self.stderr.print("{s}\njpcl {s}: error: {s}\n", .{ first_line, command.name, usage_message });
        return 2;
    }

    /// Read a file, or stdin when `path` is `-`. Null means it failed and was reported.
    fn readText(self: *Cli, path: []const u8) !?[]const u8 {
        if (std.mem.eql(u8, path, "-")) return self.stdin(self.gpa, self.io) catch |err| {
            try self.stderr.print("<stdin>: {s}\n", .{describeFileError(err)});
            return null;
        };
        return Io.Dir.cwd().readFileAlloc(self.io, path, self.gpa, .limited(jpcl.max_file_size)) catch |err| {
            try self.stderr.print("{s}: cannot read file: {s}\n", .{ path, describeFileError(err) });
            return null;
        };
    }

    /// Load and parse a `.jp` file. Null means it failed and was reported.
    fn read(self: *Cli, path: []const u8) !?jpcl.Object {
        const text = try self.readText(path) orelse return null;
        if (!std.unicode.utf8ValidateSlice(text)) {
            try self.stderr.print("{s}: invalid UTF-8\n", .{path});
            return null;
        }
        var diagnostic: jpcl.Diagnostic = .{};
        return jpcl.parseLeaky(self.gpa, text, .{ .diagnostic = &diagnostic }) catch |err| switch (err) {
            error.SyntaxError => {
                const filename = if (std.mem.eql(u8, path, "-")) "<stdin>" else path;
                try diagnostic.render(self.stderr, text, filename);
                try self.stderr.writeByte('\n');
                return null;
            },
            error.OutOfMemory => return err,
        };
    }

    fn output(self: *Cli, flags: *const Flags, input: []const u8, text: []const u8) !u8 {
        const path = flags.value("output") orelse "-";
        if (path.len == 0) return usageFail("empty output path", .{});
        if (std.mem.eql(u8, path, "-")) {
            try self.stdout.writeAll(text);
            return 0;
        }
        if (!std.mem.eql(u8, input, "-") and sameFile(self.io, input, path)) {
            try self.stderr.writeAll("output must differ from input\n");
            return 2;
        }
        jpcl.writeAtomic(self.io, path, text) catch |err| {
            try self.stderr.print("{s}: cannot write file: {s}\n", .{ path, describeFileError(err) });
            return 1;
        };
        return 0;
    }
};

fn sameFile(io: Io, input: []const u8, output: []const u8) bool {
    if (std.mem.eql(u8, input, output)) return true;
    const source = Io.Dir.cwd().statFile(io, input, .{}) catch return false;
    const target = Io.Dir.cwd().statFile(io, output, .{}) catch return false;
    if (source.inode != target.inode) return false;
    // Io.File.Stat omits the device. Equal inode numbers on two mounts may
    // refer to distinct files. Fail closed if device identity is unavailable.
    if (@import("builtin").os.tag == .linux) {
        const linux = std.os.linux;
        const a = std.posix.toPosixPath(input) catch return true;
        const b = std.posix.toPosixPath(output) catch return true;
        var first: linux.Statx = undefined;
        var second: linux.Statx = undefined;
        if (linux.statx(linux.AT.FDCWD, &a, 0, .{ .INO = true }, &first) != 0 or
            linux.statx(linux.AT.FDCWD, &b, 0, .{ .INO = true }, &second) != 0) return true;
        return first.dev_major == second.dev_major and first.dev_minor == second.dev_minor;
    }
    return true;
}

fn describeFileError(err: anyerror) []const u8 {
    return switch (err) {
        error.FileNotFound => "no such file or directory",
        error.IsDir => "is a directory",
        error.AccessDenied, error.PermissionDenied => "permission denied",
        error.StreamTooLong => "file is too large",
        else => @errorName(err),
    };
}

fn findOption(command: *const Command, long: ?[]const u8, short: ?u8) ?Option {
    if (long) |name| if (std.mem.eql(u8, name, "help")) return .{ .long = "help", .short = 'h' };
    if (short == 'h') return .{ .long = "help", .short = 'h' };
    for (command.options) |option| {
        if (long) |name| if (std.mem.eql(u8, option.long, name)) return option;
        if (short != null and option.short == short) return option;
    }
    return null;
}

fn parseArgs(
    gpa: Allocator,
    command: *const Command,
    argv: []const []const u8,
    flags: *Flags,
    positionals: *std.ArrayList([]const u8),
) !void {
    var i: usize = 0;
    var options_done = false;
    while (i < argv.len) : (i += 1) {
        const arg = argv[i];
        const negative = std.mem.eql(u8, command.name, "set") and positionals.items.len == 2 and arg.len > 1 and arg[0] == '-' and std.ascii.isDigit(arg[1]);
        if (negative or options_done or arg.len < 2 or arg[0] != '-') {
            try positionals.append(gpa, arg);
            continue;
        }
        if (std.mem.eql(u8, arg, "--")) {
            options_done = true;
            continue;
        }

        const is_long = std.mem.startsWith(u8, arg, "--");
        const body = if (is_long) arg[2..] else arg[1..];
        const equals = if (is_long) std.mem.indexOfScalar(u8, body, '=') else null;
        const option = if (is_long)
            findOption(command, body[0 .. equals orelse body.len], null)
        else if (body.len == 1)
            findOption(command, null, body[0])
        else
            null;
        const found = option orelse return usageFail("unrecognized arguments: {s}", .{arg});

        if (!found.takes_value) {
            if (equals != null) return usageFail("argument --{s}: ignored explicit argument '{s}'", .{ found.long, body[equals.? + 1 ..] });
            try flags.map.put(gpa, found.long, null);
            continue;
        }
        const value = if (equals) |at| body[at + 1 ..] else blk: {
            i += 1;
            if (i >= argv.len) return usageFail("argument --{s}: expected one argument", .{found.long});
            break :blk argv[i];
        };
        try flags.map.put(gpa, found.long, value);
    }
}

fn checkPositionals(command: *const Command, given: []const []const u8) UsageError!void {
    const names = command.positionals;
    const variadic = std.mem.endsWith(u8, names[names.len - 1], "...");
    if (std.mem.eql(u8, command.name, "keys") and given.len == 1) return;
    if (given.len < names.len) {
        var missing: [256]u8 = undefined;
        var writer: Io.Writer = .fixed(&missing);
        for (names[given.len..], 0..) |name, i| {
            if (i > 0) writer.writeAll(", ") catch {};
            writer.writeAll(std.mem.trimEnd(u8, name, ".")) catch {};
        }
        return usageFail("the following arguments are required: {s}", .{writer.buffered()});
    }
    if (!variadic and given.len > names.len) {
        var extra: [256]u8 = undefined;
        var writer: Io.Writer = .fixed(&extra);
        for (given[names.len..], 0..) |arg, i| {
            if (i > 0) writer.writeByte(' ') catch {};
            writer.writeAll(arg) catch {};
        }
        return usageFail("unrecognized arguments: {s}", .{writer.buffered()});
    }
}

// Commands

fn runCheck(cli: *Cli, flags: *const Flags, files: []const []const u8) !u8 {
    if (flags.has("quiet") and flags.has("json")) return usageFail("--quiet and --json cannot be combined", .{});
    var failures: usize = 0;
    for (files) |path| {
        if (flags.has("json")) {
            var reader = cli.*;
            var errors: Io.Writer.Allocating = .init(cli.gpa);
            defer errors.deinit();
            reader.stderr = &errors.writer;
            const valid = try reader.read(path) != null;
            if (!valid) failures += 1;
            try std.json.Stringify.value(.{
                .file = path,
                .valid = valid,
                .@"error" = if (valid) @as(?[]const u8, null) else std.mem.trimEnd(u8, errors.written(), "\n"),
            }, .{ .emit_null_optional_fields = false }, cli.stdout);
            try cli.stdout.writeByte('\n');
        } else if (try cli.read(path) == null) {
            failures += 1;
        } else if (!flags.has("quiet")) {
            try cli.stdout.print("ok  {s}\n", .{path});
        }
    }
    return if (failures > 0) 1 else 0;
}

fn runFmt(cli: *Cli, flags: *const Flags, files: []const []const u8) !u8 {
    if (flags.has("write")) {
        for (files) |file| {
            if (std.mem.eql(u8, file, "-")) return usageFail("--write requires a file", .{});
        }
    }
    const format = try flags.format();
    var failures: usize = 0;
    for (files) |path| {
        const data = try cli.read(path) orelse {
            failures += 1;
            continue;
        };
        const text = try jpcl.stringify(cli.gpa, data, format);
        if (!flags.has("write") or std.mem.eql(u8, path, "-")) {
            try cli.stdout.writeAll(text);
            continue;
        }
        const current = try cli.readText(path) orelse {
            failures += 1;
            continue;
        };
        if (std.mem.eql(u8, current, text)) {
            const stat = Io.Dir.cwd().statFile(cli.io, path, .{ .follow_symlinks = false }) catch |err| {
                try cli.stderr.print("cannot stat file: {s}\n", .{@errorName(err)});
                failures += 1;
                continue;
            };
            if (stat.kind != .file) {
                try cli.stderr.writeAll("refusing to replace nonregular file\n");
                failures += 1;
            }
            continue;
        }
        jpcl.writeAtomic(cli.io, path, text) catch |err| {
            try cli.stderr.print("{s}: cannot write file: {s}\n", .{ path, describeFileError(err) });
            failures += 1;
            continue;
        };
        try cli.stderr.print("reformatted {s}\n", .{path});
    }
    return if (failures > 0) 1 else 0;
}

fn pathParts(cli: *Cli, flags: *const Flags, path: []const u8) ![]const []const u8 {
    const pointer = flags.has("pointer");
    if (pointer and !std.mem.startsWith(u8, path, "/")) return usageFail("pointer must begin with /", .{});
    var segments = std.mem.splitScalar(u8, if (pointer) path[1..] else path, if (pointer) @as(u8, '/') else '.');
    var parts: std.ArrayList([]const u8) = .empty;
    while (segments.next()) |part| {
        if (part.len == 0) return usageFail("expected a non-empty path segment", .{});
        if (!pointer) {
            try parts.append(cli.gpa, part);
            continue;
        }
        var decoded: std.ArrayList(u8) = .empty;
        var i: usize = 0;
        while (i < part.len) : (i += 1) {
            if (part[i] != '~') {
                try decoded.append(cli.gpa, part[i]);
                continue;
            }
            i += 1;
            if (i >= part.len) return usageFail("invalid pointer escape", .{});
            try decoded.append(cli.gpa, switch (part[i]) {
                '0' => '~',
                '1' => '/',
                else => return usageFail("invalid pointer escape", .{}),
            });
        }
        try parts.append(cli.gpa, decoded.items);
    }
    return parts.items;
}

fn lessKey(_: void, left: []const u8, right: []const u8) bool {
    return std.mem.lessThan(u8, left, right);
}

fn collectKeys(gpa: Allocator, obj: jpcl.Object, recursive: bool, prefix: []const u8, out: *std.ArrayList([]const u8)) !void {
    const keys = try gpa.dupe([]const u8, obj.keys());
    std.mem.sort([]const u8, keys, {}, lessKey);
    for (keys) |key| {
        if (!recursive) {
            try out.append(gpa, key);
            continue;
        }
        var name: std.ArrayList(u8) = .empty;
        try name.appendSlice(gpa, prefix);
        for (key) |char| {
            if (char == '.' or char == '\\') try name.append(gpa, '\\');
            try name.append(gpa, char);
        }
        try out.append(gpa, name.items);
        const child = obj.get(key).?;
        if (child == .object) {
            try name.append(gpa, '.');
            try collectKeys(gpa, child.object, true, name.items, out);
        }
    }
}

const Operation = enum { get, has, type, keys };
fn inspect(comptime op: Operation) Handler {
    return struct {
        fn run(cli: *Cli, flags: *const Flags, args: []const []const u8) anyerror!u8 {
            const parts = if (args.len == 2) try pathParts(cli, flags, args[1]) else &.{};
            var value: jpcl.Value = .{ .object = try cli.read(args[0]) orelse return 1 };
            for (parts) |key| {
                const found = if (value == .object) value.object.get(key) else null;
                value = found orelse {
                    if (op != .has) try cli.stderr.print("no such path: {s}\n", .{args[1]});
                    return 1;
                };
            }
            switch (op) {
                .has => {},
                .get => if (value == .string and flags.has("raw")) {
                    try cli.stdout.print("{s}\n", .{value.string});
                } else {
                    try cli.stdout.print("{s}\n", .{try jpcl.toJson(cli.gpa, value, 2)});
                },
                .type => try cli.stdout.print("{s}\n", .{if (value == .bool) "boolean" else @tagName(value)}),
                .keys => {
                    if (value != .object) {
                        try cli.stderr.writeAll("keys requires an object\n");
                        return 1;
                    }
                    var names: std.ArrayList([]const u8) = .empty;
                    try collectKeys(cli.gpa, value.object, flags.has("recursive"), "", &names);
                    if (flags.has("json")) {
                        try std.json.Stringify.value(names.items, .{}, cli.stdout);
                        try cli.stdout.writeByte('\n');
                    } else {
                        for (names.items) |name| {
                            for (name) |char| switch (char) {
                                '\n' => try cli.stdout.writeAll("\\n"),
                                '\r' => try cli.stdout.writeAll("\\r"),
                                else => try cli.stdout.writeByte(char),
                            };
                            try cli.stdout.writeByte('\n');
                        }
                    }
                },
            }
            return 0;
        }
    }.run;
}

fn runSet(cli: *Cli, flags: *const Flags, args: []const []const u8) !u8 {
    if (flags.has("write") and std.mem.eql(u8, args[0], "-")) return usageFail("--write requires a file", .{});
    const parts = try pathParts(cli, flags, args[1]);
    if (parts.len > jpcl.max_depth + 1) return usageFail("path exceeds nesting limit", .{});
    if (!std.unicode.utf8ValidateSlice(args[2])) {
        try cli.stderr.writeAll("invalid UTF-8\n");
        return 1;
    }
    var data = try cli.read(args[0]) orelse return 1;
    const value: jpcl.Value = if (flags.has("raw")) .{ .string = args[2] } else blk: {
        const parsed = std.json.parseFromSliceLeaky(std.json.Value, cli.gpa, args[2], .{}) catch |err| {
            try cli.stderr.print("invalid JSON: {s}\n", .{@errorName(err)});
            return 1;
        };
        break :blk fromJson(cli.gpa, parsed) catch |err| {
            try cli.stderr.print("invalid value: {s}\n", .{@errorName(err)});
            return 1;
        };
    };
    var current = &data;
    for (parts[0 .. parts.len - 1]) |part| {
        const item = try current.getOrPut(cli.gpa, part);
        if (!item.found_existing or item.value_ptr.* == .null) item.value_ptr.* = .{ .object = .empty };
        if (item.value_ptr.* != .object) {
            try cli.stderr.writeAll("cannot descend into a non-object\n");
            return 1;
        }
        current = &item.value_ptr.object;
    }
    try current.put(cli.gpa, parts[parts.len - 1], value);
    const text = try jpcl.stringify(cli.gpa, data, .{});
    if (flags.has("write")) {
        jpcl.writeAtomic(cli.io, args[0], text) catch |err| {
            try cli.stderr.print("cannot write file: {s}\n", .{describeFileError(err)});
            return 1;
        };
    } else try cli.stdout.writeAll(text);
    return 0;
}

fn runToIni(cli: *Cli, flags: *const Flags, args: []const []const u8) !u8 {
    const data = try cli.read(args[0]) orelse return 1;
    const text = @import("ini.zig").encode(cli.gpa, data) catch |err| {
        try cli.stderr.print("cannot export INI: {s}\n", .{@errorName(err)});
        return 1;
    };
    return cli.output(flags, args[0], text);
}

fn runFromIni(cli: *Cli, flags: *const Flags, args: []const []const u8) !u8 {
    const text = try cli.readText(args[0]) orelse return 1;
    const data = @import("ini.zig").decode(cli.gpa, text, fromJson) catch |err| {
        try cli.stderr.print("cannot import INI: {s}\n", .{@errorName(err)});
        return 1;
    };
    return cli.output(flags, args[0], try jpcl.stringify(cli.gpa, data, .{}));
}

fn runToJson(cli: *Cli, flags: *const Flags, positionals: []const []const u8) !u8 {
    const indent = try flags.integer("indent", 2);
    const data = try cli.read(positionals[0]) orelse return 1;
    const json = try jpcl.toJson(cli.gpa, .{ .object = data }, indent);
    return cli.output(flags, positionals[0], try std.mem.concat(cli.gpa, u8, &.{ json, "\n" }));
}

fn runFromJson(cli: *Cli, flags: *const Flags, positionals: []const []const u8) !u8 {
    const format = try flags.format();
    const raw = try cli.readText(positionals[0]) orelse return 1;
    if (!std.unicode.utf8ValidateSlice(raw)) {
        try cli.stderr.writeAll("invalid UTF-8\n");
        return 1;
    }
    const parsed = std.json.parseFromSliceLeaky(std.json.Value, cli.gpa, raw, .{}) catch |err| {
        try cli.stderr.print("invalid JSON: {s}\n", .{@errorName(err)});
        return 1;
    };
    if (parsed != .object) {
        try cli.stderr.print("the top level of a .jp document must be an object, got '{s}'\n", .{jsonTypeName(parsed)});
        return 1;
    }
    const value = fromJson(cli.gpa, parsed) catch |err| switch (err) {
        error.Overflow => {
            try cli.stderr.writeAll("JSON number outside supported range\n");
            return 1;
        },
        error.OutOfMemory => return err,
    };
    return cli.output(flags, positionals[0], try jpcl.stringify(cli.gpa, value.object, format));
}

fn jsonTypeName(value: std.json.Value) []const u8 {
    return switch (value) {
        .null => "null",
        .bool => "boolean",
        .integer, .float, .number_string => "number",
        .string => "string",
        .array => "Array",
        .object => "Object",
    };
}

/// Convert parsed JSON to a `.jp` value, keeping big integers exact.
fn fromJson(gpa: Allocator, value: std.json.Value) (Allocator.Error || error{Overflow})!jpcl.Value {
    return fromJsonDepth(gpa, value, 0);
}

fn fromJsonDepth(gpa: Allocator, value: std.json.Value, depth: usize) (Allocator.Error || error{Overflow})!jpcl.Value {
    if (depth > jpcl.max_depth + 1) return error.Overflow;
    return switch (value) {
        .null => .null,
        .bool => |flag| .{ .bool = flag },
        .integer => |integer| .{ .integer = integer },
        .float => |float| .{ .float = float },
        .number_string => |text| .{ .integer = std.fmt.parseInt(i128, text, 10) catch return error.Overflow },
        .string => |text| .{ .string = text },
        .array => |array| blk: {
            var items: jpcl.Array = try .initCapacity(gpa, array.items.len);
            for (array.items) |item| items.appendAssumeCapacity(try fromJsonDepth(gpa, item, depth + 1));
            break :blk .{ .array = items };
        },
        .object => |object| blk: {
            var result: jpcl.Object = .empty;
            try result.ensureTotalCapacity(gpa, object.count());
            var entries = object.iterator();
            while (entries.next()) |entry| {
                result.putAssumeCapacity(entry.key_ptr.*, try fromJsonDepth(gpa, entry.value_ptr.*, depth + 1));
            }
            break :blk .{ .object = result };
        },
    };
}

// Tests

const testing = std.testing;

const TestRun = struct {
    code: u8,
    stdout: Io.Writer.Allocating,
    stderr: Io.Writer.Allocating,
    arena: std.heap.ArenaAllocator,

    fn deinit(self: *TestRun) void {
        self.stdout.deinit();
        self.stderr.deinit();
        self.arena.deinit();
    }
};

var test_stdin: []const u8 = "";

fn testStdin(gpa: Allocator, _: Io) ![]u8 {
    return gpa.dupe(u8, test_stdin);
}

fn runForTest(argv: []const []const u8, stdin: []const u8) !TestRun {
    var result: TestRun = .{
        .code = 0,
        .stdout = .init(testing.allocator),
        .stderr = .init(testing.allocator),
        .arena = .init(testing.allocator),
    };
    test_stdin = stdin;
    var cli: Cli = .{
        .gpa = result.arena.allocator(),
        .io = testing.io,
        .stdout = &result.stdout.writer,
        .stderr = &result.stderr.writer,
        .stdin = testStdin,
    };
    result.code = try cli.run(argv);
    return result;
}

test "check reports the first error with a caret" {
    var result = try runForTest(&.{ "check", "-" }, "[s]\nprefix \"!\"\n");
    defer result.deinit();
    try testing.expectEqual(@as(u8, 1), result.code);
    try testing.expectEqualStrings(
        "<stdin>:2:8: expected ':' after key 'prefix', found '\"'\n    prefix \"!\"\n           ^\n",
        result.stderr.written(),
    );
}

test "fmt prints canonical text" {
    var result = try runForTest(&.{ "fmt", "--indent=4", "-" }, "[s]\nk: {a: 1}\n");
    defer result.deinit();
    try testing.expectEqual(@as(u8, 0), result.code);
    try testing.expectEqualStrings("[s]\nk: {\n    a: 1\n}\n", result.stdout.written());
}

test "get and to-json" {
    var got = try runForTest(&.{ "get", "-r", "-", "s.name" }, "[s]\nname: hello\n");
    defer got.deinit();
    try testing.expectEqualStrings("hello\n", got.stdout.written());

    var missing = try runForTest(&.{ "get", "-", "s.nope" }, "[s]\nname: hello\n");
    defer missing.deinit();
    try testing.expectEqual(@as(u8, 1), missing.code);
    try testing.expectEqualStrings("no such path: s.nope\n", missing.stderr.written());

    var json = try runForTest(&.{ "to-json", "-" }, "a: [1]\n");
    defer json.deinit();
    try testing.expectEqualStrings("{\n  \"a\": [\n    1\n  ]\n}\n", json.stdout.written());
}

test "from-json keeps big integers and key order" {
    var result = try runForTest(&.{ "from-json", "-" }, "{\"z\": 1, \"s\": {\"id\": 123456789012345678901234}}");
    defer result.deinit();
    try testing.expectEqualStrings("z: 1\n\n[s]\nid: 123456789012345678901234\n", result.stdout.written());
}

test "usage errors exit with 2" {
    var none = try runForTest(&.{}, "");
    defer none.deinit();
    try testing.expectEqual(@as(u8, 2), none.code);

    var bad = try runForTest(&.{ "fmt", "--indent", "x", "-" }, "");
    defer bad.deinit();
    try testing.expectEqual(@as(u8, 2), bad.code);
    try testing.expectEqualStrings(
        "usage: jpcl fmt [-w] [--indent N] [--width N] [--sort-keys] files...\njpcl fmt: error: argument --indent: invalid non-negative int value: 'x'\n",
        bad.stderr.written(),
    );

    var missing = try runForTest(&.{"get"}, "");
    defer missing.deinit();
    try testing.expectEqualStrings(
        "usage: jpcl get [-r] file path\njpcl get: error: the following arguments are required: file, path\n",
        missing.stderr.written(),
    );
}

test "has is silent and distinguishes null and false from missing" {
    for ([_][]const u8{ "app.empty", "app.flag", "app.absent" }, 0..) |path, index| {
        var result = try runForTest(&.{ "has", "-", path }, "[app]\nempty:\nflag: false\n");
        defer result.deinit();
        try testing.expectEqual(@as(u8, @intFromBool(index == 2)), result.code);
        try testing.expectEqualStrings("", result.stdout.written());
        try testing.expectEqualStrings("", result.stderr.written());
    }
}

test "validate json reports bad UTF-8 as JSON" {
    var result = try runForTest(&.{ "validate", "--json", "-" }, "a: \xff");
    defer result.deinit();
    try testing.expectEqual(@as(u8, 1), result.code);
    try testing.expectEqualStrings("", result.stderr.written());
    try testing.expect(std.mem.indexOf(u8, result.stdout.written(), "\"valid\":false") != null);
}

test "pointer set, recursive keys and INI keep exact values" {
    var result = try runForTest(&.{ "set", "--pointer", "-", "/a.b/a~1~0", "-9223372036854775809" }, "b: [1]\n");
    defer result.deinit();
    try testing.expectEqual(@as(u8, 0), result.code);

    var keys = try runForTest(&.{ "keys", "-r", "-" }, result.stdout.written());
    defer keys.deinit();
    try testing.expectEqualStrings("a\\.b\na\\.b.a/~\nb\n", keys.stdout.written());

    var ini = try runForTest(&.{ "to-ini", "-" }, result.stdout.written());
    defer ini.deinit();
    var back = try runForTest(&.{ "from-ini", "-" }, ini.stdout.written());
    defer back.deinit();
    try testing.expectEqualStrings(result.stdout.written(), back.stdout.written());
}

test "reject INI overflow and duplicate names" {
    for ([_][]const u8{
        "x=1\nx=1",
        "x=null\n[x]\ny=1",
        "x=170141183460469231731687303715884105728",
    }) |text| {
        var result = try runForTest(&.{ "from-ini", "-" }, text);
        defer result.deinit();
        try testing.expectEqual(@as(u8, 1), result.code);
        try testing.expectEqualStrings("", result.stdout.written());
    }
}
