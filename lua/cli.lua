-- cli.lua
-- Copyright (c) 2026 Clove Twilight
-- SPDX-License-Identifier: MIT

local directory = arg[0]:match("^(.*[/\\])") or "./"
package.path = directory .. "?.lua;" .. directory .. "?/init.lua;" .. package.path
local tools = require("jpcl.tools")
local usage = [[usage: jpcli COMMAND [options] FILE
  validate (alias check) [-q|--quiet|--json] FILE...
  fmt (alias format) [-w|--write] FILE...
  keys [--json] [-r|--recursive] FILE [PATH]
  type FILE PATH
  get [-r|--raw] FILE PATH
  has FILE PATH    silent, exits 0 if present or 1 if missing
  set [-w] [--raw] FILE PATH JSON_VALUE
  to-{json,yaml,ini,toml} [-o OUTPUT] FILE
  from-{json,yaml,ini,toml} [-o OUTPUT] FILE
Use --pointer for /segments with ~0 and ~1 escapes on path commands.
Use -o or --output for conversion output. Use - for stdin or stdout.
Use -h or --help for usage and --version for the version. In-place edits remove comments.]]
local command = arg[1]
if command == "validate" then command = "check" end
if command == "format" then command = "fmt" end
if command == "tui" and #arg == 1 then
    os.exit(require("jpcl.tui")())
end
if command == "--version" then
    print("jpcli " .. require("jpcl").version)
    return
end
if command == "--help" or command == "-h" then
    print(usage)
    return
end
local counts = {
    check = 1,
    fmt = 1,
    keys = 2,
    type = 2,
    get = 2,
    has = 2,
    set = 3,
}
for _, name in ipairs({"json", "yaml", "ini", "toml"}) do
    counts["to-" .. name] = 1
    counts["from-" .. name] = 1
end
local function invalid()
    io.stderr:write(usage, "\n")
    os.exit(2)
end
local fields = {}
if not counts[command] then invalid() end
local write, raw, output, positional, quiet, json
local options = {}
local index = 2
while index <= #arg do
    local item = arg[index]
    if positional or item == "-" or not item:match("^%-") or tonumber(item) then
        fields[#fields + 1] = item
    elseif item == "--" then
        positional = true
    elseif item == "--help" or item == "-h" then
        print(usage)
        return
    elseif item == "-q" or item == "--quiet" then
        if command ~= "check" or json then invalid() end
        quiet = true
    elseif item == "--pointer" then
        if counts[command] < 2 then invalid() end
        options.pointer = true
    elseif command == "keys" and item == "--json" then
        options.json = true
    elseif command == "keys" and (item == "-r" or item == "--recursive") then
        options.recursive = true
    elseif item == "--json" then
        if command ~= "check" or quiet then invalid() end
        json = true
    elseif item == "-w" or item == "--write" then
        if command ~= "set" and command ~= "fmt" then invalid() end
        write = true
    elseif item == "--raw" or item == "-r" then
        if command ~= "set" and command ~= "get" then invalid() end
        raw = true
    elseif item == "-o" or item == "--output" then
        index = index + 1
        output = arg[index]
        if not output or output == "" then invalid() end
    else
        invalid()
    end
    index = index + 1
end
local multi = command == "check" or command == "fmt"
local root_keys = command == "keys" and #fields == 1
if #fields == 0 or (not multi and not root_keys and counts[command] ~= #fields) then invalid() end
if output and (write or command == "has" or command == "type" or command == "keys") then invalid() end
if not multi and not root_keys and counts[command] >= 2 then
    local path = fields[2]
    if options.pointer then
        if not path:match("^/") or path:match("/$") or path:find("//", 1, true)
            or path:match("~[^01]") or path:match("~$") then invalid() end
    elseif path == "" or path:match("^%.") or path:match("%.$") or path:find("..", 1, true) then invalid() end
end
if output and output ~= "-" then
    if command == "has" or json or quiet or (multi and #fields > 1) then invalid() end
    if fields[1] ~= "-" then
        local same, _, code = os.execute("test " .. tools.quote(fields[1]) .. " -ef " .. tools.quote(output))
        if same then invalid() end
        if code ~= 1 then
            io.stderr:write("cannot compare input and output files\n")
            os.exit(1)
        end
    end
end

local files = multi and fields or { fields[1] }
if write then
    for _, file in ipairs(files) do
        if file == "-" then invalid() end
    end
end

local failed = false
for _, file in ipairs(files) do
    local ok, message = pcall(function()
        local result = tools.run(command, file, fields[2], fields[3], raw, options)
        if command == "has" then
            failed = not result
            return
        end
        local target = write and file or output
        if target and target ~= "-" then
            tools.save(target, result)
        elseif not quiet and not json then
            assert(io.write(result))
        end
    end)
    if not ok then
        failed = true
        if not json then io.stderr:write(tostring(message), "\n") end
    end
    if json then io.write(tools.validation(file, ok, message)) end
end
if failed then os.exit(1) end
