-- integer.lua
-- Copyright (c) 2026 Clove Twilight
-- SPDX-License-Identifier: MIT

local integer = {}
local decimal = setmetatable({}, { __mode = "k" })

local tag = {
    __tostring = function(value) return decimal[value] end,
    __eq = function(left, right) return decimal[left] == decimal[right] end,
    __newindex = function() error("large integers are immutable", 2) end,
    __metatable = false,
}

function integer.is_bigint(value)
    return decimal[value] ~= nil
end

-- Convert a validated radix literal using decimal limbs. Even with 32-bit
-- Lua integers the largest intermediate is 16 * 10^7 - 1.
local function to_decimal(digits, base)
    local limbs = { 0 }
    for char in digits:gmatch(".") do
        local carry = tonumber(char, base)
        for index, limb in ipairs(limbs) do
            local product = limb * base + carry
            limbs[index] = product % 10000000
            carry = product // 10000000
        end
        if carry > 0 then limbs[#limbs + 1] = carry end
    end
    local parts = { tostring(limbs[#limbs]) }
    for index = #limbs - 1, 1, -1 do
        parts[#parts + 1] = ("%07d"):format(limbs[index])
    end
    return table.concat(parts)
end

function integer.parse(sign, digits, base)
    digits = digits:gsub("^0+", "")
    if digits == "" then return 0 end

    -- Accumulate negatively to accommodate math.mininteger.
    local limit = sign == "-" and math.mininteger or -math.maxinteger
    local value = 0
    for char in digits:gmatch(".") do
        local digit = tonumber(char, base)
        local threshold = (limit + digit) // base
        if value < threshold or (value == threshold and (limit + digit) % base ~= 0) then
            local magnitude = base == 10 and digits or to_decimal(digits, base)
            local result = setmetatable({}, tag)
            decimal[result] = sign == "-" and "-" .. magnitude or magnitude
            return result
        end
        value = value * base - digit
    end
    return sign == "-" and value or -value
end

return integer
