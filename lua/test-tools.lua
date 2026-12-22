-- test-tools.lua
-- Copyright (c) 2026 Clove Twilight
-- SPDX-License-Identifier: MIT

local tools = require("jpcl.tools")
local jpcl = require("jpcl")
local source = os.tmpname()
local target = os.tmpname()
tools.save(source, 'revision: 2\n[app]\nname: "true"\nport: 80\nactive: false\n')
assert(tools.run("has", source, "app.active") == true)
assert(tools.run("has", source, "app.missing") == false)
assert(tools.run("has", source, "other.missing") == false)
assert(tools.run("get", source, "app.active") == "false\n")
assert(jpcl.loads(tools.run("set", source, "app.sub.key", "42")).app.sub.key == 42)
assert(jpcl.loads(tools.run("set", source, "app.port", "42", true)).app.port == "42")
local ok, message = pcall(tools.run, "set", source, "app.port", "bad")
assert(not ok and not message:find("Traceback"))
assert(jpcl.load(source).app.port == 80)
for _, format in ipairs({"json", "yaml", "ini", "toml"}) do
    tools.save(target, tools.run("to-" .. format, source))
    local document = jpcl.loads(tools.run("from-" .. format, target))
    assert(document.revision == 2)
    local app = document.app
    assert(app.name == "true" and app.port == 80 and app.active == false)
end
tools.save(target, 'root: {"a.b": {"x/~": 1.0}, values: [false]}')
local pointer = { pointer = true }
assert(tools.run("type", target, "/root/a.b/x~1~0", nil, false, pointer) == "float\n")
assert(tools.run("keys", target, "root", nil, false, { recursive = true })
    == "a\\.b\na\\.b.x/~\nvalues\n")
tools.save(target, "values:[1,1.0,-0.0,1e4]")
local formatted = "values: [1, 1.0, -0.0, 10000.0]\n"
assert(tools.run("fmt", target) == formatted)
assert(tools.run("set", target, "more", "[1.0,1]") == formatted .. "more: [1.0, 1]\n")
local digits = "9223372036854775809"
tools.save(source, tools.run("set", source, "app.id", digits))
assert(tools.run("get", source, "app.id") == digits .. "\n")
os.remove(source)
os.remove(target)
print("Lua tool checks passed")
