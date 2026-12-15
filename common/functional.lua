io.stdout:setvbuf("no")
io.stderr:setvbuf("no")

local _is_muted = false

local _values = "values"
local _dims = "dims"
local _type = "type"
local _bounds = "bounds"

local _tensor_t = "Tensor"
local _series_t = "Series"

local _g_setmetatable = setmetatable
local _type_to_metatable = {}

local _new_object = function(type, ...)
    local mt = _type_to_metatable[type]
    return _g_setmetatable({
        [_values] = { ... },
        [_type] = type
    }, mt)
end

local _select = _G.select
local _unpack = table.unpack or _G.unpack

local _vararg_i = function(i, ...)
    return _select(i, ...)
end

local _vararg_n = function(...)
    return _select("#", ...)
end

local _vararg_apply = function(f, ...)
    local values = {}

    for i = 1, _vararg_n(...) do
        values[i] = f(_vararg_i(i, ...))
    end

    return _unpack(values)
end

local _to_string = _G.tostring

-- ### ERRORS ###

local _paste, _paste_sep

do
    _paste = function(...)
        local count = _vararg_n(...)
        if count == 0 then return "" end

        local result = _to_string(_select(1, ...))

        for i = 2, count do
            result = result .. _to_string(_select(i, ...))
        end

        return result
    end

    _paste_sep = function(sep, ...)
        local count = _vararg_n(...)
        if count == 0 then return "" end

        local separator = _to_string(sep)
        local result = _to_string(_select(1, ...))

        for i = 2, count do
            result = result .. separator .. _to_string(_select(i, ...))
        end

        return result
    end
end

local _error
do
    local _g_error = _G.error

    _error = function(...)
        _g_error("[ERROR] " .. _paste(...), 2)
    end
end

local _warning
do
    local _g_stderr = io.stderr

    _warning = function(...)
        if not _is_muted then
            _g_stderr:write("[WARNING] ", _paste(...), "\n")
        end
    end
end

local _throw_type_error = function(scope, i, expected, got)
    _error(
        "In functional-lua: ",
        scope,
        ": wrong argument type for argument #",
        i,
        ": expected `",
        expected,
        "`, got `",
        got,
        "`"
    )
end

local _throw_vararg_n_error = function(scope, expected, got)
    _error(
        "In functional-lua: ",
        scope,
        ": incorrect number of arguments, expected `",
        expected,
        "`, got `",
        got,
        "`"
    )
end

local _throw_argument_type_error = function(scope, i, from, to)
    _error(
        "In functional-lua: ",
        scope,
        ": unable to convert argument #",
        i,
        " of type `",
        from,
        "` to `",
        to,
        "`"
    )
end

local _throw_coercion_error = function(value, to)
    _error(
        "In functional-lua: unable to convert `",
        value,
        "` to `",
        to,
        "`"
    )
end


-- ### TABLE ###

local _sizeof = function(x)
    return #x
end

local _g_table_insert = table.insert

local _push_back = function(t, to_push)
    _g_table_insert(t, to_push)
end

local _push_front = function(t, to_push)
    _g_table_insert(t, 1, to_push)
end

local _insert_at = function(t, at, to_insert)
    _g_table_insert(t, at, to_insert)
end

local _g_concat = table.concat

local _concat = function(t, sep)
    return _g_concat(t, sep)
end


-- ### TYPE COERCION ###

local _typeof = _G.type

local _native_nil_t = _typeof(nil)
local _native_table_t = _typeof({})
local _native_function_t = _typeof(function() end)
local _native_string_t = _typeof("")
local _native_number_t = _typeof(0)
local _native_boolean_t = _typeof(true)

local _is_nil = function(x)
    return _typeof(x) == _native_nil_t
end

local _is_native_table = function(x)
    return _typeof(x) == _native_table_t
end

local _is_native_number = function(x)
    return _typeof(x) == _native_number_t
end

local _is_native_integer = function(x)
    return _typeof(x) == _native_number_t and x % 1 == 0
end

local _is_native_boolean = function(x)
    return _typeof(x) == _native_boolean_t
end

local _is_native_string = function(x)
    return _typeof(x) == _native_string_t
end

local _is_object = function(x)
    return _typeof(x) == _native_table_t
        and _typeof(x[_type]) == _native_string_t
end

local _is_tensor = function(x)
    return _is_native_table(x) and x[_type] == _tensor_t
end

local _is_series = function(x)
    return _is_native_table(x) and x[_type] == _series_t
end

local _is_scalar = function(x)
    if not _is_tensor(x) then
        return false
    end

    local dims = x[_dims]

    return (#dims == 1 and dims[1] == 1)
        or (#dims == 2 and dims[1] == 1 and dims[2] == 1)
end

local _tensor_element_count = function(x)
    local dims = x[_dims]
    local count = 1

    for i = 1, #dims do
        count = count * dims[i]
    end

    return count
end

local _g_tonumber = tonumber

local function _coerce_number(x)
    if _is_native_number(x) then
        return x
    elseif _is_native_boolean(x) then
        if x == true then
            return 1
        else
            return 0
        end
    elseif _is_nil(x) then
        return 0
    elseif _is_native_string(x) then
        local res = _g_tonumber(x)

        if res == nil then
            _throw_coercion_error(x, _native_number_t)
            return nil
        end

        return res
    elseif _is_scalar(x) then
        return _coerce_number(x[_values][1])
    else
        _throw_coercion_error(x, _native_number_t)
        return nil
    end
end

local _g_tostring = tostring

local function _coerce_string(x)
    if _is_native_string(x) then
        return x
    elseif _is_native_boolean(x) then
        if x == true then
            return "true"
        else
            return "false"
        end
    elseif _is_nil(x) then
        return "nil"
    elseif _is_native_number(x) then
        local res = _g_tostring(x)

        if res == nil then
            _throw_coercion_error(x, _native_string_t)
            return nil
        end

        return res
    elseif _is_scalar(x) then
        return _coerce_string(x[_values][1])
    else
        _throw_coercion_error(x, _native_string_t)
        return nil
    end
end

local function _coerce_boolean(x)
    if _is_native_boolean(x) then
        return x
    elseif _is_native_number(x) then
        if x == 1 then
            return true
        elseif x == 0 then
            return false
        else
            _throw_coercion_error(x, _native_boolean_t)
            return nil
        end
    elseif _is_nil(x) then
        return false
    elseif _is_native_string(x) then
        if x == "true" then
            return true
        elseif x == "false" then
            return false
        else
            _throw_coercion_error(x, _native_boolean_t)
            return nil
        end
    elseif _is_scalar(x) then
        return _coerce_boolean(x[_values][1])
    else
        _throw_coercion_error(x, _native_boolean_t)
        return nil
    end
end

local _new_scalar, _new_array, _new_tensor

local function _coerce_tensor(x)
    if _is_tensor(x) then
        return x
    elseif _is_native_number(x) then
        return _new_scalar(x)
    elseif _is_native_boolean(x) then
        return _new_scalar(_coerce_number(x))
    elseif _is_native_string(x) then
        return _new_scalar(_coerce_number(x))
    else
        _throw_coercion_error(x, _tensor_t)
    end
end

local _print
do
    local _g_stdout = io.stdout
    local _g_write = io.write
    local _g_flush = io.flush

    _print = function(...)
        local n = _vararg_n(...)

        if n == 0 then
            _g_write("nil\n")
            return
        end

        for i = 1, n do
            local value = _vararg_i(i, ...)
            _g_write(_coerce_string(value))
        end

        _g_write("\n")
        _g_flush(_g_stdout)
    end
end


-- ### TENSOR ###

local _pi = math.pi
local _tau = 2 * math.pi

local _tensor_cleartext_t = function(x, y, ...)
    if y == nil or (x == 1 and y == 1) then
        return "Scalar"
    elseif x == 1 then
        return _concat({ "Vector<", y, ">" })
    else
        local dims = { x, y, ... }
        local dim_strings = {}

        for i = 1, #dims do
            dim_strings[i] = _coerce_string(dims[i])
        end

        return "Tensor<" .. _concat(dim_strings, ", ") .. ">"
    end
end

local _tensor_dimensions_match = function(a, b)
    local a_dims, b_dims = a[_dims], b[_dims]

    if #a_dims ~= #b_dims then
        return false
    end

    for i = 1, #a_dims do
        if a_dims[i] ~= b_dims[i] then
            return false
        end
    end

    return true
end

local _g_pcall = _G.pcall

local _assert_apply_result = function(value, scope)
    local ok, result = _g_pcall(_coerce_tensor, value)

    if not ok then
        local got = _is_object(value) and value[_type] or _typeof(value)

        _error(
            "In ",
            scope,
            ": function returned `",
            got,
            "`, which cannot be coerced to `Scalar`"
        )
    end

    if not _is_scalar(result) then
        _error(
            "In ",
            scope,
            ": function returned `",
            _tensor_cleartext_t(_unpack(result[_dims])),
            "`, expected `Scalar`"
        )
    end

    return result[_values][1]
end

local function _apply_recursive(value, f, scope, ...)
    if _is_tensor(value) then
        local values = value[_values]
        local count = _tensor_element_count(value)

        for i = 1, count do
            values[i] = _apply_recursive(values[i], f, scope, ...)
        end

        return value
    elseif _is_native_table(value) then
        for i = 1, _sizeof(value) do
            value[i] = _apply_recursive(value[i], f, scope, ...)
        end

        return value
    else
        return _assert_apply_result(f(value, ...), scope)
    end
end

local function recurse_mutate(x, to_call, ...)
    local function recurse_inner(value, ...)
        if _is_tensor(value) then
            local values = value[_values]
            local count = _tensor_element_count(value)

            for i = 1, count do
                values[i] = recurse_inner(values[i], ...)
            end

            return value
        elseif _is_native_table(value) then
            for i = 1, _sizeof(value) do
                value[i] = recurse_inner(value[i], ...)
            end

            return value
        else
            return to_call(value, ...)
        end
    end

    recurse_inner(x, ...)
    return x
end

local function recurse_constant(x, to_call, ...)
    local function recurse_inner(value, ...)
        if _is_tensor(value) then
            local values = value[_values]
            local count = _tensor_element_count(value)

            for i = 1, count do
                recurse_inner(values[i], ...)
            end
        elseif _is_native_table(value) then
            for i = 1, _sizeof(value) do
                recurse_inner(value[i], ...)
            end
        else
            to_call(value, ...)
        end
    end

    recurse_inner(x, ...)
    return x
end

_type_to_metatable[_tensor_t] = {
    __call = function(self)
        local values = self[_values]
        local count = _tensor_element_count(self)
        local index = 0

        return function()
            index = index + 1

            if index <= count then
                return values[index]
            end
        end
    end,

    __tostring = function(self)
        local dim_list = {}
        local dims = self[_dims]

        for i = 1, #dims do
            _push_back(dim_list, _coerce_string(dims[i]))
        end

        if #dim_list == 0 then
            dim_list = { "0" }
        end

        local values = {}
        local tensor_values = self[_values]
        local count = _tensor_element_count(self)

        for i = 1, count do
            values[i] = _g_tostring(tensor_values[i])
        end

        return _concat({
            "Tensor<",
            _concat(dim_list, ","),
            ">(",
            _concat(values, ", "),
            ")"
        })
    end,

    typename = function(self)
        return _tensor_cleartext_t(_unpack(self[_dims]))
    end,

    print = function(self)
        _print(_g_tostring(self))
    end,

    apply = function(self, f, ...)
        _apply_recursive(self, f, "Tensor.apply", ...)
        return self
    end,

    apply_at = function(self, index, f, ...)
        if not _is_native_integer(index) then
            _throw_type_error("Tensor.apply_at", 1, "Integer")
        end

        local values = self[_values]
        local count = _tensor_element_count(self)

        if index < 1 or index > count then
            _error(
                "In Tensor.apply_at: no element exists at index `",
                index,
                "` (valid range: 1..",
                count,
                ")"
            )
        end

        values[index] = _apply_recursive(
            values[index],
            f,
            "Tensor.apply_at",
            ...
        )

        return self
    end,

    add = function(self, x)
        x = _coerce_number(x)

        return recurse_mutate(self, function(v)
            return v + x
        end)
    end
}

_new_scalar = function(x)
    local self = _new_object(_tensor_t, x)
    self[_dims] = { 1, 1 }

    return self
end

_new_array = function(...)
    local values = {}

    for i = 1, _vararg_n(...) do
        values[i] = _coerce_tensor(_vararg_i(i, ...))
    end

    local self = _new_object(_tensor_t, _unpack(values))
    self[_dims] = { 1, #values }

    return self
end


-- ### SERIES ###

_type_to_metatable[_series_t] = {
    __call = function(self)
        local from, to, step = _unpack(self[_bounds])

        from = _coerce_number(from)
        to = _coerce_number(to)
        step = _coerce_number(step)

        local current = from - step

        return function()
            current = current + step

            if (step > 0 and current <= to)
                or (step < 0 and current >= to) then
                return current
            end
        end
    end
}

local _new_series = function(from, to, step)
    local self = _new_object(_series_t, nil)
    self[_bounds] = { from, to, step }

    return self
end


-- ### STRING ###

local _string_t = "String"

_type_to_metatable[_string_t] = {

}

local _new_string = function(str)
    local self = _new_object(_string_t, str)

    return self
end


-- ### MODULE ###

for type, metatable in pairs(_type_to_metatable) do
    metatable.__type = type
    metatable.__index = metatable
end

return {
    install = function(self)
        for k, v in pairs(self) do
            if not _is_nil(_G[k]) and _G[k] ~= v then
                _warning(
                    "when trying to call `install`. `",
                    k,
                    "` is already assigned in the global environment. It will be overridden"
                )
            end

            _G[k] = v
        end
    end,

    mute = function()
        _is_muted = true
    end,

    unmute = function()
        _is_muted = false
    end,

    Nil = function(...)
        if not _is_muted then
            if _vararg_n(...) ~= 0 then
                _throw_vararg_n_error("Nil", 0, _vararg_n(...))
                return nil
            end
        end

        return _new_scalar(nil)
    end,

    Pi = function(...)
        if not _is_muted then
            if _vararg_n(...) ~= 0 then
                _throw_vararg_n_error("Pi", 0, _vararg_n(...))
                return nil
            end
        end

        return _new_scalar(_pi)
    end,

    Scalar = function(...)
        local count = _vararg_n(...)
        local first = _vararg_i(1, ...)

        if not _is_muted then
            if count ~= 1 then
                _throw_vararg_n_error("Scalar", 1, count)
                return nil
            end
        end

        return _new_scalar(first)
    end,

    Array = function(...)
        return _new_array(...)
    end,

    Matrix = function(n_rows, n_columns, ...)
        local count = _vararg_n(...)
        local expected = n_rows * n_columns

        if not _is_muted and count ~= expected then
            _throw_vararg_n_error("Matrix", expected, count)
        end

        local values = {}

        for i = 1, count do
            values[i] = _coerce_tensor(_vararg_i(i, ...))
        end

        local self = _new_object(_tensor_t, _unpack(values))
        self[_dims] = { n_rows, n_columns }

        return self
    end,

    RGBA = function(r, g, b, a)
        if r == nil then r = 0 end
        if g == nil then g = 0 end
        if b == nil then b = 0 end
        if a == nil then a = 1 end

        return _new_array(
            _new_scalar(r),
            _new_scalar(g),
            _new_scalar(b),
            _new_scalar(a)
        )
    end,

    Series = function(from, to, step)
        if from == nil then
            from = 0
        end

        if to == nil then
            to = from
        end

        if step == nil then
            step = from <= to and 1 or -1
        end

        if step == 0 then
            _error("In functional-lua: Series: step cannot be zero")
            return nil
        end

        return _new_series(
            _new_scalar(from),
            _new_scalar(to),
            _new_scalar(step)
        )
    end
}