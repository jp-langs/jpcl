-- tui.lua
-- Copyright (c) 2026 Clove Twilight
-- SPDX-License-Identifier: MIT

local tools = require("jpcl.tools")

local options = {
    "--menu", "Configuration tools", "0", "0", "12",
    "check", "Validate a document",
    "fmt", "Format a document",
    "get", "Look up a dotted path",
    "set", "Set a JSON value",
    "raw", "Set a literal string",
}
for _, format in ipairs({"json", "yaml", "ini", "toml"}) do
    table.insert(options, "to-" .. format)
    table.insert(options, "JPCL to " .. format:upper())
    table.insert(options, "from-" .. format)
    table.insert(options, format:upper() .. " to JPCL")
end
table.insert(options, "quit")
table.insert(options, "Exit")

local function dialog(...)
    local args = {"whiptail", "--title", "JPCL", "--output-fd", "3"}
    for _, value in ipairs({...}) do args[#args + 1] = tools.quote(value) end
    local process = assert(io.popen(table.concat(args, " ") .. " 3>&1 1>&2"))
    local response = process:read("*a")
    if process:close() then return response end
    return nil
end

local function prompt(label, default)
    return dialog("--inputbox", label, "0", "0", default or "")
end

local function preview(title, text)
    local path = os.tmpname()
    local ok, message = pcall(function()
        tools.save(path, text:gsub("[%z\1-\8\11-\31\127]", "?"))
        dialog("--scrolltext", "--backtitle", title .. "   |   Tab then Enter to continue", "--textbox", path, "18", "64")
    end)
    os.remove(path)
    if not ok then error(message, 0) end
end

local function action(command)
    local file = prompt("Input file")
    if not file or file == "" then return end
    if file == "-" then file = "./-" end
    local path, value
    if command == "get" or command == "set" or command == "raw" then
        path = prompt("Dotted path")
        if not path then return end
    end
    local raw = command == "raw"
    if raw or command == "set" then
        command = "set"
        value = prompt(raw and "Literal string" or "JSON value")
        if not value then return end
    end
    local text = tools.run(command, file, path, value, raw)
    preview("Preview", text)
    if command == "check" or command == "get" then return end
    local edit = command == "set" or command == "fmt"
    local target = prompt("Save as (Cancel discards changes)", edit and file or "")
    if not target or target == "" then return end
    if dialog("--defaultno", "--yesno",
        "Write file? Existing contents and comments will be replaced.", "0", "0") then
        tools.save(target, text)
        dialog("--msgbox", "File saved", "0", "0")
    end
end

return function()
    if not os.execute("test -t 0 && test -t 2 && command -v whiptail >/dev/null") then
        io.stderr:write("jptui requires whiptail and an interactive terminal\n")
        return 1
    end
    while true do
        local command = dialog(table.unpack(options))
        if not command or command == "quit" then return 0 end
        local ok, message = pcall(action, command)
        if not ok then preview("Error", tostring(message)) end
    end
end
