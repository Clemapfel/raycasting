io.stdout:setvbuf("no")
io.stderr:setvbuf("no")

local _nil_t, _table_t, _function_t, _string_t, _number_t, _boolean_t = type(nil), type({}), type(function() end), type(""), type(0), type(true)
local _all_types = (function()
    local t = {}
    for _, which in ipairs({ _nil_t, _table_t, _function_t, _string_t, _number_t, _boolean_t }) do
        t[which] = true
    end
    return t
end)()

local _typeof = _G.type
local _is_nil = function(x) return x == nil end
local _is_table = function(x) return _typeof(x) == _table_t end
local _is_number = function(x) return _typeof(x) == _number_t end
local _is_boolean = function(x) return _typeof(x) == _boolean_t end
local _is_string = function(x) return _typeof(x) == _string_t end
local _is_type = function(x) return _all_types[x] == true end
local _is_scalar = function(x) return _typeof(x) ~= _table_t or #x == 1 end

local _sizeof = function(x) return #x end

local _to_string = function(x)
    if x == nil then return "nil" else return _G.tostring(x) end
end

local _select = _G.select
local _unpack = table.unpack or _G.unpack

local _paste, _paste_sep
do
    _paste = function(...)
        local count = _select("#", ...)
        if count == 0 then return "" end

        local result = _to_string(_select(1, ...))
        for i = 2, count do
            result = result .. _to_string(_select(i, ...))
        end
        return result
    end

    _paste_sep = function(sep, ...)
        local count = _select("#", ...)
        if count == 0 then return "" end

        local result = _to_string(_select(1, ...))
        for i = 2, count do
            result = result .. sep .. _to_string(_select(i, ...))
        end
        return result
    end
end

local _error
do
    local _g_error = _G.error
    _error = function(...) _g_error(_paste(...)) end
end

local _assert do
    local _g_assert = _G.assert
    _assert = function(condition, ...) _g_assert(condition, _paste(...))  end
end

local _install_module = function(module)
    for k, v in pairs(module) do
        if not _is_nil(_G[k]) then

        end
    end
end

--- @module Functional
return {
    Scalar = Scalar,
    Vector = Array,
    Array = Array,
    String = String,
    pi = function() return Scalar(math.pi) end,
    tau = function() return Scalar(math.tau) end,

}