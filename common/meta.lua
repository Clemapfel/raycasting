require "common.common"

local _noop = function() end
io.stdout:setvbuf("no")

local ASSERT_FIELDS = _G.DEBUG and false

--- @class meta
meta = meta or {}
mt = mt or meta

if _G.type == nil then error("In require(\"common.meta\"): function `type` is not available in the global environment. Was it overwritten or was setfenv called?") end
local _g_type = _G.type

if rt == nil then
    rt = {}

    local function _paste(...)
        local parts = {}
        for i = 1, select("#", ...) do
            parts[i] = tostring((select(i, ...)))
        end
        return table.concat(parts)
    end

    function rt.error(...)
        error(_paste(...), 2)
    end

    function rt.fatal(...)
        local message = _paste(...)
        io.stderr:write("[FATAL] ", debug.traceback(message, 2), "\n")
        error(message, 2)
    end

    function rt.assert(condition, ...)
        if not condition then
            if select("#", ...) == 0 then
                error("assertion failed", 2)
            end
            error(_paste(...), 2)
        end
        return condition
    end
end

-- reserved typenames
local _type_typename = "Type"
local _union_typename = "Union"
local _enum_typename = "Enum"
local _array_typename = "Array"
local _function_typename = "Function"
local _optional_typename = "Optional"

-- shared type data
local _type_to_name = {}
local _name_to_type = {}
local _enum_to_value_to_is_present = {}
local _enum_to_instances = {}
local _class_to_instance_metatable = {}

local _current_instance_hash = 0

-- instance properties
local _set_class_table, _get_metatable, _set_hash, _get_hash, _set_signal_component, _get_signal_component
local _is_reserved_key
do
    local _metatable_index = 1
    local _hash_index = 2
    local _signals_index = 3

    function _is_reserved_key(x)
        return x == _metatable_index or x == _hash_index or x == _signals_index
    end

    function _set_class_table(x, metatable)
        setmetatable(x, metatable)
        rawset(x, _metatable_index, metatable)
    end

    function _get_metatable(x)
        return rawget(x, _metatable_index)
    end

    function _set_hash(x, hash)
        rawset(x, _hash_index, hash)
        _current_instance_hash = _current_instance_hash + 1
    end

    function _get_hash(x)
        return rawget(x, _hash_index)
    end

    function _set_signal_component(x, component)
        rawset(x, _signals_index, component)
    end

    function _get_signal_component(x)
        return rawget(x, _signals_index)
    end
end

local _new_type = function(name, super)
    local metatable = {
        __name = name,
        __super = super,
        __index = super,
        __signals = {},
        __typename = _type_typename,
        __tostring = function(self) return name end,
        __is_native = false,
        __validator = nil,
        __properties = {} -- Table<String, Boolean>
    }

    if ASSERT_FIELDS then
        metatable.__newindex = function(self, key, value)
            metatable.__properties[key] = true
            rawset(self, key, value)
        end
    end

    local type = {}

    _type_to_name[type] = name
    _name_to_type[name] = type

    _set_class_table(type, metatable)
    _set_hash(type, _current_instance_hash)
    _set_signal_component(type, nil)

    return type
end

local _new_native_type = function(typename, isa)
    local res = _new_type(typename)
    local to_override = getmetatable(res)
    to_override.__is_native = true
    return res
end

--- @class meta.Number
meta.Number = _new_native_type("Number")

--- @class meta.Boolean
meta.Boolean = _new_native_type("Boolean")

--- @class meta.String
meta.String = _new_native_type("String")

--- @class meta.Integer
meta.Integer = _new_native_type("Integer")

--- @class meta.Table
meta.Table = _new_native_type("Table")

--- @class meta.Function
meta.Function = _new_native_type("Function")

--- @class meta.Coroutine
meta.Coroutine = _new_native_type("Coroutine")

--- @class meta.Nil
meta.Nil = _new_native_type("Nil")

--- @class meta.CData
meta.CData = _new_native_type("CData")

--- @class meta.UserData
meta.UserData = _new_native_type("UserData")

--- @class meta.Any
meta.Any = _new_native_type("Any")

--- @class meta.Type
meta.Type = _new_native_type(_type_typename)

--- @class meta.Enum
meta.Enum = _new_native_type(_enum_typename)

--- @class meta.Union
meta.Union = _new_native_type(_union_typename)

--- @class meta.Optional
meta.Optional = _new_native_type(_optional_typename)

--- @class meta.Array
meta.Array = _new_native_type(_array_typename)

do
    local function _union_tostring(self)
        local names = {}
        for i, t in ipairs(self.types) do
            names[i] = tostring(t)
        end
        return _union_typename .. "<" .. table.concat(names, ", ") .. ">"
    end

    getmetatable(meta.Union).__call = function(self, ...)
        if select("#", ...) == 0 then rt.error("In meta.Union: number of arguments cannot be 0") end
        local out = _new_native_type(_union_typename)
        local metatable = _get_metatable(out)
        metatable.__typename = _union_typename
        metatable.__tostring = _union_tostring

        for i = 1, select("#", ...) do
            rt.assert(meta.is_type(select(i, ...)), "In meta.Union: for argument #1: expected `Type` got `", meta.typeof(select(i, ...)), "`")
        end

        out.types = { ... }
        return out
    end

    getmetatable(meta.Optional).__call = function(self, ...)
        if select("#", ...) == 0 then rt.error("In meta.Optional: number of arguments cannot be 0") end
        local out = _new_native_type(_union_typename)
        local metatable = _get_metatable(out)
        metatable.__typename = _union_typename
        metatable.__tostring = _union_tostring

        for i = 1, select("#", ...) do
            rt.assert(meta.is_type(select(i, ...)), "In meta.Optional: for argument #1: expected `Type` got `", meta.typeof(select(i, ...)), "`")
        end

        out.types = { meta.Nil, ... }
        return out
    end

    getmetatable(meta.Table).__call = function(self, ...)
        return self -- TODO
    end

    local function _array_tostring(self)
        return _array_typename .. "<" .. tostring(self.type) .. ">"
    end

    local function _function_tostring(self)
        return _function_typename .. "<" .. tostring(self.return_type) .. ">"
    end

    getmetatable(meta.Function).__call = function(self, ...)
        local argument_count = select("#", ...)
        if argument_count ~= 1 then
            rt.error("In meta.Function: wrong number of arguments, expected `1`, got `", argument_count, "`")
        end

        local return_type = select(1, ...)
        rt.assert(meta.is_type(return_type), "In meta.Function: argument #1 is not a type")

        local out = _new_type(_function_typename, meta.Function)
        local metatable = _get_metatable(out)
        metatable.__is_native = true
        metatable.__tostring = _function_tostring
        out.return_type = return_type

        _name_to_type[_function_typename] = meta.Function
        return out
    end

    getmetatable(meta.Array).__call = function(self, ...)
        local argument_count = select("#", ...)
        if argument_count ~= 1 then
            rt.error("In meta.Array: wrong number of arguments, expected `1`, got `", argument_count, "`")
        end

        local element_type = select(1, ...)
        rt.assert(meta.is_type(element_type), "In meta.Array: argument #1 is not a type")

        local out = _new_native_type(_array_typename)
        local metatable = _get_metatable(out)
        metatable.__typename = _array_typename
        metatable.__tostring = _array_tostring
        out.type = element_type
        out.isa = function(x)
            return meta.is_array(x, element_type)
        end

        _name_to_type[_array_typename] = meta.Array
        return out
    end
end

-- reserve typenames
for type in range(
    meta.Number,
    meta.Boolean,
    meta.String,
    meta.Function,
    meta.Coroutine,
    meta.Nil,
    meta.Enum,
    meta.CData,
    meta.UserData,
    meta.Any,
    meta.Table,
    meta.Type,
    meta.Array,
    meta.Enum,
    meta.Union
) do
    local typename = getmetatable(type).__name
    _type_to_name[type] = typename
    _name_to_type[typename] = type
end

-- assertion

function meta.is_number(x)
    return _g_type(x) == "number" and not (x ~= x) -- NaN
end

function meta.is_boolean(x)
    return _g_type(x) == "boolean"
end

function meta.is_string(x)
    return _g_type(x) == "string"
end

function meta.is_integer(x)
    return meta.is_number(x) and (x % 1 == 0)
end

function meta.is_function(x)
    return _g_type(x) == "function"
end

function meta.is_coroutine(x)
    return _g_type(x) == "thread"
end

function meta.is_nil(x)
    return x == nil
end

function meta.is_cdata(x)
    return _g_type(x) == "cdata"
end

function meta.is_userdata(x)
    return _g_type(x) == "userdata"
end

function meta.is_any(x)
    return x ~= nil
end

function meta.is_table(x)
    return _g_type(x) == "table"
end

function meta.is_array(x, element_type)
    if _g_type(x) ~= "table" then return false end
    if element_type == nil then return true end

    for _, element in pairs(x) do
        if not meta.isa(element, element_type) then return false end
    end

    return true
end

function meta.is_love_type(x, type)
    local valid = _g_type(x) == "userdata" and _g_type(x.typeOf) == "function"
    if type == nil then return valid else return x:typeOf(type) end
end

do
    function meta.is_enum(x)
        if _g_type(x) ~= "table" then return false end
        local mt = _get_metatable(x)
        return meta.is_table(mt) and mt.__typename == _enum_typename
    end

    function meta.is_type(x)
        if _g_type(x) ~= "table" then return false end
        local mt = _get_metatable(x)
        return meta.is_table(mt) and (mt.__typename == _type_typename
            or mt.__typename == _union_typename
            or mt.__typename == _enum_typename
            or mt.__typename == _array_typename
        )
    end

    function meta.is_union(x)
        if _g_type(x) ~= "table" then return false end
        local mt = _get_metatable(x)
        return meta.is_table(mt) and mt.__typename == _union_typename and meta.is_table(x.types)
    end

    function meta.is_object(x)
        return getmetatable(x) == _get_metatable(x)
    end
end

function meta.is_enum_value(x, enum)
    local is_present = _enum_to_value_to_is_present[enum]
    if is_present == nil then
        rt.error("In meta.is_enum_value: for argument #2: expected `Enum`, got `", meta.typeof(enum), "`")
        return false
    end

    return is_present[x] == true
end

--- @brief
function meta.is_subtype(type, other_type)
    meta.typecheck(type, meta.Type, other_type, meta.Type)

    local seen = {}
    local current = _get_metatable(type).__super

    while current ~= nil do
        if current == other_type then
            return true
        end

        if seen[current] then
            break
        end

        seen[current] = true
        current = _get_metatable(current).__super
    end

    return type == other_type
end

local _native_to_type = {
    ["nil"] = meta.Nil,
    ["number"] = meta.Number,
    ["string"] = meta.String,
    ["boolean"] = meta.Boolean,
    ["table"] = meta.Table,
    ["function"] = meta.Function,
    ["thread"] = meta.Coroutine,
    ["userdata"] = meta.UserData,
    ["cdata"] = meta.CData,
}

function meta.typeof(x)
    local raw_typename = _g_type(x)
    if raw_typename == "table" then
        local metatable = getmetatable(x)
        if meta.is_table(metatable) and metatable.__typename ~= nil then
            return _name_to_type[metatable.__typename]
        else
            return meta.Table
        end
    else
        return _native_to_type[raw_typename]
    end
end

--- @brief
function meta.get_typename(type)
    meta.typecheck(type, meta.Type)
    return _get_metatable(type).__name
end

-- override native type `isa` tests
for type, validator in pairs({
    [meta.Number] = meta.is_number,
    [meta.Integer] = meta.is_integer,
    [meta.Boolean] = meta.is_boolean,
    [meta.String] = meta.is_string,
    [meta.Table] = meta.is_table,
    [meta.Function] = meta.is_function,
    [meta.Coroutine] = meta.is_coroutine,
    [meta.Nil] = meta.is_nil,
    [meta.CData] = meta.is_cdata,
    [meta.UserData] = meta.is_userdata,
    [meta.Any] = meta.is_any,
    [meta.Type] = meta.is_type,
    [meta.Array] = meta.is_array
}) do
    type.isa = validator
end

function meta.isa(x, type)
    if not meta.is_type(type) then
        rt.error("In meta.isa: for argument #2: expected `Type`, got `", meta.typeof(type), "`")
        return false
    end

    -- union: x must match at least one member
    if meta.is_union(type) then
        for _, other in ipairs(type.types) do
            if meta.isa(x, other) then return true end
        end
        return false
    end

    -- enum: x must be one of the enum's values
    if meta.is_enum(type) then
        return meta.is_enum_value(x, type)
    end

    -- custom validator
    local validator = type.isa
    if validator ~= nil then
        return validator(x)
    end

    -- non-native type: only tables can be instances
    if _g_type(x) ~= "table" then return false end

    -- check inheritance chain
    local seen = {}
    local current = meta.typeof(x)
    while current ~= nil and not seen[current] do
        if current == type then return true end
        seen[current] = true
        local current_metatable = _get_metatable(current)
        if current_metatable == nil then break end
        current = rawget(current_metatable, "__super")
    end

    return false
end

if DEBUG then
    function meta.typecheck_arg_i(x, type, index)
        if not meta.isa(x, type) then
            rt.error("In meta.typecheck_arg_i: wrong type for argument #", index, ": expected `", type, "`, got `", meta.typeof(x), "`")
        end
    end

    function meta.typecheck(...)
        local argument_i = 1
        for i = 1, select("#", ...), 2 do
            local x = select(i + 0, ...)
            local type = select(i + 1, ...)
            if not meta.isa(x, type) then
                rt.error("In meta.typecheck: wrong type for argument #", argument_i, ": expected `", type, "`, got `", meta.typeof(x), "`")
            end
            argument_i = argument_i + 1
        end
    end
else
    meta.typecheck_arg_i = _noop
    meta.typecheck = _noop
end

meta.DISCONNECT_SIGNAL = true
local _install_signals
do
    local _signal_callback_id = 0
    local _throw_no_signal = function(scope, instance, signal)
        rt.error("In ", meta.typeof(instance), ".", scope, ": no signal with id `", signal, "`")
    end

    local _is_blocked = 1
    local _callback_id_to_callback = 2
    local _callback_ids_in_order = 3

    local _disconnect_callback = function(entry, callback_id)
        local callback = entry[_callback_id_to_callback][callback_id]
        entry[_callback_id_to_callback][callback_id] = nil

        local to_remove = nil
        for i, other in ipairs(entry[_callback_ids_in_order]) do
            if other == callback_id then
                to_remove = i
                break
            end
        end

        if to_remove ~= nil then
            table.remove(entry[_callback_ids_in_order], to_remove)
        end

    end

    -- signals
    local _signal_list_handler_ids = function(instance, id)
        meta.typecheck(instance, meta.Any, id, meta.String)

        local component, entry
        component = _get_signal_component(instance)
        if component ~= nil then entry = component[id] end

        if component == nil or entry == nil then
            _throw_no_signal("signal_list_handler_ids", instance, id)
        end

        local out = {}
        for callback_id in keys(entry[_callback_id_to_callback]) do
            table.insert(out, callback_id)
        end
        return out
    end

    local _signal_list_signals = function(instance)
        meta.typecheck(instance, meta.Any)

        local component = _get_signal_component(instance)
        if component == nil then return {} end

        local out = {}
        for id in keys(component) do
            table.insert(out, id)
        end
        return out
    end

    local _signal_connect = function(instance, ...)
        local signal_id, handler, callback
        if select("#", ...) == 2 then
            -- signal_connect(signal_id : String, callback : Function) -> handler
            handler = _signal_callback_id
            _signal_callback_id = _signal_callback_id + 1

            signal_id = select(1, ...)
            callback = select(2, ...)

            meta.typecheck(
                instance, meta.Any,
                signal_id, meta.String,
                callback, meta.Function
            )
        else
            -- signal_connect(handler : Any, signal_id : String, callback : Function) -> handler
            handler = select(1, ...)
            signal_id = select(2, ...)
            callback = select(3, ...)

            meta.typecheck(
                instance, meta.Any,
                signal_id, meta.String,
                handler, meta.Any,
                callback, meta.Function
            )
        end

        local component = _get_signal_component(instance)
        if component == nil then
            local instance_t = meta.get_typename(meta.typeof(instance))
            rt.error("In ", instance_t, ".signal_connect: `", instance_t, "` does not have any signals declared. Was `meta.add_signals` called on this type?")
            return
        end

        local entry = component[signal_id]
        if entry == nil then
            _throw_no_signal("signal_connect", instance, signal_id)
            return
        end

        entry[_callback_id_to_callback][handler] = callback
        table.insert(entry[_callback_ids_in_order], handler)
        return handler
    end

    local _signal_disconnect = function(instance, id, callback_id)
        meta.typecheck(
            instance, meta.Any,
            id, meta.String,
            callback_id, meta.Optional(meta.Any)
        )

        local component, entry
        component = _get_signal_component(instance)

        if component ~= nil then
            entry = component[id]
        end

        if component == nil or entry == nil then
            _throw_no_signal("signal_disconnect", instance, id)
            return
        end

        if callback_id == nil then
            instance:signal_disconnect_all(id)
        else
            local callback = entry[_callback_id_to_callback][callback_id]
            if callback == nil then
                rt.error("In ", meta.typeof(instance), ".signal_disconnect: no callback with id `", tostring(callback_id), "` connected to signal `", id, "`")
                return
            end

            _disconnect_callback(entry, callback_id)
        end
    end

    local _signal_try_disconnect = function(instance, id, callback_id)
        meta.typecheck(
            instance, meta.Any,
            id, meta.String,
            callback_id, meta.Optional(meta.Any)
        )

        local component = _get_signal_component(instance)
        if component == nil then
            return false
        end

        local entry = component[id]
        if entry == nil then
            return false
        end

        if callback_id == nil then
            instance:signal_disconnect_all(id)
            return true
        else
            local callback = entry[_callback_id_to_callback][callback_id]
            if callback == nil then
                return false
            end

            _disconnect_callback(entry, callback_id)
            return true
        end
    end

    local _signal_disconnect_all = function(instance, id)
        meta.typecheck(instance, meta.Any, id, meta.Optional(meta.String))

        local component = _get_signal_component(instance)
        if component == nil then
            rt.error("In ", meta.typeof(instance), ".signal_disconnect_all: object `", meta.typeof(instance), "` does not have any signals")
            return
        end

        if id == nil then
            for signal in values(_signal_list_signals(instance)) do
                _signal_disconnect(instance, signal, nil) -- all callbacks
            end
        else
            local entry = component[id]
            if entry == nil then
                _throw_no_signal("signal_disconnect_all", instance, id)
                return
            end

            for callback_id in keys(entry[_callback_id_to_callback]) do
                _disconnect_callback(entry, callback_id)
            end
        end
    end

    local _signal_set_is_blocked = function(instance, id, b)
        meta.typecheck(instance, meta.Any, id, meta.String, b, meta.Boolean)

        local component, entry
        component = _get_signal_component(instance)
        if component ~= nil then
            entry = component[id]
        end

        if component == nil or entry == nil then
            _throw_no_signal("signal_set_is_blocked", instance, id)
            return
        end

        entry[_is_blocked] = b
    end

    local _signal_get_is_blocked = function(instance, id)
        meta.typecheck(instance, meta.Any, id, meta.String)

        local component, entry
        component = _get_signal_component(instance)
        if component ~= nil then entry = component[id] end

        if component == nil or entry == nil then
            _throw_no_signal("signal_set_is_blocked", instance, id)
            return false
        end

        return entry[_is_blocked]
    end

    local _signal_has_signal = function(instance, id)
        meta.typecheck(instance, meta.Any, id, meta.String)

        local component = _get_signal_component(instance)
        if component == nil then
            return false
        end
        return component[id] ~= nil
    end

    local _signal_emit = function(instance, id, ...)
        meta.typecheck(instance, meta.Any, id, meta.String)

        local component, entry
        component = _get_signal_component(instance)
        if component ~= nil then entry = component[id] end

        if component == nil or entry == nil then
            _throw_no_signal("signal_emit", instance, id)
            return
        end

        if entry[_is_blocked] then return end

        local callback_ids = {} -- deep copy since signals could be disconnect during emission
        for i, callback_id in ipairs(entry[_callback_ids_in_order]) do
            if entry[_callback_id_to_callback][callback_id] == nil then
                -- check if key for that callback has gone out of scope, do not insert
            else
                table.insert(callback_ids, callback_id)
            end
        end

        for _, callback_id in ipairs(callback_ids) do
            local callback = entry[_callback_id_to_callback][callback_id]
            if callback ~= nil then
                if callback(instance, ...) == meta.DISCONNECT_SIGNAL then
                    instance:signal_try_disconnect(id, callback_id)
                end
            else
                -- disconnected during emission
                _disconnect_callback(entry, callback_id)
            end
        end

        entry[_callback_ids_in_order] = callback_ids
    end

    local _signal_try_emit = function(instance, id, ...)
        meta.typecheck(instance, meta.Any, id, meta.String)

        local component, entry
        component = _get_signal_component(instance)
        if component ~= nil then entry = component[id] end

        if component == nil or entry == nil or entry[_is_blocked] then
            return false
        end

        local callback_ids = {}
        for _, callback_id in ipairs(entry[_callback_ids_in_order]) do
            table.insert(callback_ids, callback_id)
        end

        local invoked = false
        for _, callback_id in ipairs(callback_ids) do
            local callback = entry[_callback_id_to_callback][callback_id]
            if callback ~= nil then
                invoked = true
                if callback(instance, ...) == meta.DISCONNECT_SIGNAL then
                    instance:signal_try_disconnect(id, callback_id)
                end
            else
                _disconnect_callback(entry, callback_id)
            end
        end

        return invoked
    end

    function _install_signals(instance, type)
        local signals = _get_metatable(type).__signals
        if #signals == 0 then return end

        type.signal_emit = _signal_emit
        type.signal_try_emit = _signal_try_emit
        type.signal_connect = _signal_connect
        type.signal_disconnect = _signal_disconnect
        type.signal_try_disconnect = _signal_try_disconnect
        type.signal_disconnect_all = _signal_disconnect_all
        type.signal_set_is_blocked = _signal_set_is_blocked
        type.signal_get_is_blocked = _signal_get_is_blocked
        type.signal_has_signal = _signal_has_signal
        type.signal_list_handler_ids = _signal_list_handler_ids
        type.signal_list_signals = _signal_list_signals

        for signal_id in values(signals) do
            local component = _get_signal_component(instance)
            if component == nil then
                component = {}
                _set_signal_component(instance, component)
            end

            component[signal_id] = {
                [_is_blocked] = false,
                [_callback_id_to_callback] = meta.make_weak({}, true, false), -- Table<Function>
                [_callback_ids_in_order] = {} -- Table<Integer>
            }
        end
    end
end -- _install_signals

local _default_instantiate = function(self, ...)
    if meta.is_table(select(1, ...)) then
        meta.install(self, select(1, ...))
    end
end

local _print_property_warning = function(instance, name)
    local current = _get_metatable(instance)

    if current.__is_instantiating == true then
        -- during init, note property as valid
        current.__properties[name] = true
        return false
    else
        local start = current
        while current ~= nil do -- iterate supers
            if _G.type(current.__properties) == "table"
                and current.__properties[name] ~= nil
            then
                start.__properties[name] = true -- accelerate future queries
                return false -- print warning
            end

            current = current.__super
        end

        start.__properties[name] = true -- only print warning once
        return true
    end
end

local _override_instance_index = function(self, key)
    local metatable = _get_metatable(self)
    if DEBUG and _print_property_warning(self, key) then
        rt.warning("In `", meta.typeof(self), "`: trying to access property `", key, "`, but it is `nil`")
    end

    return metatable.__super[key]
end

local _override_instance_newindex = function(self, key, value)
    if DEBUG and _print_property_warning(self, key) then
        rt.warning("In `", meta.typeof(self), "`: trying to access property `", key, "`, but it is `nil`")
    end

    return rawset(self, key, value)
end

function meta.class(typename, super)
    meta.typecheck(typename, meta.String, super, meta.Optional(meta.Type))

    local instance_type = _new_type(typename, super)
    local instance_type_metatable = getmetatable(instance_type)

    local has_signals = false
    local supers = {}
    local reverse_supers = {}

    do
        local seen = {}
        local current = instance_type
        repeat
            local current_metatable = getmetatable(current)
            if #current_metatable.__signals > 0 then
                has_signals = true
            end

            if seen[current] then
                -- check for cyclic inheritance
                rt.fatal("In meta.class: cyclic inheritance detected for type: `", typename, "`, multiple super types inherit from `", _type_to_name[current], "`")
            end
            seen[current] = true

            local current_super = current_metatable.__super
            if current_super ~= nil then
                table.insert(supers, current_super)
                table.insert(reverse_supers, 1, current_super)
            end

            current = current_super
        until current == nil
    end

    local instance_metatable = {}
    instance_metatable.__typename = typename
    local instantiate_active = false

    if ASSERT_FIELDS then
        -- in debug mode, safe guard against nil access
        instance_metatable.__properties = {}
        instance_metatable.__super = instance_type
        instance_metatable.__index = _override_instance_index
        instance_metatable.__newindex = _override_instance_newindex
    else
        instance_metatable.__index = instance_type
    end

    _class_to_instance_metatable[instance_type] = instance_metatable

    if PROFILE and rt ~= nil and rt.Profiler ~= nil then
        instance_type_metatable.__newindex = function(self, key, value)
            local region = typename .. ":" .. key
            if type(value) == "function" and rt.Profiler:should_profile(region) then
                local wrapper = function(...)
                    rt.Profiler:start_region(region)
                    local res = { value(...) }
                    rt.Profiler:end_region(region)
                    return table.unpack(res)
                end
                rawset(self, key, wrapper)
            else
                rawset(self, key, value)
            end
        end
    end

    instance_type_metatable.__call = function(self, ...)
        local instance = {}
        _set_class_table(instance, instance_metatable)
        _set_hash(instance, _current_instance_hash)
        _set_signal_component(instance, nil)

        -- inject signals in reverse order
        for current_super in values(reverse_supers) do
            _install_signals(instance, current_super)
        end
        _install_signals(instance, self)

        setmetatable(instance, instance_metatable)

        if DEBUG then
            instance_metatable.__is_instantiating = true
        end

        -- instantiate in order
        for current_super in values(supers) do
            current_super.instantiate(instance)
        end

        self.instantiate(instance, ...)

        if DEBUG then
            instance_metatable.__is_instantiating = false
        end
        return instance
    end

    instance_type.instantiate = _default_instantiate
    return instance_type
end

--- @brief
function meta.abstract_class(typename, super)
    local type = meta.class(typename, super)
    local type_metatable = getmetatable(type)
    type_metatable.__call = function()
        rt.error("In ", typename, "(): trying to instantiated object of type `", typename, "`, but it was declared abstract")
    end
    return type
end

--- @brief
function meta.add_signals(type, ...)
    meta.typecheck(type, meta.Type)
    local metatable = _get_metatable(type)
    for i = 1, select("#", ...) do
        local id = select(i, ...)
        meta.typecheck_arg_i(id, meta.String, 1 + i)
        table.insert(metatable.__signals, id)

        -- register "foo" as SIGNAL_FOO constant
        local constant_name = "SIGNAL_" .. string.upper(id)
        if type[constant_name] ~= nil then
            rt.error("In meta.add_signals: type already has a constant named `", constant_name, "`")
        end

        type[constant_name] = id
    end
end
meta.add_signal = meta.add_signals

--- @brief
function meta.enum(typename, fields)
    meta.typecheck(typename, meta.String, fields, meta.Table)

    local type = _new_type(typename)

    local type_metatable = getmetatable(type)
    type_metatable.__index = function(self, key)
        local result = rawget(fields, key)
        if result == nil then
            rt.error("In meta.enum: trying to access field `", key, "` of enum `", typename, "`, but enum has no such field")
            return nil
        end
        return result
    end

    type_metatable.__newindex = function(_)
        rt.error("In meta.enum: trying to modify enum `", typename, "`, but it is immutable")
        return nil
    end

    type_metatable.__call = function(_)
        rt.error("In meta.enum: trying to call enum type `", typename, "`, but it is not callable")
    end

    type_metatable.__typename = _enum_typename

    local is_present = {}
    for key, value in pairs(fields) do
        is_present[value] = true
    end

    _enum_to_value_to_is_present[type] = is_present
    _enum_to_instances[type] = table.deepcopy(fields)
    return type
end

--- @return Table
function meta.get_enum_values(enum)
    local out = _enum_to_instances[enum]
    if out == nil then
        rt.error("In meta.get_enum_values: object of type `", meta.typeof(enum), "` is not an enum")
        return {}
    else
        return out
    end
end

--- @brief
function meta.get_instance_metatable(type)
    meta.typecheck(type, meta.Type)
    return _class_to_instance_metatable[type]
end

do
    local _default_hash = -1

    --- @return Number
    function meta.hash(instance)
        if instance == nil then return _default_hash end
        return _get_hash(instance) or _default_hash
    end
end

do
    local _tabspace = "    "

    local _serialize_get_indent = function(n_indent_tabs)
        return string.rep(_tabspace, n_indent_tabs)
    end

    local _serialize_insert = function(buffer, ...)
        if buffer == nil then return end
        for i = 1, select("#", ...) do
            local value = select(i, ...)
            table.insert(buffer, value)
        end
    end

    local _serialize_tostring = function(val)
        local ok, out
        if _g_type(val) == "table" then
            local mt = getmetatable(val)
            if _g_type(mt) == "table" then
                local before = rawget(mt, "__tostring")
                rawset(mt, "__tostring", nil)
                ok, out = pcall(tostring, val)
                rawset(mt, "__tostring", before)
            else
                ok, out = pcall(tostring, val)
            end
        else
            ok, out = pcall(tostring, val)
        end

        if ok and _g_type(out) == "string" then return out end
        return "<unprintable " .. _g_type(val) .. ">"
    end

    local function _serialize_safe_comment_str(val)
        local out = _serialize_tostring(val)
        out = string.gsub(out, "[%c]", function(character)
            return string.format("\\%03d", string.byte(character))
        end)
        return string.gsub(out, "%]%]", "] ]")
    end

    local function _serialize_is_type_serializable(value_type)
        return value_type ~= "function"
            and value_type ~= "userdata"
            and value_type ~= "thread"
            and value_type ~= "cdata"
    end

    local function _serialize_is_meta_object(value)
        if _g_type(value) ~= "table" then return false end

        local class_table = _get_metatable(value)
        return _g_type(class_table) == "table"
            and class_table == getmetatable(value)
    end

    local function _serialize_add_member(entries, seen, key, value, bare_key)
        if not seen[key] then
            seen[key] = true
            table.insert(entries, {
                key = key,
                value = value,
                bare_key = bare_key
            })
        end
    end

    local _typename_key = "__typename"
    local _hash_key = "__hash"

    local function _serialize_collect_members(value)
        local entries = {}
        local seen = {}
        local value_is_meta = _serialize_is_meta_object(value)
        local class_table = _get_metatable(value)

        if value_is_meta then
            local typename = rawget(class_table, _typename_key)
            if typename ~= nil then
                _serialize_add_member(entries, seen, _typename_key, typename, true)
            end

            local hash = _get_hash(value)
            if hash ~= nil then
                _serialize_add_member(entries, seen, _hash_key, tostring(hash), true)
            end
        end

        for key, member_value in pairs(value) do
            if not (value_is_meta and _is_reserved_key(key)) then
                _serialize_add_member(entries, seen, key, member_value, false)
            end
        end

        return entries
    end

    local function _serialize_collect_instance_members(instance)
        local entries = {}
        local seen = {}
        local instance_is_meta = _serialize_is_meta_object(instance)
        local instance_class_table = _get_metatable(instance)

        if instance_is_meta then
            local typename = rawget(instance_class_table, "__typename")
            if typename ~= nil then
                _serialize_add_member(entries, seen, "__typename", typename, true)
            end

            local hash = _get_hash(instance)
            if hash ~= nil then
                _serialize_add_member(entries, seen, "__hash", tostring(hash), true)
            end
        end

        -- Instance members take precedence over members defined by its type.
        for key, value in pairs(instance) do
            if not (instance_is_meta and _is_reserved_key(key)) then
                _serialize_add_member(entries, seen, key, value, false)
            end
        end

        -- Walk the type and its complete super chain.
        local current_type
        if instance_is_meta then
            if meta.is_type(instance) then
                current_type = instance
            else
                current_type = rawget(instance_class_table, "__index")
            end
        end

        local visited_types = {}
        while _g_type(current_type) == "table" and not visited_types[current_type] do
            visited_types[current_type] = true

            local type_class_table = _get_metatable(current_type)
            local type_is_meta = _serialize_is_meta_object(current_type)

            for key, value in pairs(current_type) do
                if not (type_is_meta and _is_reserved_key(key)) then
                    _serialize_add_member(entries, seen, key, value, false)
                end
            end

            if type_is_meta then
                current_type = rawget(type_class_table, "__super")
            else
                current_type = nil
            end
        end

        return entries
    end

    local function _serialize_format_key(key, bare_key)
        if bare_key then return key, key end

        local key_type = _g_type(key)
        if key_type == "string" then
            local literal = "[" .. string.format("%q", key) .. "]"
            return literal, literal
        elseif key_type == "number" then
            if key ~= key then
                return "[ 0 / 0 ]", "[ 0 / 0 ]"
            elseif key == math.huge then
                return "[ 1 / 0 ]", "[ 1 / 0 ]"
            elseif key == -math.huge then
                return "[ -1 / 0 ]", "[ -1 / 0 ]"
            end

            local literal = "[" .. tostring(key) .. "]"
            return literal, literal
        elseif key_type == "boolean" then
            local literal = "[" .. tostring(key) .. "]"
            return literal, literal
        end

        return nil, "[<unsupported " .. key_type .. " key: " .. _serialize_safe_comment_str(key) .. ">]"
    end

    local function _serialize_format_value(value)
        local value_type = _g_type(value)
        if value_type == "string" then
            return string.format("%q", value)
        elseif value_type == "number" then
            if value == math.huge then
                return "math.huge"
            elseif value == -math.huge then
                return "-math.huge"
            elseif value ~= value then
                return "(0/0)" -- NaN
            end
            return tostring(value)
        elseif value_type == "boolean" then
            return value and "true" or "false"
        end

        return _serialize_safe_comment_str(value)
    end

    --- @brief
    --- Returns a pretty-printed Lua table containing an instance's own properties
    --- and the properties exposed by its type and its super types.
    function meta.serialize(instance)
        meta.typecheck(instance, meta.Table)
        if instance == nil then return "nil" end

        local buffer = {}
        local members = _serialize_collect_instance_members(instance)
        if #members == 0 then return "{}" end


        local seen = { [instance] = true }
        local stack = {
            {
                members = members,
                indent = 1,
                index = 1,
                suffix = ""
            }
        }

        _serialize_insert(buffer, "{\n")

        while #stack > 0 do
            local frame = stack[#stack]

            if frame.index > #frame.members then
                _serialize_insert(buffer,
                    _serialize_get_indent(frame.indent - 1),
                    "}", frame.suffix, "\n"
                )
                stack[#stack] = nil
            else
                local member = frame.members[frame.index]
                frame.index = frame.index + 1

                local key_literal, key_description = _serialize_format_key(member.key, member.bare_key)
                local row_indent = _serialize_get_indent(frame.indent)
                local value_type = _g_type(member.value)

                if key_literal == nil then
                    _serialize_insert(buffer, row_indent,
                        "--[[ ", key_description, " = ",
                        _serialize_safe_comment_str(member.value), " ]]\n"
                    )
                elseif value_type == "table" then
                    if seen[member.value] then
                        _serialize_insert(buffer, row_indent,
                            "--[[ ", key_description,
                            " = <cyclic/shared table: ",
                            _serialize_safe_comment_str(member.value), "> ]]\n"
                        )
                    else
                        seen[member.value] = true
                        local nested_members = _serialize_collect_members(member.value)

                        if #nested_members == 0 then
                            _serialize_insert(buffer, row_indent, key_literal, " = {},\n")
                        else
                            _serialize_insert(buffer, row_indent, key_literal, " = {\n")
                            table.insert(stack, {
                                members = nested_members,
                                indent = frame.indent + 1,
                                index = 1,
                                suffix = ","
                            })
                        end
                    end
                else
                    local value_literal = _serialize_format_value(member.value)
                    if _serialize_is_type_serializable(value_type) then
                        _serialize_insert(buffer, row_indent,
                            key_literal, " = ", value_literal, ",\n"
                        )
                    else
                        _serialize_insert(buffer, row_indent,
                            "--[[ ", key_description, " = ", value_literal, " ]]\n"
                        )
                    end
                end
            end
        end

        return table.concat(buffer, "")
    end
end

--- @brief
function meta.make_weak(t, weak_keys, weak_values)
    meta.typecheck(t, meta.Table, weak_keys, meta.Optional(meta.Boolean), weak_values, meta.Optional(meta.Boolean))

    local metatable = getmetatable(t)
    if metatable == nil then
        metatable = {}
        setmetatable(t, metatable)
    end

    if weak_keys == nil then weak_keys = true end
    if weak_values == nil then weak_values = true end

    if weak_keys == true and weak_values == true then
        metatable.__mode = "kv"
    elseif weak_keys == true and weak_values == false then
        metatable.__mode = "k"
    elseif weak_keys == false and weak_values == true then
        metatable.__mode = "v"
    else
        metatable.__mode = nil
    end
    return t, metatable
end

--- @brief
function meta.make_immutable(t, recursive, _visited)
    meta.typecheck(t, meta.Table, recursive, meta.Optional(meta.Boolean))
    if recursive == nil then recursive = false end

    -- guard against cycles and shared subtables
    _visited = _visited or {}
    if _visited[t] then
        return t, getmetatable(t)
    end
    _visited[t] = true

    if recursive then
        for _, value in pairs(t) do
            if type(value) == "table" then
                meta.make_immutable(value, recursive, _visited)
            end
        end
    end

    local metatable = getmetatable(t)
    if metatable == nil then
        metatable = {}
        setmetatable(t, metatable)
    end

    metatable.__index = function(_, key)
        local out = rawget(t, key)
        if out == nil then
            rt.error("In meta.make_immutable: trying to access `", key, "` of `", tostring(t), "`, but this value does not exist")
            return nil
        end
        return out
    end

    metatable.__newindex = function(_, key, value)
        rt.error("trying to modify table `", tostring(t), "`, but it is immutable")
    end

    return t, metatable
end

--- @brief
function meta.make_auto_extend(t, recursive)
    meta.typecheck(t, meta.Table, recursive, meta.Optional(meta.Boolean))

    if recursive == nil then recursive = false end
    local metatable = getmetatable(t)
    if metatable == nil then
        metatable = {}
        setmetatable(t, metatable)
    end

    metatable.__index = function(self, key)
        local out = {}
        self[key] = out

        if recursive then
            return meta.make_auto_extend(out, recursive)
        else
            return out
        end
    end

    return t, metatable
end

--- @brief
function meta.set(x, ...)
    if not meta.is_table(x) then return nil end
    for i = 1, select("#", ...), 2 do
        local k, v = select(i, ...)
        x[k] = v
    end
    return x
end

do
    local function _get_internal(x, n, k, ...)
        if n == 0 then return end
        return x[k], _get_internal(x, n - 1, ...)
    end

    --- @brief
    function meta.get(x, ...)
        if not meta.is_table(x) then return nil end
        return _get_internal(x, select("#", ...), ...)
    end
end

--- @brief
function meta.call(x, which, ...)
    return x[which](x, ...)
end

if ASSERT_FIELDS then
    function meta.install(instance, values)
        meta.typecheck(instance, meta.Any, values, meta.Table)
        rt.assert(meta.is_object(instance))
        local metatable = _get_metatable(instance)
        for key, value in pairs(values) do
            if rawget(instance, key) == nil then
                rawset(instance, key, value)
            end

            metatable.__properties[key] = true
        end

        return instance
    end
else
    --- @brief
    function meta.install(instance, values)
        meta.typecheck(instance, meta.Any, values, meta.Table)
        for key, value in pairs(values) do
            if instance[key] == nil then
                instance[key] = value
            end
        end

        return instance
    end
end

--- @brief
function meta.as_singleton(type, ...)
    meta.typecheck(type, meta.Type)
    local instance = type(...)
    _get_metatable(instance).__call = function()
        rt.error("In ", meta.get_typename(type), "(): trying to instantiate type, but is a singleton that cannot be instatiated")
    end

    return instance
end

do
    local function _append_key(parts, key)
        if meta.is_number(key) then
            parts[#parts + 1] = "[" .. tostring(key) .. "]"
        else
            if #parts > 0 then
                parts[#parts + 1] = "."
            end
            parts[#parts + 1] = tostring(key)
        end
    end

    local function _to_key(prefix, key)
        local parts = {}

        for i = 1, #prefix do
            _append_key(parts, prefix[i])
        end

        if key ~= nil then
            _append_key(parts, key)
        end

        return table.concat(parts)
    end

    local function _to_key_path(prefix)
        local path = _to_key(prefix)
        return path == "" and "<root>" or path
    end

    local function _is_meta_schema_node(node)
        return meta.is_table(node) and meta.is_object(node)
    end

    local function _is_reserved_schema_key(node, key)
        return _is_meta_schema_node(node) and _is_reserved_key(key)
    end

    local function _schema_has_field(schema_node, key)
        if _is_reserved_schema_key(schema_node, key) then
            return false
        end

        return rawget(schema_node, key) ~= nil
    end

    local function _validate_input(input, schema_node, prefix, is_active)
        if is_active[input] then
            return false, string.paste(
                "key `",
                _to_key_path(prefix),
                "`: cyclic input table detected"
            )
        end

        is_active[input] = true

        local function fail(message)
            is_active[input] = nil
            return false, message
        end

        --[[
        for key, value in pairs(input) do
            if not _schema_has_field(schema_node, key) then
                return fail(string.paste(
                    "key `",
                    _to_key(prefix, key),
                    "`, expected `nil`, got `",
                    meta.typeof(value),
                    "`"
                ))
            end
        end
        ]]

        local schema_is_meta = _is_meta_schema_node(schema_node)

        for key, schema_t in pairs(schema_node) do
            if not (schema_is_meta and _is_reserved_key(key)) then
                local value = input[key]

                if meta.is_type(schema_t) then
                    if meta.get_typename(schema_t) == _array_typename
                        and schema_t ~= meta.Array
                    then
                        if not meta.is_table(value) then
                            return fail(string.paste(
                                "key `",
                                _to_key(prefix, key),
                                "`: expected `",
                                schema_t,
                                "`, got `",
                                meta.typeof(value),
                                "`"
                            ))
                        end

                        local element_type = schema_t.type
                        local array_prefix = table.deepcopy(prefix)
                        table.insert(array_prefix, key)

                        for array_key, array_value in pairs(value) do
                            if not meta.is_integer(array_key) then
                                return fail(string.paste(
                                    "key `",
                                    _to_key(array_prefix, array_key),
                                    "` is not an integer"
                                ))
                            end

                            if not meta.isa(array_value, element_type) then
                                return fail(string.paste(
                                    "key `",
                                    _to_key(array_prefix, array_key),
                                    "`: expected `",
                                    element_type,
                                    "`, got `",
                                    meta.typeof(array_value),
                                    "`"
                                ))
                            end
                        end
                    elseif not meta.isa(value, schema_t) then
                        return fail(string.paste(
                            "key `",
                            _to_key(prefix, key),
                            "`: expected `",
                            schema_t,
                            "`, got `",
                            meta.typeof(value),
                            "`"
                        ))
                    end
                else
                    if not meta.is_table(value) then
                        return fail(string.paste(
                            "key `",
                            _to_key(prefix, key),
                            "`: expected nested `Table`, got `",
                            meta.typeof(value),
                            "`"
                        ))
                    end

                    local child_prefix = table.deepcopy(prefix)
                    table.insert(child_prefix, key)

                    local success, error_message = _validate_input(
                        value,
                        schema_t,
                        child_prefix,
                        is_active
                    )

                    if not success then
                        return fail(error_message)
                    end
                end
            end
        end

        is_active[input] = nil
        return true, ""
    end

    local function _validate_schema(node, prefix, active)
        if active[node] then
            rt.fatal(
                "In meta.validate_schema: circular schema table detected at key `",
                _to_key_path(prefix),
                "`"
            )
        end

        active[node] = true

        local node_is_meta = _is_meta_schema_node(node)

        for key, value in pairs(node) do
            if not (node_is_meta and _is_reserved_key(key)) then
                if meta.is_type(value) then
                    -- valid schema type
                elseif _g_type(value) == "table" then
                    local child_prefix = table.deepcopy(prefix)
                    table.insert(child_prefix, key)

                    _validate_schema(value, child_prefix, active)
                else
                    rt.fatal(
                        "In meta.validate_schema: malformed schema at key `",
                        _to_key(prefix, key),
                        "`: expected `Type` or a nested table, got `",
                        meta.typeof(value),
                        "`"
                    )
                end
            end
        end

        active[node] = nil
    end

    meta.schema = meta.class("Schema")

    function meta.schema:instantiate(layout)
        if not meta.is_table(layout) then
            rt.error(
                "In meta.schema.instantiate: expected `Table`, got `",
                meta.typeof(layout),
                "`"
            )
        end

        for key in pairs(layout) do
            if _is_reserved_key(key) then
                rt.fatal(
                    "In meta.schema.instantiate: schema field `",
                    _to_key({}, key),
                    "` uses a reserved internal key"
                )
            end

            if self[key] ~= nil then
                rt.fatal(
                    "In meta.schema.instantiate: schema field `",
                    _to_key({}, key),
                    "` conflicts with a member of `Schema`"
                )
            end
        end

        _validate_schema(layout, {}, {})
        meta.install(self, layout)
    end

    function meta.schema:try_validate(x)
        if not DEBUG then return true, "" end

        meta.typecheck(x, meta.Table)

        _validate_schema(self, {}, {})

        return _validate_input(
            x,
            self,
            {},
            {}
        )
    end

    function meta.schema:validate(x)
        if not DEBUG then return true end

        meta.typecheck(x, meta.Table)

        local success, error_message = self:try_validate(x)

        if success == false then
            rt.error("In meta.schema.validate: ", error_message)
        end

        return success
    end
end

return meta
