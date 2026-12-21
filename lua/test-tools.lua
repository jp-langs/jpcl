-- test-tools.lua
-- Copyright (c) 2026 Clove Twilight
-- SPDX-License-Identifier: MIT

local tools = require("jpcl.tools")
local jpcl = require("jpcl")
local source = os.tmpname()
local target = os.tmpname()
tools.save(source, 'revision: 2\n[app]\nname: "true"\nport: 80\nactive: false\n')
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
os.remove(source)
os.remove(target)
print("Lua tool checks passed")
