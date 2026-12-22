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

local function permissions(path)
    local quoted = tools.quote(path)
    local link, _, code = os.execute("test -L " .. quoted)
    assert(not link and code == 1, "cannot replace symlink")
    local exists, _, status = os.execute("test -e " .. quoted)
    if not exists and status == 1 then return "600" end
    assert(os.execute("test -f " .. quoted), "expected a regular file")
    local command = "stat -c %a -- " .. quoted .. " 2>/dev/null || stat -f %Lp -- " .. quoted
    local process = assert(io.popen(command))
    local mode = process:read("*l")
    assert(process:close() and mode and mode:match("^[0-7]+$"), "cannot inspect file permissions")
    return mode:sub(-3)
end

function tools.save(path, text)
    local mode = permissions(path)
    local directory = path:match("^(.*/)") or "./"
    local process = assert(io.popen("mktemp -- " .. tools.quote(directory .. ".jpcli.XXXXXXXX")))
    local temporary = process:read("*a"):gsub("\n$", "")
    assert(process:close(), "cannot create temporary file")
    local ok, message = pcall(function()
        write(temporary, text)
        assert(os.execute("chmod -- " .. mode .. " " .. tools.quote(temporary)), "chmod failed")
        assert(os.rename(temporary, path))
    end)
    if not ok then
        os.remove(temporary)
        error(message, 0)
    end
end

local function read_bytes(path)
    if path == "-" then return assert(io.read("*a")) end
    local file = assert(io.open(path, "rb"))
    local text, message = file:read("*a")
    file:close()
    return assert(text, message)
end

local function read(path)
    local text = read_bytes(path)
    local _, offset = utf8.len(text)
    if offset then
        error(("%s: invalid UTF-8 at byte %d"):format(path, offset), 0)
    end
    return text
end

local function json(value)
    if value == jpcl.null then return "null" end
    if type(value) == "string" then
        return '"' .. value:gsub('[%z\1-\31"\\]', function(char)
            return ("\\u%04x"):format(char:byte())
        end) .. '"'
    end
    if jpcl.is_bigint(value) then return tostring(value) end
    if type(value) == "boolean" then return tostring(value) end
    if type(value) == "number" then
        assert(math.abs(value) < math.huge, "JSON requires finite numbers")
        if math.type(value) == "integer" then return tostring(value) end
        local text = ("%.17g"):format(value)
        if not text:find("[.eE]") then return text .. ".0" end
        return text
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

function tools.validation(file, valid, message)
    -- An excerpt from malformed input may itself contain invalid UTF-8.
    if message and not utf8.len(message) then message = "invalid UTF-8" end
    return json(jpcl.object({
        file = file,
        valid = valid,
        error = message,
    })) .. "\n"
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

local function keys(root, options)
    assert(writer.is_object(root), "keys requires an object")
    local result = {}
    local function visit(object, prefix)
        local names = {}
        for name in pairs(object) do names[#names + 1] = name end
        table.sort(names)
        for _, name in ipairs(names) do
            local path = options.recursive and prefix .. name:gsub("([.\\])", "\\%1") or name
            result[#result + 1] = path
            if options.recursive and writer.is_object(object[name]) then
                visit(object[name], path .. ".")
            end
        end
    end
    visit(root, "")
    if options.json then return json(result) .. "\n" end
    for index, name in ipairs(result) do
        result[index] = name:gsub("\r", "\\r"):gsub("\n", "\\n") .. "\n"
    end
    return table.concat(result)
end

local function kind(value)
    if value == jpcl.null then return "null" end
    if jpcl.is_bigint(value) then return "integer" end
    if writer.is_object(value) then return "object" end
    if type(value) == "table" then return "array" end
    return math.type(value) or type(value)
end

function tools.run(command, file, path, input, raw, options)
    options = options or {}
    if command:match("^from%-") then
        return jpcl.dumps(decode(command, read(file)))
    end
    local document = jpcl.loads(read(file), { filename = file })
    if command == "check" then return "ok  " .. file .. "\n" end
    if command == "fmt" then return jpcl.dumps(document) end
    if command == "to-json" then return json(document) .. "\n" end
    if command:match("^to%-") then return convert(command, json(document)) end

    if command == "keys" and not path then return keys(document, options) end
    local parts = {}
    if options.pointer then
        for part in path:gmatch("/([^/]+)") do
            parts[#parts + 1] = part:gsub("~1", "/"):gsub("~0", "~")
        end
    else
        assert(path and path ~= "" and not path:match("^%.") and not path:match("%.$")
            and not path:find("..", 1, true), "invalid dotted path")
        for part in path:gmatch("[^.]+") do parts[#parts + 1] = part end
    end
    local parent = document
    local key = table.remove(parts)
    for _, part in ipairs(parts) do
        if command == "set" and (parent[part] == nil or parent[part] == jpcl.null) then
            writer.set(parent, part, jpcl.object())
        end
        parent = parent[part]
        if command == "has" and not writer.is_object(parent) then return false end
        assert(writer.is_object(parent), "missing or invalid section: " .. part)
    end
    if command == "has" then return parent[key] ~= nil end
    if command ~= "set" then
        local value = parent[key]
        assert(value ~= nil, "no such path: " .. path)
        if command == "keys" then return keys(value, options) end
        if command == "type" then return kind(value) .. "\n" end
        if raw and type(value) == "string" then return value .. "\n" end
        return json(value) .. "\n"
    end
    assert(command == "set" and input ~= nil, "expected a value")
    writer.set(parent, key, raw and input or decode("from-json", input))
    return jpcl.dumps(document)
end

return tools
