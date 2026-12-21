-- tools.lua
-- Copyright (c) 2026 Clove Twilight
-- SPDX-License-Identifier: MIT

local jpcl = require("jpcl")
local writer = require("jpcl.writer")
local tools = {}

function tools.quote(text)
    return "'" .. text:gsub("'", "'\\''") .. "'"
end

local function write(path, text)
    local file = assert(io.open(path, "wb"))
    local ok, message = file:write(text)
    local closed, reason = file:close()
    assert(ok, message)
    assert(closed, reason)
end

function tools.save(path, text)
    local directory = path:match("^(.*/)") or "./"
    local process = assert(io.popen("mktemp -- " .. tools.quote(directory .. ".jpcli.XXXXXXXX")))
    local temporary = process:read("*a"):gsub("\n$", "")
    assert(process:close(), "cannot create temporary file")
    local ok, message = pcall(function()
        write(temporary, text)
        assert(os.rename(temporary, path))
    end)
    if not ok then
        os.remove(temporary)
        error(message, 0)
    end
end

local function read(path)
    if path == "-" then return assert(io.read("*a")) end
    local file = assert(io.open(path, "rb"))
    local text, message = file:read("*a")
    file:close()
    return assert(text, message)
end

local function json(value)
    if value == jpcl.null then return "null" end
    if type(value) == "string" then
        return '"' .. value:gsub('[%z\1-\31"\\]', function(char)
            return ("\\u%04x"):format(char:byte())
        end) .. '"'
    end
    if type(value) == "boolean" then return tostring(value) end
    if type(value) == "number" then
        assert(math.abs(value) < math.huge, "JSON requires finite numbers")
        if math.type(value) == "integer" then return tostring(value) end
        return ("%.17g"):format(value)
    end
    local parts = {}
    if writer.is_object(value) then
        for key, child in pairs(value) do
            parts[#parts + 1] = json(key) .. ": " .. json(child)
        end
        table.sort(parts)
        return "{" .. table.concat(parts, ", ") .. "}"
    end
    for index, child in ipairs(value) do parts[index] = json(child) end
    return "[" .. table.concat(parts, ", ") .. "]"
end

-- Exchange JSON over stdin/stdout. Never interpolate document contents into shell code.
local adapter = [[
import json, sys
sys.tracebacklimit = 0
from jpcl import formats
direction, name = sys.argv[1].split("-")
text = sys.stdin.read()
if direction == "to":
    sys.stdout.write(formats.encode(name, json.loads(text), 2))
else:
    print(json.dumps(formats.decode(name, text), ensure_ascii=False, allow_nan=False))
]]

local function convert(command, text)
    local path = os.tmpname()
    local ok, result = pcall(function()
        write(path, text)
        local process = assert(io.popen("python3 -c " .. tools.quote(adapter)
            .. " " .. tools.quote(command) .. " < " .. tools.quote(path) .. " 2>&1"))
        local output = process:read("*a")
        if not process:close() then error(output, 0) end
        return output
    end)
    os.remove(path)
    if not ok then error(result, 0) end
    return result
end

local function decode(command, text)
    return jpcl.loads("value: " .. convert(command, text)).value
end

function tools.run(command, file, path, input, raw)
    if command:match("^from%-") then
        return jpcl.dumps(decode(command, read(file)))
    end
    local document = jpcl.loads(read(file), { filename = file })
    if command == "check" then return "ok  " .. file .. "\n" end
    if command == "fmt" then return jpcl.dumps(document) end
    if command == "to-json" then return json(document) .. "\n" end
    if command:match("^to%-") then return convert(command, json(document)) end

    assert(path and path ~= "" and not path:match("^%.") and not path:match("%.$")
        and not path:find("..", 1, true), "invalid dotted path")
    local parent = document
    local key = path:match("[^.]+$")
    for part in path:gmatch("([^.]+)%.") do
        if command == "set" and (parent[part] == nil or parent[part] == jpcl.null) then
            writer.set(parent, part, jpcl.object())
        end
        parent = parent[part]
        assert(writer.is_object(parent), "missing or invalid section: " .. part)
    end
    if command == "get" then
        local value = parent[key]
        assert(value ~= nil, "no such path: " .. path)
        if raw and type(value) == "string" then return value .. "\n" end
        return json(value) .. "\n"
    end
    assert(command == "set" and input ~= nil, "expected a value")
    writer.set(parent, key, raw and input or decode("from-json", input))
    return jpcl.dumps(document)
end

return tools
