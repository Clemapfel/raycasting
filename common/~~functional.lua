
io.stdout:setvbuf("no")
io.stderr:setvbuf("no")

-- ### DECLARATIONS ###

local Series, Scalar, Array, Tensor

-- ### COMMON ###

-- ### CACHE ###

local _g_setmetatable = _G.setmetatable
local _g_rawset = _G.rawset
local _g_error = _G.error
local _g_assert = _G.assert
local _g_typeof = _G.type
local _g_select = _G.select
local _g_unpack = table.unpack or _G.unpack
local _g_tonumber = _G.tonumber
local _g_tostring = _G.tostring
local _g_pcall = _G.pcall

local _g_table_insert = table.insert
local _g_table_remove = table.remove
local _g_concat = table.concat

local _g_abs = math.abs
local _g_min = math.min
local _g_max = math.max
local _g_floor = math.floor
local _g_ceil = math.ceil
local _g_sin = math.sin
local _g_cos = math.cos

local _g_pi = math.pi
local _g_tau = 2 * math.pi

local _g_stdout = io.stdout
local _g_stderr = io.stderr
local _g_write = io.write
local _g_flush = io.flush

local _table_new_impl = function(n)
    return {}
end

local _g_table_new = function(n)
    return _table_new_impl(n)
end

local _try = function(f, ...)
    local results = { _g_pcall(f, ...) }

    if results[1] == true then
        _g_table_remove(results, 1)
        return _g_unpack(results)
    else
        _g_error(results[2], 2)
        return nil
    end
end

_try(require, "table.new")

if table.new ~= nil then
    _table_new_impl = function(n)
        return table.new(n)
    end
end

-- ### STATE ###

local _is_muted = false

local _type = "type"
local _values = "values"
local _dims = "dims"

local _tensor_t = "Tensor"

local _series_t = "Series"
local _series_from = "from"
local _series_to = "to"
local _series_step = "step"

local _type_to_metatable = {}

local _native_nil_t = _g_typeof(nil)
local _native_table_t = _g_typeof({})
local _native_function_t = _g_typeof(function() end)
local _native_string_t = _g_typeof("")
local _native_number_t = _g_typeof(0)
local _native_boolean_t = _g_typeof(true)

-- ### VARARG ###

local _vararg_i = function(i, ...)
    return _g_select(i, ...)
end

local _vararg_n = function(...)
    return _g_select("#", ...)
end

local _vararg_apply = function(f, ...)
    local values = {}

    for i = 1, _vararg_n(...) do
        values[i] = f(_vararg_i(i, ...))
    end

    return _g_unpack(values)
end

-- ### STRING ###

local _paste, _paste_sep

do
    _paste = function(...)
        local count = _vararg_n(...)
        if count == 0 then return "" end

        local result = _g_tostring(_g_select(1, ...))

        for i = 2, count do
            result = result .. _g_tostring(_g_select(i, ...))
        end

        return result
    end

    _paste_sep = function(sep, ...)
        local count = _vararg_n(...)
        if count == 0 then return "" end

        local separator = _g_tostring(sep)
        local result = _g_tostring(_g_select(1, ...))

        for i = 2, count do
            result = result .. separator .. _g_tostring(_g_select(i, ...))
        end

        return result
    end
end

-- ### ERRORS ###

local _error = function(...)
    _g_error("[ERROR] " .. _paste(...), 2)
end

local _warning = function(...)
    if not _is_muted then
        _g_stderr:write("[WARNING] ", _paste(...), "\n")
    end
end

local _assert = function(condition, ...)
    if condition ~= true then
        _g_stderr:write("[ERROR] assertion failed: ", _paste(...), "\n")
    end
end

local _throw_type_error = function(scope, i, expected, got)
    _error("In functional-lua: ", scope, ": wrong argument type for argument #", i, ": expected `", expected, "`, got `", got, "`")
end

local _throw_vararg_n_error = function(scope, expected, got)
    _error("In functional-lua: ", scope, ": incorrect number of arguments, expected `", expected, "`, got `", got, "`")
end

local _throw_argument_type_error = function(scope, i, from, to)
    _error("In functional-lua: ", scope, ": unable to convert argument #", i, " of type `", from, "` to `", to, "`")
end

local _throw_coercion_error = function(value, to)
    _error("In functional-lua: unable to convert `", value, "` to `", to, "`")
end

-- ### TABLE ###

local _sizeof = function(x)
    return #x
end

local _push_back = function(t, to_push)
    _g_table_insert(t, to_push)
end

local _push_front = function(t, to_push)
    _g_table_insert(t, 1, to_push)
end

local _insert_at = function(t, at, to_insert)
    _g_table_insert(t, at, to_insert)
end

local _concat = function(t, sep)
    return _g_concat(t, sep)
end

-- ### TYPE CHECKING ###

local _is_nil = function(x)
    return _g_typeof(x) == _native_nil_t
end

local _is_native_table = function(x)
    return _g_typeof(x) == _native_table_t
end

local _is_native_number = function(x)
    return _g_typeof(x) == _native_number_t
end

local _is_native_integer = function(x)
    return _g_typeof(x) == _native_number_t and x % 1 == 0
end

local _is_native_boolean = function(x)
    return _g_typeof(x) == _native_boolean_t
end

local _is_native_string = function(x)
    return _g_typeof(x) == _native_string_t
end

local _is_object = function(x)
    return _is_native_table(x) and _g_typeof(x[_type]) == _native_string_t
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

-- ### OBJECT ###

local _new_object = function(type, values, _)
    local mt = _type_to_metatable[type]

    _g_assert(_ == nil)
    _g_assert(mt ~= nil and mt.__index ~= nil)

    return _g_setmetatable({
        [_values] = values,
        [_type] = type
    }, mt)
end

-- ### COERCION ###

local _coerce_number
local _coerce_string
local _coerce_boolean
local _coerce_tensor

_coerce_number = function(x)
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

_coerce_string = function(x)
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

_coerce_boolean = function(x)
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

local _new_scalar
local _new_array
local _new_tensor

_coerce_tensor = function(x)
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
        return nil
    end
end

-- ### PRINT ###

local _print = function(...)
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

-- ### NUMBERS ###

local _is_finite_number = function(x)
    return _is_native_number(x)
        and x == x
        and x ~= math.huge
        and x ~= -math.huge
end

local _coerce_finite_number = function(x, scope)
    local value = _coerce_number(x)

    if not _is_finite_number(value) then
        _error("In ", scope, ": expected a finite number")
    end

    return value
end

-- ### SERIES ###

do
    local _series_unpack = function(x)
        return x[_series_from], x[_series_to], x[_series_step]
    end

    local _series_coerce_step = function(value, scope)
        local step = _coerce_finite_number(value, scope)

        if step == 0 then
            _error("In ", scope, ": step cannot be zero")
        end

        return step
    end

    local _series_mt

    _series_mt = {
        __call = function(self)
            local from, to, step = self:unpack()
            local distance = (to - from) / step

            if distance < 0 then
                return function()
                    return nil
                end
            end

            local epsilon = 1e-12 * _g_max(1, _g_abs(distance))
            local max_index = _g_floor(distance + epsilon)
            local index = 0

            return function()
                if index <= max_index then
                    local value = from + index * step
                    index = index + 1
                    return value
                end
            end
        end,

        __index = function(self, key)
            local member = _series_mt[key]

            if member ~= nil then
                return member
            end

            _error("In Series: trying to access property `", key, "` of `", self:serialize(), "`, but no such property exists")
        end,

        __newindex = function(self, key, value)
            _error("In Series: trying to modify property `", key, "` of `", self:serialize(), "`, but no such property exists")
        end,

        __tostring = function(self)
            return self:serialize()
        end,

        serialize = function(self)
            local from, to, step = _series_unpack(self)

            return _g_concat({
                _series_t,
                "(",
                _g_tostring(from),
                ", ",
                _g_tostring(to),
                ", ",
                _g_tostring(step),
                ")"
            })
        end,

        deserialize = function(self, str)
            if not _is_native_string(str) then
                _error("In Series.deserialize: expected a string")
            end

            local from_text, to_text, step_text = str:match("^%s*Series%s*%(%s*([^,]+)%s*,%s*([^,]+)%s*,%s*([^,]+)%s*%)%s*$")

            if from_text == nil then
                _error("In Series.deserialize: invalid format `", str, "`, expected `Series(from, to, step)`")
            end

            local from = _g_tonumber(from_text)
            local to = _g_tonumber(to_text)
            local step = _g_tonumber(step_text)

            if from == nil or to == nil or step == nil then
                _error("In Series.deserialize: unable to parse numeric bounds from `", str, "`")
            end

            from = _coerce_finite_number(from, "Series.deserialize")
            to = _coerce_finite_number(to, "Series.deserialize")
            step = _series_coerce_step(step, "Series.deserialize")

            _g_rawset(self, _series_from, from)
            _g_rawset(self, _series_to, to)
            _g_rawset(self, _series_step, step)

            return self
        end,

        equals = function(self, other)
            if not _is_series(other) then
                return false
            end

            return self[_series_from] == other[_series_from]
                and self[_series_to] == other[_series_to]
                and self[_series_step] == other[_series_step]
        end,

        print = function(self)
            _print(self:serialize())
            return self
        end,

        collect = function(self)
            local from, to, step = _series_unpack(self)
            local values = _g_table_new((from - to) / step)
            return Array(values)
        end,

        apply = function(self, f)
            local from = _coerce_finite_number(f(self[_series_from]), "Series.apply")
            local to = _coerce_finite_number(f(self[_series_to]), "Series.apply")
            local step = self[_series_step]

            if from > to and step > 0 then
                step = -step
            elseif from < to and step < 0 then
                step = -step
            end

            _g_rawset(self, _series_from, from)
            _g_rawset(self, _series_to, to)
            _g_rawset(self, _series_step, step)

            return self
        end,

        get_from = function(self)
            return self[_series_from]
        end,

        set_from = function(self, value)
            value = _coerce_finite_number(value, "Series.set_from")
            _g_rawset(self, _series_from, value)
            return self
        end,

        get_to = function(self)
            return self[_series_to]
        end,

        set_to = function(self, value)
            value = _coerce_finite_number(value, "Series.set_to")
            _g_rawset(self, _series_to, value)
            return self
        end,

        get_step = function(self)
            return self[_series_step]
        end,

        set_step = function(self, value)
            value = _series_coerce_step(value, "Series.set_step")
            _g_rawset(self, _series_step, value)
            return self
        end,

        unpack = function(self)
            return _series_unpack(self)
        end,

        add = function(self, x)
            x = _coerce_finite_number(x, "Series.add")

            _g_rawset(self, _series_from, self[_series_from] + x)
            _g_rawset(self, _series_to, self[_series_to] + x)

            return self
        end,

        subtract = function(self, x)
            x = _coerce_finite_number(x, "Series.subtract")

            _g_rawset(self, _series_from, self[_series_from] - x)
            _g_rawset(self, _series_to, self[_series_to] - x)

            return self
        end,

        multiply = function(self, x)
            x = _coerce_finite_number(x, "Series.multiply")

            if x == 0 then
                _error("In Series.multiply: multiplier cannot be zero")
            end

            _g_rawset(self, _series_from, self[_series_from] * x)
            _g_rawset(self, _series_to, self[_series_to] * x)
            _g_rawset(self, _series_step, self[_series_step] * x)

            return self
        end,

        divide = function(self, x)
            x = _coerce_finite_number(x, "Series.divide")

            if x == 0 then
                _error("In Series.divide: division by zero")
            end

            _g_rawset(self, _series_from, self[_series_from] / x)
            _g_rawset(self, _series_to, self[_series_to] / x)
            _g_rawset(self, _series_step, self[_series_step] / x)

            return self
        end
    }

    _type_to_metatable[_series_t] = _series_mt

    Series = function(from, to, step)
        if from == nil then
            from = 0
        else
            from = _coerce_finite_number(from, "Series")
        end

        if to == nil then
            to = from
        else
            to = _coerce_finite_number(to, "Series")
        end

        if step == nil then
            step = from <= to and 1 or -1
        else
            step = _series_coerce_step(step, "Series")
        end

        local self = _new_object(_series_t, nil)

        _g_rawset(self, _series_from, from)
        _g_rawset(self, _series_to, to)
        _g_rawset(self, _series_step, step)

        return self
    end
end

-- ### TENSOR ###

do
    local _tensor_element_count = function(x)
        local dims = x[_dims]
        local count = 1

        for i = 1, #dims do
            count = count * dims[i]
        end

        return count
    end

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

    local _assert_apply_result = function(value, scope)
        local ok, result = _g_pcall(_coerce_tensor, value)

        if not ok then
            local got = _is_object(value) and value[_type] or _g_typeof(value)
            _error("In ", scope, ": function returned `", got, "`, which cannot be coerced to `Scalar`")
        end

        if not _is_scalar(result) then
            _error("In ", scope, ": function returned `", _tensor_cleartext_t(_g_unpack(result[_dims])), "`, expected `Scalar`")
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

    local function _recurse_mutate(x, to_call, ...)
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

    local function _recurse_non_mutate(x, to_call, ...)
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

    Tensor = {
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
            return _tensor_cleartext_t(_g_unpack(self[_dims]))
        end,

        sizeof = function(self)
            return _tensor_element_count(self)
        end,

        print = function(self)
            _print(_g_tostring(self))
            return self
        end,

        apply = function(self, f, ...)
            _apply_recursive(self, f, "Tensor.apply", ...)
            return self
        end,

        apply_at = function(self, index, f, ...)
            if not _is_native_integer(index) then
                _throw_type_error("Tensor.apply_at", 1, "Integer", _g_typeof(index))
            end

            local values = self[_values]
            local count = _tensor_element_count(self)

            if index < 1 or index > count then
                _error("In Tensor.apply_at: no element exists at index `", index, "` (valid range: 1..", count, ")")
            end

            values[index] = _apply_recursive(values[index], f, "Tensor.apply_at", ...)

            return self
        end,

        add = function(self, x)
            x = _coerce_number(x)

            return _recurse_mutate(self, function(v)
                return v + x
            end)
        end
    }

    _type_to_metatable[_tensor_t] = Tensor

    for _, mt in pairs(_type_to_metatable) do
        if mt.__index == nil then
            mt.__index = mt
        end
    end

    _new_scalar = function(x)
        local self = _new_object(_tensor_t, { x })
        self[_dims] = { 1, 1 }

        return self
    end

    _new_array = function(...)
        local values = {}

        for i = 1, _vararg_n(...) do
            values[i] = _coerce_tensor(_vararg_i(i, ...))
        end

        local self = _new_object(_tensor_t, values)
        self[_dims] = { 1, #values }

        return self
    end

    _new_tensor = function(values, dims)
        local self = _new_object(_tensor_t, values)
        self[_dims] = dims

        return self
    end

    Scalar = function(...)
        local count = _vararg_n(...)
        local first = _vararg_i(1, ...)

        if not _is_muted and count ~= 1 then
            _throw_vararg_n_error("Scalar", 1, count)
            return nil
        end

        return _new_scalar(first)
    end

    Array = function(...)
        return _new_array(...)
    end
end


-- ### TEST ###

if DEBUG then
    local _test = function(id, x)
        _g_assert(_g_typeof(id) == _native_string_t)

        if _g_typeof(x) == _native_function_t then
            x = x()
        end

        _g_assert(_g_typeof(x) == _native_boolean_t, "In _test: condition `", _g_tostring(x), "` does not evaluate to boolean")

        if x == true then
            _print("[PASSED] ", id)
        else
            _print("[FAILED] ", id)
        end
    end

    do
        local a = Series("-1", "+1", 1 / 10)

        a:apply(function(x)
            return 10 * x
        end)

        _test("series serialize", a:serialize() == "Series(-10, 10, 0.1)")
        _test("series deserialize", a:equals(Series():deserialize("Series(-10, 10, 0.1)")))

        a:set_from(0):set_to(1):set_step(1 / 100)

        _test("series collect", a:collect():sizeof() == 101)

        local b = Series(0, 5, 1)
        local count = 0

        for _ in b do
            count = count + 1
        end

        _test("series iteration", count == 6)

        local c = Series(5, 0, -1)
        count = 0

        for _ in c do
            count = count + 1
        end

        _test("series descending iteration", count == 6)

        _test("series invalid step", not _g_pcall(function()
            Series(0, 10, 0)
        end))

        _test("series invalid setter", not _g_pcall(function()
            Series():set_step(0)
        end))

        _test("series arithmetic", Series(0, 4, 1):multiply(2):equals(Series(0, 8, 2)))

        _test("series direction", Series(0, 5, -1):collect():sizeof() == 0)
    end

    do
        local a = Scalar(5)

        _test("scalar typename", a:typename() == "Scalar")
        _test("scalar size", a:sizeof() == 1)

        a:add(5)

        _test("scalar add", a:typename() == "Scalar" and a:sizeof() == 1 and a:apply(function(x)
            return x == 10 and 1 or 0
        end) == a)

        local b = Array(1, 2, 3, 4)

        _test("array size", b:sizeof() == 4)
        _test("array typename", b:typename() == "Vector<4>")

        b:add(1)

        _test("array add", b:apply(function(x)
            return x == 2 or x == 3 or x == 4 or x == 5
        end) == b)

        local c = Array(1, 2, 3)

        c:apply(function(x)
            return x * 2
        end)

        _test("array apply", c:sizeof() == 3 and c:typename() == "Vector<3>")

        local d = Array(1, 2, 3)

        d:apply_at(2, function(x)
            return x * 10
        end)

        _test("array apply_at", d:sizeof() == 3)

        local e = module_placeholder
    end
end

-- ### EXPORT ###

local module = {
    install = function(self)
        for k, v in pairs(self) do
            if not _is_nil(_G[k]) and _G[k] ~= v then
                _warning("when trying to call `install`. `", k, "` is already assigned in the global environment. It will be overridden")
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
        if not _is_muted and _vararg_n(...) ~= 0 then
            _throw_vararg_n_error("Nil", 0, _vararg_n(...))
            return nil
        end

        return _new_scalar(nil)
    end,

    Pi = function(...)
        if not _is_muted and _vararg_n(...) ~= 0 then
            _throw_vararg_n_error("Pi", 0, _vararg_n(...))
            return nil
        end

        return _new_scalar(_g_pi)
    end,

    Scalar = Scalar,

    Array = Array,

    Matrix = function(n_rows, n_columns, ...)
        local count = _vararg_n(...)
        local expected = n_rows * n_columns

        if not _is_muted and count ~= expected then
            _throw_vararg_n_error("Matrix", expected, count)
            return nil
        end

        local values = {}

        for i = 1, count do
            values[i] = _coerce_tensor(_vararg_i(i, ...))
        end

        local self = _new_object(_tensor_t, values)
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

    Series = Series
}

return module
