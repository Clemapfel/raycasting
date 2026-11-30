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

local _has_ffi, _ffi = pcall(require, "ffi")

--- @module functional
local functional = {}

local _tensor_t = "Tensor"
local _range_t = "Series"
local _series_t = "ArithmeticSeries"
local _series_geom_t = "GeometricSeries"

local _type_name = "type"
local _value_name = "value"
local _state_name = "state"
local _dimension_name = "dimension"

local _unpack_name = "unpack"
local _map_name = "map"
local _collect_name = "collect"
local _iterate_name = "iterate"
local _filter_name = "filter"
local _reverse_name = "reverse"
local _at_name = "at"
local _remove_at_name = "remove_at"
local _insert_at_name = "insert_at"
local _push_back_name = "push_back"
local _push_front_name = "push_front"

local _sum_name = "sum"
local _mean_name = "mean"
local _normalize_name = "normalize"
local _distance_name = "distance"
local _magnitude_name = "magnitude"

local _max_name = "max"
local _min_name = "min"

local _equal_name = "eq"
local _equal_or_lesser_name = "seq"
local _equal_or_greater_name = "geq"
local _lesser_than_name = "less_than"
local _greater_than_name = "greater_than"

local _not_equal_name = "not_eq"
local _not_eqaul_or_lesser_name = "not_seq"
local _not_equal_or_greater_name = "not_geq"
local _not_lesser_than_name = "not_less_than"
local _not_greater_than_name = "not_greater_than"

local is_nan_name = "is_nan"
local is_inf_name = "is_pinf"
local is_negative_inf_name = "is_ninf"
local is_even = "is_even"
local is_odd = "is_odd"

local _dup_name = "dup"
local _dim = "dim"

local _as_string_name = "as_string"
local _as_tensor_name = "as_tensor"

local _add_name = "add"
local _subtract_name = "sub"
local _multiply_name = "mul"
local _divide_name = "div"
local _modulo_name = "mod"
local _power_name = "pow"
local _idiv_name = "idiv"
local _reciprocal_name = "reciprocal"
local _sqrt_name = "sqrt"
local _exp_e_name = "exp"
local _exp_10_name = "exp10"
local _log_e_name = "log"
local _log_10_name = "log10"
local _cos_name = "cos"
local _sin_name = "sin"
local _tan_name = "tan"
local _tanh_name = "tanh"
local _half_name = "half"
local _double_name = "double"
local _linlin_name = "linlin"
local _linexp_name = "linexp"
local _clamp_name = "clamp"
local _clip_name = "clip"
local _softclip_name = "softclip"
local _mix_name = "mix"
local _fract_name = "fract"
local _sign_name = "sign"
local _smoothstep_name = "smoothstep"
local _ceil_name = "ceil"
local _floor_name = "floor"
local _round_name = "round"
local _abs_name = "abs"
local _to_radians_name = "as_radians"
local _to_degrees_name = "to_degrees"

local _typecheck = function(scope, ...)
    for i = 1, select("#", ...), 2 do
        local x = select(i, ...)
        local expected = select(i + 1, ...)
        local native = _typeof(x)
        local actual = native
        local valid = native == expected

        if native == _table_t then
            actual = _G.rawget(x, _type_name) or native
            valid = actual == expected
        end

        if not valid then
            _error("In ", scope, ", argument #", (i + 1) / 2,
                ": expected ", expected, ", got ", actual)
        end
    end
end


do
    local _tensor_new, _tensor_new_values

    local _g_rawget, _g_rawset = _G.rawget, _G.rawset
    local _math = _G.math
    local _table = _G.table

    local _floor, _ceil, _abs = _math.floor, _math.ceil, _math.abs
    local _exp, _log = _math.exp, _math.log
    local _cos, _sin, _tan = _math.cos, _math.sin, _math.tan
    local _min, _max = _math.min, _math.max
    local _sqrt = _math.sqrt
    local _pi = _math.pi
    local _huge = _math.huge
    local _log10 = _log(10)

    local _native_tanh = _math.tanh
    local _tanh = _native_tanh or function(x)
        if x > 20 then return 1 end
        if x < -20 then return -1 end
        local e = _exp(2 * x)
        return (e - 1) / (e + 1)
    end

    local _round = function(x)
        if x < 0 then return _ceil(x - 0.5) end
        return _floor(x + 0.5)
    end

    local _clamp = function(x, lo, hi)
        return _min(_max(x, lo), hi)
    end

    local _is_tensor = function(x)
        return _typeof(x) == _table_t and _g_rawget(x, _type_name) == _tensor_t
    end

    local _tensor_values = function(x)
        if _is_tensor(x) then
            return _g_rawget(x, _value_name), _g_rawget(x, _dimension_name)
        end
        return nil, nil
    end

    local _tensor_iterator = function(self, _, control)
        local value = _g_rawget(self, _value_name)
        local dimension = _g_rawget(self, _dimension_name)

        local i = (control == nil) and 1 or (_g_rawget(self, _state_name) + 1)
        local count = (dimension == 0) and 1 or #value

        if i > count then
            _g_rawset(self, _state_name, 0)
            return nil
        end

        _g_rawset(self, _state_name, i)
        return value[i]
    end

    local _tensor_metatable
    do
        _tensor_metatable = {
            __call = _tensor_iterator,

            __newindex = function(self, key, value)
                _error("trying to set property ", key, " of ", _g_rawget(self, _type_name), " but it is immutable")
            end,

            __index = function(self, key)
                local method = _g_rawget(_tensor_metatable, key)
                if method ~= nil then return method end
                _error("trying to access property ", key, " of ", _g_rawget(self, _type_name), ", but this object does not have a property with that name")
            end,

            __tostring = function(self)
                return _paste(_g_rawget(self, _type_name), "(", _paste_sep(", ", _unpack(_g_rawget(self, _value_name))), ")")
            end
        }
        
        local _resolve_elementwise_arg = function(index, i, left, first_arg, identities, ...)
            local arg = _select(index, ...)
            local values, arg_dimension = _tensor_values(arg)
            if values == nil then return arg end
            if arg_dimension == 0 then return values[1] end

            local item = values[i]
            if item ~= nil then return item end

            local identity = identities and identities[index + 1]
            if _typeof(identity) == _function_t then
                return identity(i, left, first_arg)
            end
            return identity
        end

        local _elementwise = function(self, f, identities, ...)
            local value = _g_rawget(self, _value_name)
            local dimension = _g_rawget(self, _dimension_name)
            local old_size = #value
            local scalar_value = (dimension == 0) and value[1] or nil
            local n_args = _select("#", ...)
            local count = old_size
            local target_dimension = dimension

            for i = 1, n_args do
                local arg = _select(i, ...)
                local values, arg_dimension = _tensor_values(arg)
                if values ~= nil and arg_dimension ~= 0 then
                    if target_dimension == 0 then
                        target_dimension = arg_dimension
                    elseif target_dimension ~= arg_dimension then
                        _error("tensor dimension mismatch: expected ", target_dimension, ", got ", arg_dimension)
                    end
                    local arg_size = #values
                    if arg_size > count then count = arg_size end
                end
            end

            local resolved
            if n_args > 5 then resolved = {} end

            for i = 1, count do
                local left = value[i]
                local a1, a2, a3, a4, a5

                if n_args >= 1 then a1 = _resolve_elementwise_arg(1, i, left, nil, identities, ...) end
                if n_args >= 2 then a2 = _resolve_elementwise_arg(2, i, left, a1, identities, ...) end
                if n_args >= 3 then a3 = _resolve_elementwise_arg(3, i, left, a1, identities, ...) end
                if n_args >= 4 then a4 = _resolve_elementwise_arg(4, i, left, a1, identities, ...) end
                if n_args >= 5 then a5 = _resolve_elementwise_arg(5, i, left, a1, identities, ...) end

                local x = left
                if x == nil and dimension == 0 and target_dimension ~= 0 then
                    x = scalar_value
                end

                if x == nil then
                    local identity = identities and identities[1]
                    if _typeof(identity) == _function_t then
                        x = identity(i, nil, a1)
                    else
                        x = identity
                    end
                end

                if n_args == 0 then
                    value[i] = f(x)
                elseif n_args == 1 then
                    value[i] = f(x, a1)
                elseif n_args == 2 then
                    value[i] = f(x, a1, a2)
                elseif n_args == 3 then
                    value[i] = f(x, a1, a2, a3)
                elseif n_args == 4 then
                    value[i] = f(x, a1, a2, a3, a4)
                elseif n_args == 5 then
                    value[i] = f(x, a1, a2, a3, a4, a5)
                else
                    for j = 1, n_args do resolved[j] = _resolve_elementwise_arg(j, i, left, a1, identities, ...) end
                    value[i] = f(x, _unpack(resolved, 1, n_args))
                end
            end

            _g_rawset(self, _dimension_name, target_dimension)
            return self
        end

        local _install = function(name, f, identities)
            _g_rawset(_tensor_metatable, name, function(self, ...)
                return _elementwise(self, f, identities, ...)
            end)
        end

        _g_rawset(_tensor_metatable, _unpack_name, function(self)
            return _unpack(_g_rawget(self, _value_name))
        end)

        _g_rawset(_tensor_metatable, _map_name, function(self, f, ...)
            _assert(_typeof(f) == _function_t, "Tensor:map expects a function")
            local value = _g_rawget(self, _value_name)
            for i = 1, #value do
                value[i] = f(value[i], ...)
            end
            return self
        end)

        _g_rawset(_tensor_metatable, _collect_name, function(self, f, ...)
            _assert(_typeof(f) == _function_t, "Tensor:collect expects a function")
            local value = _g_rawget(self, _value_name)
            local out = {}

            for i = 1, #value do
                out[i] = f(value[i], ...)
            end

            return _tensor_new_values(_g_rawget(self, _dimension_name), out)
        end)

        _g_rawset(_tensor_metatable, _iterate_name, _tensor_iterator)

        _g_rawset(_tensor_metatable, _filter_name, function(self, f, ...)
            _assert(_typeof(f) == _function_t, "Tensor:filter expects a function")
            local value = _g_rawget(self, _value_name)
            local out = {}

            for i = 1, #value do
                if f(value[i], ...) then out[#out + 1] = value[i] end
            end

            return _tensor_new_values(_g_rawget(self, _dimension_name), out)
        end)

        _g_rawset(_tensor_metatable, _reverse_name, function(self)
            local value = _g_rawget(self, _value_name)
            local i, j = 1, #value
            while i < j do
                value[i], value[j] = value[j], value[i]
                i, j = i + 1, j - 1
            end
            return self
        end)

        _g_rawset(_tensor_metatable, _at_name, function(self, index, default)
            _assert(_is_number(index), "Tensor:at expects a numeric 1-based index")
            local result = _g_rawget(self, _value_name)[index]
            if result == nil then return default end
            return result
        end)

        _g_rawset(_tensor_metatable, _remove_at_name, function(self, index)
            _assert(_is_number(index), "Tensor:remove_at expects a numeric 1-based index")
            return _table.remove(_g_rawget(self, _value_name), index)
        end)

        _g_rawset(_tensor_metatable, _insert_at_name, function(self, index, ...)
            _assert(_is_number(index), "Tensor:insert_at expects a numeric 1-based index")
            local value = _g_rawget(self, _value_name)
            local n = _select("#", ...)
            local position = index
            for i = 1, n do
                local item = _select(i, ...)
                local values = _tensor_values(item)
                if values ~= nil then
                    for j = 1, #values do
                        _g_insert(value, position, values[j])
                        position = position + 1
                    end
                else
                    _g_insert(value, position, item)
                    position = position + 1
                end
            end
            if _g_rawget(self, _dimension_name) == 0 and #value > 1 then
                _g_rawset(self, _dimension_name, 1)
            end
            return self
        end)

        local _append_values = function(out, item)
            local values = _tensor_values(item)
            if values ~= nil then
                for i = 1, #values do out[#out + 1] = values[i] end
            else
                out[#out + 1] = item
            end
        end

        _g_rawset(_tensor_metatable, _push_back_name, function(self, ...)
            local value = _g_rawget(self, _value_name)
            for i = 1, _select("#", ...) do
                _append_values(value, _select(i, ...))
            end
            if _g_rawget(self, _dimension_name) == 0 and #value > 1 then
                _g_rawset(self, _dimension_name, 1)
            end
            return self
        end)

        local _g_insert = table.insert
        _g_rawset(_tensor_metatable, _push_front_name, function(self, ...)
            local value = _g_rawget(self, _value_name)
            for i = _select("#", ...), 1, -1 do
                local item = _select(i, ...)
                local values = _tensor_values(item)
                if values ~= nil then
                    for j = #values, 1, -1 do _g_insert(value, 1, values[j]) end
                else
                    _g_insert(value, 1, item)
                end
            end
            if _g_rawget(self, _dimension_name) == 0 and #value > 1 then
                _g_rawset(self, _dimension_name, 1)
            end
            return self
        end)

        _g_rawset(_tensor_metatable, _sum_name, function(self)
            local value = _g_rawget(self, _value_name)
            local result = 0
            for i = 1, #value do result = result + value[i] end
            return result
        end)

        _g_rawset(_tensor_metatable, _mean_name, function(self)
            local value = _g_rawget(self, _value_name)
            local count = #value
            if count == 0 then return 0 end
            local result = 0
            for i = 1, count do result = result + value[i] end
            return result / count
        end)

        _g_rawset(_tensor_metatable, _magnitude_name, function(self)
            local value = _g_rawget(self, _value_name)
            local result = 0
            for i = 1, #value do result = result + value[i] * value[i] end
            return _sqrt(result)
        end)

        _g_rawset(_tensor_metatable, _normalize_name, function(self)
            local value = _g_rawget(self, _value_name)
            local magnitude = _g_rawget(_tensor_metatable, _magnitude_name)(self)
            if magnitude == 0 then return self end
            for i = 1, #value do value[i] = value[i] / magnitude end
            return self
        end)

        _g_rawset(_tensor_metatable, _distance_name, function(self, other)
            local value = _g_rawget(self, _value_name)
            local dimension = _g_rawget(self, _dimension_name)
            local other_values, other_dimension = _tensor_values(other)
            local self_is_scalar = dimension == 0
            local other_is_scalar = other_values == nil or other_dimension == 0
            local count = #value

            if other_values ~= nil and other_dimension ~= 0 then
                if dimension ~= 0 and dimension ~= other_dimension then
                    _error("tensor dimension mismatch: expected ", dimension, ", got ", other_dimension)
                end
                if #other_values > count then count = #other_values end
            end

            local result = 0
            for i = 1, count do
                local x
                if self_is_scalar then x = value[1] else x = value[i] or 0 end

                local y
                if other_values == nil then
                    y = other
                elseif other_is_scalar then
                    y = other_values[1]
                else
                    y = other_values[i] or 0
                end
                local d = x - y
                result = result + d * d
            end
            return _sqrt(result)
        end)

        _install(_add_name, function(x, y) return x + y end, { 0, 0 })
        _install(_subtract_name, function(x, y) return x - y end, { 0, 0 })
        _install(_multiply_name, function(x, y) return x * y end, { 1, 1 })
        _install(_divide_name, function(x, y) return x / y end, { 1, 1 })
        _install(_modulo_name, function(x, y)
            if y == nil then return x end
            return x % y
        end, { 0, nil })
        _install(_power_name, function(x, y) return x ^ y end, { 1, 1 })
        _install(_idiv_name, function(x, y) return _floor(x / y) end, { 1, 1 })

        _install(_max_name, function(x, y) return _max(x, y) end, { -_huge, -_huge })
        _install(_min_name, function(x, y) return _min(x, y) end, { _huge, _huge })

        local _same_value = function(_, x, first_arg)
            if first_arg ~= nil then return first_arg end
            return x
        end
        local _same_as_left = function(_, x) return x end

        _install(_equal_name, function(x, y) return x == y end, { _same_value, _same_as_left })
        _install(_equal_or_lesser_name, function(x, y) return x <= y end, { _same_value, _same_as_left })
        _install(_equal_or_greater_name, function(x, y) return x >= y end, { _same_value, _same_as_left })
        _install(_lesser_than_name, function(x, y) return x < y end, { _same_value, _same_as_left })
        _install(_greater_than_name, function(x, y) return x > y end, { _same_value, _same_as_left })

        _install(_not_equal_name, function(x, y) return x ~= y end, { _same_value, _same_as_left })
        _install(_not_eqaul_or_lesser_name, function(x, y) return not (x <= y) end, { _same_value, _same_as_left })
        _install(_not_equal_or_greater_name, function(x, y) return not (x >= y) end, { _same_value, _same_as_left })
        _install(_not_lesser_than_name, function(x, y) return not (x < y) end, { _same_value, _same_as_left })
        _install(_not_greater_than_name, function(x, y) return not (x > y) end, { _same_value, _same_as_left })

        _install(is_nan_name, function(x) return x ~= x end)
        _install(is_inf_name, function(x) return x == _huge end)
        _install(is_negative_inf_name, function(x) return x == -_huge end)
        _install(is_even, function(x) return x % 2 == 0 end)
        _install(is_odd, function(x) return _abs(x % 2) == 1 end)

        _g_rawset(_tensor_metatable, _dup_name, function(self, count)
            local value = _g_rawget(self, _value_name)
            count = count or 1
            _assert(_is_number(count) and count >= 0 and count == _floor(count), "Tensor:dup expects a non-negative integer")
            local out = {}
            for _ = 1, count do
                for i = 1, #value do out[#out + 1] = value[i] end
            end
            local dimension = _g_rawget(self, _dimension_name)
            if dimension == 0 and count > 1 then dimension = 1 end
            return _tensor_new_values(dimension, out)
        end)

        _g_rawset(_tensor_metatable, _dim, function(self)
            return _g_rawget(self, _dimension_name)
        end)

        _g_rawset(_tensor_metatable, _as_string_name, function(self)
            return _g_rawget(_tensor_metatable, "__tostring")(self)
        end)

        _g_rawset(_tensor_metatable, _as_tensor_name, function(self)
            return _g_rawget(_tensor_metatable, _dup_name)(self)
        end)

        _install(_reciprocal_name, function(x) return 1 / x end)
        _install(_sqrt_name, _sqrt)
        _install(_exp_e_name, _exp)
        _install(_exp_10_name, function(x) return 10 ^ x end)
        _install(_log_e_name, _log)
        _install(_log_10_name, function(x) return _log(x) / _log10 end)

        _install(_cos_name, _cos)
        _install(_sin_name, _sin)
        _install(_tan_name, _tan)
        _install(_tanh_name, _tanh)

        _install(_half_name, function(x) return x * 0.5 end)
        _install(_double_name, function(x) return x * 2 end)

        _install(_linlin_name, function(x, in_min, in_max, out_min, out_max, clip)
            local t = (x - in_min) / (in_max - in_min)
            if clip == "minmax" then t = _clamp(t, 0, 1)
            elseif clip == "min" then t = _max(t, 0)
            elseif clip == "max" then t = _min(t, 1) end
            return out_min + t * (out_max - out_min)
        end, { 0, 0, 1, 0, 1, nil })

        _install(_linexp_name, function(x, in_min, in_max, out_min, out_max, clip)
            local t = (x - in_min) / (in_max - in_min)
            if clip == "minmax" then t = _clamp(t, 0, 1)
            elseif clip == "min" then t = _max(t, 0)
            elseif clip == "max" then t = _min(t, 1) end
            return out_min * ((out_max / out_min) ^ t)
        end, { 0, 0, 1, 1, 10, nil })

        _install(_clamp_name, _clamp, { 0, -_huge, _huge })
        _install(_clip_name, _clamp, { 0, -_huge, _huge })

        _install(_softclip_name, function(x)
            local a = _abs(x)
            if a <= 0.5 then return x end
            return (a - 0.25) / x
        end)

        _install(_mix_name, function(x, y, amount)
            amount = amount or 0.5
            return x + (y - x) * amount
        end, { 0, function(_, x) return x end, 0 })

        _install(_fract_name, function(x) return x - _floor(x) end)
        _install(_sign_name, function(x)
            if x > 0 then return 1 end
            if x < 0 then return -1 end
            return 0
        end)

        _install(_smoothstep_name, function(x, edge0, edge1)
            local t = _clamp((x - edge0) / (edge1 - edge0), 0, 1)
            return t * t * (3 - 2 * t)
        end, { 0, 0, 1 })

        _install(_ceil_name, _ceil)
        _install(_floor_name, _floor)
        _install(_round_name, _round)
        _install(_abs_name, _abs)

        _install(_to_radians_name, function(x)
            return x * _pi / 180
        end)

        _install(_to_degrees_name, function(x)
            return x * 180 / _pi
        end)
    end

    _tensor_new_values = function(dimension, values)
        local out = _new({
            [_type_name] = _tensor_t,
            [_value_name] = values,
            [_state_name] = 1,
            [_dimension_name] = dimension
        })

        setmetatable(out, _tensor_metatable)
        return _tensor_install(out)
    end

    _tensor_new = function(dimension, ...)
        return _tensor_new_values(dimension, { ... })
    end

    functional.scalar = function(v)
        return _tensor_new(0, v)
    end

    functional.array = function(...)
        return _tensor_new(1, ...)
    end

    functional.matrix = function(...)
        return _tensor_new(2, ...)
    end

    functional.tensor = function(n_dimensions, ...)
        return _tensor_new(n_dimensions, ...)
    end
end
do
    local _tuple_iterator = function(self)
        local result = self.values[self.state]
        if result == nil then
            self.state = 1
            return nil
        else
            self.state = self.state + 1
            return _marshal(result)
        end
    end

    local _series_iterator = function(self)
        local from, to, step = _unpack(self.values)
        local result = from + (self.state - 1) * step
        if step == 0 or (step > 0 and result >= to) or (step < 0 and result <= to) then
            self.state = 1
            return nil
        else
            self.state = self.state + 1
            return _marshal(result)
        end
    end

    local _abs = math.abs
    local _series_geom_iterator = function(self)
        local from, to, mul = _unpack(self.values)
        local result = from * (mul ^ (self.state - 1))
        local magnitude, limit = _abs(result), _abs(to)

        if (_abs(mul) >= 1 and magnitude > limit) or (_abs(mul) < 1 and magnitude < limit) then
            return nil
        end

        self.state = self.state + 1
        return result
    end
end

--- @module Functional
return functional