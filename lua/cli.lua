-- cli.lua
-- Copyright (c) 2026 Clove Twilight
-- SPDX-License-Identifier: MIT

local directory = arg[0]:match("^(.*[/\\])") or "./"
package.path = directory .. "?.lua;" .. directory .. "?/init.lua;" .. package.path
local tools = require("jpcl.tools")
local usage = [[usage: jpcli COMMAND [options] FILE
  check FILE
  fmt [-w] FILE
  get [--raw] FILE PATH
  set [-w] [--raw] FILE PATH JSON_VALUE
  to-{json,yaml,ini,toml} [-o OUTPUT] FILE
  from-{json,yaml,ini,toml} [-o OUTPUT] FILE
Use - for stdin. In-place edits remove comments.]]
local command = arg[1]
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
    get = 2,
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
local write, raw, output, positional
local index = 2
while index <= #arg do
    local item = arg[index]
    if positional or item == "-" or not item:match("^%-") or tonumber(item) then
        fields[#fields + 1] = item
    elseif item == "--" then
        positional = true
    elseif item == "-w" or item == "--write" then
        if command ~= "set" and command ~= "fmt" then invalid() end
        write = true
    elseif item == "--raw" or item == "-r" then
        if command ~= "set" and command ~= "get" then invalid() end
        raw = true
    elseif item == "-o" or item == "--output" then
        index = index + 1
        output = arg[index]
        if not output then invalid() end
    else
        invalid()
    end
    index = index + 1
end
if counts[command] ~= #fields or (write and (output or fields[1] == "-")) then invalid() end
if write then output = fields[1] end

local ok, message = pcall(function()
    local result = tools.run(command, fields[1], fields[2], fields[3], raw)
    if output and output ~= "-" then
        tools.save(output, result)
    else
        io.write(result)
    end
end)
if not ok then
    io.stderr:write(tostring(message), "\n")
    os.exit(1)
end
