--- @class Series
local Series

--- @class Boolean
local Boolean

--- @class String
local String

--- @class Scalar
local Scalar

--- @class Array
local Array

--- @class Tensor
local Tensor

do

    io.stdout:setvbuf("no")
    io.stderr:setvbuf("no")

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
    local _g_call = function(f, ...) return f(...) end
    local _g_string_match = string.match
    local _g_string_sub = string.sub
    local _g_string_gsub = string.gsub
    local _g_string_reverse = string.reverse
    local _g_string_find = string.find
    local _g_string_upper = string.upper
    local _g_string_lower = string.lower

    local _g_utf8_len = utf8.len
    local _g_utf8_codes = utf8.codes
    local _g_utf8_offset = utf8.offset
    local _g_utf8_char = utf8.char

    local _g_table_insert = table.insert
    local _g_table_remove = table.remove
    local _g_concat = table.concat

    local _has_table_new, _table_new = _g_pcall(require, "table.new")
    local _g_table_new = _has_table_new and _table_new or function() return {} end

    local _g_abs = math.abs
    local _g_min = math.min
    local _g_max = math.max
    local _g_floor = math.floor
    local _g_ceil = math.ceil
    local _g_sin = math.sin
    local _g_cos = math.cos

    local _g_pi = math.pi
    local _g_tau = 2 * math.pi
    local _g_eps = 1 / 10e7

    local _g_stdout = io.stdout
    local _g_stderr = io.stderr
    local _g_write = io.write
    local _g_flush = io.flush

    local _g_positive_infinity = math.huge
    local _g_negative_infinity = -math.huge
    local _g_nan = 0 / 0
    local _g_random = math.random

    local _native_nil_t = _g_typeof(nil)
    local _native_table_t = _g_typeof({})
    local _native_function_t = _g_typeof(function() end)
    local _native_string_t = _g_typeof("")
    local _native_number_t = _g_typeof(0)
    local _native_boolean_t = _g_typeof(true)

    local _object_type = "type"

    local _series_t = "Series"
    local _series_start = "from"
    local _series_end = "to"
    local _series_step = "step"
    local _series_iterator = "it"

    local _boolean_t = "Boolean"
    local _boolean_value = "value"

    local _string_t = "String"
    local _string_value = "value"
    local _string_index = "index"
    local _string_iterator = "it"

    local _tensor_t = "Tensor"
    local _tensor_data = "data"
    local _tensor_dim = "dim"
    local _tensor_n_rows = "n_rows"
    local _tensor_n_columns = "n_columns"

    local _tensor_type = function(tensor)
        local dims = tensor[_tensor_dim]
        local n_dims = #dims

        local shape = {}
        for i = 1, n_dims do
            shape[i] = _g_tostring(dims[i])
        end
        shape = _g_concat(shape, "x")

        if n_dims == 1 then
            return dims[1] == 1 and "Scalar" or "Array (" .. shape .. ")"
        elseif n_dims == 2 then
            if dims[1] == 1 or dims[2] == 1 then
                return "Array (" .. shape .. ")"
            end

            return "Matrix (" .. shape .. ")"
        end

        return "Tensor (" .. shape .. ")"
    end

    local _vararg_i = function(i, ...)
        return _g_select(i, ...)
    end

    local _vararg_n = function(...)
        return _g_select("#", ...)
    end

    local _vararg_apply = function(f, ...)
        local n = _vararg_n(...)
        local values = {}

        for i = 1, n do
            values[i] = f((_vararg_i(i, ...)))
        end

        return _g_unpack(values, 1, n)
    end

    local _paste, _paste_sep
    do
        _paste = function(...)
            local count = _vararg_n(...)
            if count == 0 then return "" end

            local result = _g_tostring((_g_select(1, ...)))

            for i = 2, count do
                result = result .. _g_tostring((_g_select(i, ...)))
            end

            return result
        end

        _paste_sep = function(sep, ...)
            local count = _vararg_n(...)
            if count == 0 then return "" end

            local separator = _g_tostring(sep)
            local result = _g_tostring((_g_select(1, ...)))

            for i = 2, count do
                result = result .. separator .. _g_tostring((_g_select(i, ...)))
            end

            return result
        end
    end

    local _print = function(...)
        local n = _vararg_n(...)

        if n == 0 then
            _g_write("nil\n")
            return
        end

        for i = 1, n do
            _g_write(_g_tostring((_vararg_i(i, ...))))
        end

        _g_write("\n")
        _g_flush()
    end

    local _error = function(...)
        _g_error("[ERROR] " .. _paste(...), 2)
    end

    local _warning = function(...)
        _g_stderr:write("[WARNING] ", _paste(...), "\n")
    end

    local _assert = function(condition, ...)
        if condition ~= true then
            _g_stderr:write("[ERROR] assertion failed: ", _paste(...), "\n")
        end
    end

    local function _coerce_number(x)
        local x_type = _g_typeof(x)

        if x_type == _native_number_t then
            return x
        elseif x_type == _native_boolean_t then
            return x and 1 or 0
        elseif x_type == _native_string_t then
            local res = _g_tonumber(x)
            if res ~= nil then return res end
        elseif x_type == _native_function_t then
            return _coerce_number(_g_call(x))
        elseif x_type == _native_table_t and x[_object_type] == _tensor_t then
            if x[_tensor_dim] == 1 then
                return _coerce_number(x[_tensor_data][1])
            end
        end

        _error("In _coerce_number: unable to convert `", _g_tostring(x), "` to `Number`")
        return nil
    end

    local function _coerce_boolean(x)
        local x_type = _g_typeof(x)

        if x_type == _native_boolean_t then
            return x
        elseif x_type == _native_number_t then
            if x == 1 then return true end
            if x == 0 then return false end
        elseif x_type == _native_string_t then
            if x == "true" or x == "1" then return true end
            if x == "false" or x == "0" then return false end
        elseif x_type == _native_function_t then
            return _coerce_boolean(_g_call(x))
        elseif x_type == _native_table_t and x[_object_type] == _boolean_t then
            return x[_boolean_value]
        elseif x_type == _native_table_t and x[_object_type] == _tensor_t then
            if x[_tensor_dim] == 1 then
                return _coerce_boolean(x[_tensor_data][1])
            end
        end

        _error("In _coerce_boolean: unable to convert `", _g_tostring(x), "` to `Boolean`")
        return nil
    end

    local function _coerce_string(x)
        local x_type = _g_typeof(x)

        if x_type == _native_string_t then
            return x
        elseif x_type == _native_number_t or x_type == _native_boolean_t then
            return _g_tostring(x)
        elseif x_type == _native_function_t then
            return _coerce_string(_g_call(x))
        elseif x_type == _native_table_t and x[_object_type] == _string_t then
            return x[_string_value]
        elseif x_type == _native_table_t and x[_object_type] == _boolean_t then
            return _g_tostring(x[_boolean_value])
        elseif x_type == _native_table_t and x[_object_type] == _tensor_t and #x[_tensor_dim] == 1 then
            return x[_tensor_data][1]
        end

        _error("In _coerce_string: unable to convert `", _g_tostring(x), "` to `String`")
        return nil
    end

    local _assert_arg_is_nil = function(scope, i, got)
        if _g_typeof(got) == nil then
            _error("In ", scope, ": wrong type for argument #", i, " expected `Nil`, got `", _g_typeof(got), "`")
        end
    end

    local _assert_arg_is_number = function(scope, i, got)
        if _g_typeof(got) ~= _native_number_t or got ~= got then
            _error("In ", scope, ": wrong type for argument #", i, " expected `Number`, got `", _g_typeof(got), "`")
        end
    end

    local _assert_arg_is_boolean = function(scope, i, got)
        if _g_typeof(got) ~= _native_boolean_t then
            _error("In ", scope, ": wrong type for argument #", i, " expected `Boolean`, got `", _g_typeof(got), "`")
        end
    end

    local _assert_arg_is_string = function(scope, i, got)
        if _g_typeof(got) ~= _native_string_t then
            _error("In ", scope, ": wrong type for argument #", i, " expected `String`, got `", _g_typeof(got), "`")
        end
    end

    local _assert_arg_is_function = function(scope, i, got)
        if _g_typeof(got) ~= _native_function_t then
            _error("In ", scope, ": wrong type for argument #", i, " expected `Function`, got `", _g_typeof(got), "`")
        end
    end

    local _assert_arg_is_table = function(scope, i, got)
        if _g_typeof(got) ~= _native_table_t then
            _error("In ", scope, ": wrong type for argument #", i, " expected `Table`, got `", _g_typeof(got), "`")
        end
    end

    local _assert_arg_is_series = function(scope, i, got)
        if _g_typeof(got) ~= _native_table_t or got[_object_type] ~= _series_t then
            _error("In ", scope, ": wrong type for argument #", i, " expected `Series`, got `", _g_typeof(got), "`")
        end
    end

    local _assert_arg_is_tensor = function(scope, i, got)
        if _g_typeof(got) ~= _native_table_t or got[_object_type] ~= _tensor_t then
            _error("In ", scope, ": wrong type for argument #", i, " expected `Tensor`, got `", _g_typeof(got), "`")
        end
    end

    do
        local _series_last_index = function(self)
            local from, to, step = self:unpack()
            if step == 0 then
                _error("In Series: step is `0`, this series is infinitely long")
            end

            local span = (to - from) / step
            if span < 0 then return -1 end
            return _g_floor(span + _g_eps) -- tolerate float rounding
        end

        local _series_value_at = function(self, index)
            if index < 0 or index > _series_last_index(self) then return nil end
            local from, to, step = self:unpack()
            local value = from + index * step
            if (step > 0 and value > to) or (step < 0 and value < to) then
                return to
            end
            return value
        end

        Series = {
            -- generic `for`: stateless, so nested and repeated loops work
            __call = function(self, _, previous)
                local index = 0
                if previous ~= nil then
                    local from, _, step = self:unpack()
                    index = _g_floor((previous - from) / step + 0.5) + 1
                end
                return _series_value_at(self, index)
            end,

            __newindex = function(self, key, value)
                _error("In Series: trying to modify property `", key, "` of `", self:serialize(), "`, but no such property exists")
            end,

            __tostring = function(self)
                return self:serialize()
            end,

            reset = function(self)
                self[_series_iterator] = -1
                return self
            end,

            skip = function(self)
                self[_series_iterator] = _series_last_index(self) + 1
                return self
            end,

            next = function(self)
                local index = _g_min(self[_series_iterator] + 1, _series_last_index(self) + 1)
                self[_series_iterator] = index
                return _series_value_at(self, index)
            end,

            previous = function(self)
                local index = _g_max(self[_series_iterator] - 1, -1)
                self[_series_iterator] = index
                return _series_value_at(self, index)
            end,

            serialize = function(self)
                local from, to, step = self:unpack()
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
                _assert_arg_is_string("Series.deserialize", 1, str)

                local from_text, to_text, step_text = _g_string_match(str, "^%s*" .. _series_t .. "%s*%(%s*([^,]+)%s*,%s*([^,]+)%s*,%s*([^,]+)%s*%)%s*$")

                if from_text == nil then
                    _error("In Series.deserialize: invalid format `", str, "`, expected `Series(from, to, step)`")
                end

                local from = _g_tonumber(from_text)
                local to = _g_tonumber(to_text)
                local step = _g_tonumber(step_text)

                if from == nil or to == nil or step == nil then
                    _error("In Series.deserialize: unable to parse numeric bounds from `", str, "`")
                end

                _g_rawset(self, _series_start, from)
                _g_rawset(self, _series_end, to)
                _g_rawset(self, _series_step, step)

                return self:reset()
            end,

            print = function(self)
                _print(self:serialize())
                return self
            end,

            unpack = function(self)
                return self[_series_start], self[_series_end], self[_series_step]
            end,

            clone = function(self)
                local out = Series(self)
                out[_series_iterator] = self[_series_iterator]
                return out
            end,

            equals = function(self, other)
                _assert_arg_is_table("Series.equals", 1, other)
                return Boolean(self[_series_start] == other[_series_start]
                    and self[_series_end] == other[_series_end]
                    and self[_series_step] == other[_series_step]
                )
            end,

            -- returns a plain table, since `Array` is not implemented yet
            collect = function(self)
                local n = _series_last_index(self) + 1
                if n > 10e9 then
                    _warning("In Series.collect: series has `", n, "` steps, the resulting array may be very large")
                end

                local values = _g_table_new(n, 0)
                for i = 1, n do values[i] = _series_value_at(self, i - 1) end
                return values
            end,

            apply = function(self, f)
                _assert_arg_is_function("Series.apply", 1, f)
                self[_series_start] = _coerce_number(_g_call(f, self[_series_start]))
                self[_series_end] = _coerce_number(_g_call(f, self[_series_end]))
                return self
            end,

            get_start = function(self)
                return self[_series_start]
            end,

            set_start = function(self, x)
                self[_series_start] = _coerce_number(x)
                return self
            end,

            get_end = function(self)
                return self[_series_end]
            end,

            set_end = function(self, x)
                self[_series_end] = _coerce_number(x)
                return self
            end,

            get_step = function(self)
                return self[_series_step]
            end,

            set_step = function(self, x)
                self[_series_step] = _coerce_number(x)
                return self
            end,

            add = function(self, x)
                x = _coerce_number(x)
                self[_series_start] = self[_series_start] + x
                self[_series_end] = self[_series_end] + x
                return self
            end,

            subtract = function(self, x)
                x = _coerce_number(x)
                self[_series_start] = self[_series_start] - x
                self[_series_end] = self[_series_end] - x
                return self
            end,

            -- scales the bounds, keeps the step size; a negative factor flips direction
            multiply = function(self, x)
                x = _coerce_number(x)
                self[_series_start] = self[_series_start] * x
                self[_series_end] = self[_series_end] * x
                if x < 0 then self[_series_step] = -self[_series_step] end
                return self
            end,

            divide = function(self, x)
                x = _coerce_number(x)
                self[_series_start] = self[_series_start] / x
                self[_series_end] = self[_series_end] / x
                if x < 0 then self[_series_step] = -self[_series_step] end
                return self
            end,
        }
        Series.__index = Series

        _g_setmetatable(Series, {
            __call = function(_, ...)
                local from, to, step = ...

                if _g_typeof(from) == _native_table_t
                    and from[_object_type] == _series_t
                then
                    from, to, step = from:unpack()
                else
                    from = from == nil and 0 or _coerce_number(from)
                    if to == nil then to = from else to = _coerce_number(to) end
                    if step == nil then
                        step = from <= to and 1 or -1
                    else
                        step = _coerce_number(step)
                    end
                end

                local self = {}
                self[_object_type] = _series_t
                self[_series_start] = from
                self[_series_end] = to
                self[_series_step] = step
                self[_series_iterator] = -1
                return _g_setmetatable(self, Series)
            end
        })
    end -- Series

    do
        Boolean = {
            __tostring = function(self)
                return self:serialize()
            end,

            serialize = function(self)
                return _boolean_t .. "(" .. _g_tostring(self[_boolean_value]) .. ")"
            end,

            deserialize = function(self, str)
                _assert_arg_is_string("Boolean.deserialize", 1, str)

                local text = _g_string_match(str, "^%s*" .. _boolean_t .. "%s*%(%s*(%w+)%s*%)%s*$")
                if text == nil then
                    _error("In Boolean.deserialize: invalid format `", str, "`, expected `Boolean(value)`")
                end

                self[_boolean_value] = _coerce_boolean(text)
                return self
            end,

            print = function(self)
                _print(self:serialize())
                return self
            end,

            unpack = function(self)
                return self[_boolean_value]
            end,

            apply = function(self, f)
                _assert_arg_is_function("Boolean.apply", 1, f)
                self[_boolean_value] = _coerce_boolean(f(self[_boolean_value]))
                return self
            end,

            bif = function(self, if_true, if_false)
                _assert_arg_is_function("Boolean.if_true", 1, if_true)
                if self[_boolean_value] == true then
                    _g_call(if_true)
                else
                    _assert_arg_is_function("Boolean.if_true", 2, if_false)
                    _g_call(if_false)
                end
            end,

            flip = function(self)
                self[_boolean_value] = not self[_boolean_value]
                return self
            end,

            bor = function(self, x)
                x = _coerce_boolean(x)
                self[_boolean_value] = self[_boolean_value] or x
                return self
            end,

            band = function(self, x)
                x = _coerce_boolean(x)
                self[_boolean_value] = self[_boolean_value] and x
                return self
            end,

            bxor = function(self, x)
                x = _coerce_boolean(x)
                self[_boolean_value] = self[_boolean_value] ~= x
                return self
            end,
        }
        Boolean.__index = Boolean

        _g_setmetatable(Boolean, {
            __call = function(_, x)
                x = _coerce_boolean(x)

                local self = _g_setmetatable({}, Boolean)
                self[_object_type] = _boolean_t
                self[_boolean_value] = x
                return self
            end
        })
    end -- Boolean

    do
        local _characters = function(str)
            local out = {}
            for _, codepoint in _g_utf8_codes(str) do
                out[#out + 1] = _g_utf8_char(codepoint)
            end
            return out
        end

        local _character_count = function(str)
            return _g_utf8_len(str)
        end

        local _character_at = function(str, index)
            local count = _character_count(str)
            if index < 0 then index = count + index + 1 end
            if index < 1 or index > count then return nil end

            local first = _g_utf8_offset(str, index)
            local last = _g_utf8_offset(str, index + 1)
            return _g_string_sub(str, first, last and last - 1 or -1)
        end

        String = {
            -- generic `for`: shares the cursor with `next`, `previous`, `reset` and `skip`
            __call = function(self, _, previous)
                if previous == nil then self:reset() end
                return self:next()
            end,

            __newindex = function(self, key, value)
                _error("In String: trying to modify property `", key, "` of `", self:serialize(), "`, but no such property exists")
            end,

            __tostring = function(self)
                return self:serialize()
            end,

            reset = function(self)
                self[_string_iterator] = 0
                return self
            end,

            skip = function(self)
                self[_string_iterator] = _character_count(self[_string_value]) + 1
                return self
            end,

            next = function(self)
                local i = _g_min(self[_string_iterator] + 1, _character_count(self[_string_value]) + 1)
                self[_string_iterator] = i
                return self:at(i)
            end,

            previous = function(self)
                -- the value may have shrunk since the cursor last moved
                local i = _g_max(_g_min(self[_string_iterator], _character_count(self[_string_value]) + 1) - 1, 0)
                self[_string_iterator] = i
                return self:at(i)
            end,

            serialize = function(self)
                return _string_t .. "(" .. self[_string_value] .. ")"
            end,

            deserialize = function(self, str)
                _assert_arg_is_string("String.deserialize", 1, str)

                -- greedy capture, so parentheses inside the value survive a round trip
                local text = _g_string_match(str, "^%s*" .. _string_t .. "%s*%((.*)%)%s*$")
                if text == nil then
                    _error("In String.deserialize: invalid format `", str, "`, expected `String(value)`")
                end

                self[_string_value] = text
                return self:reset()
            end,

            print = function(self)
                _print(self:serialize())
                return self
            end,

            unpack = function(self)
                return self[_string_value]
            end,

            clone = function(self)
                local out = String(self[_string_value])
                out[_string_iterator] = self[_string_iterator]
                return out
            end,

            equals = function(self, other)
                return Boolean(self[_string_value] == _coerce_string(other))
            end,

            apply = function(self, f)
                _assert_arg_is_function("String.apply", 1, f)
                local cache = _characters(self[_string_value])
                for i = 1, #cache do cache[i] = _coerce_string(f(cache[i])) end
                self[_string_value] = _g_concat(cache)
                return self
            end,

            append = function(self, x)
                self[_string_value] = self[_string_value] .. _coerce_string(x)
                return self
            end,

            prepend = function(self, x)
                self[_string_value] = _coerce_string(x) .. self[_string_value]
                return self
            end,

            interlace = function(self, x)
                x = _coerce_string(x)

                local left = _characters(self[_string_value])
                local right = _characters(x)
                local out = {}
                for i = 1, _g_max(#left, #right) do
                    out[i] = (left[i] or "") .. (right[i] or "")
                end

                self[_string_value] = _g_concat(out)
                return self
            end,

            shuffle = function(self)
                local out = _characters(self[_string_value])
                for i = #out, 2, -1 do
                    local j = _g_random(i)
                    out[i], out[j] = out[j], out[i]
                end

                self[_string_value] = _g_concat(out)
                return self
            end,

            reverse = function(self)
                local out = _characters(self[_string_value])
                local reversed = {}
                for i = #out, 1, -1 do
                    reversed[#reversed + 1] = out[i]
                end
                self[_string_value] = _g_concat(reversed)
                return self
            end,

            contains = function(self, pattern)
                pattern = _coerce_string(pattern)
                return Boolean(_g_string_find(self[_string_value], pattern) ~= nil)
            end,

            replace = function(self, pattern, replacement)
                pattern = _coerce_string(pattern)
                replacement = _coerce_string(replacement)

                self[_string_value] = (_g_string_gsub(self[_string_value], pattern, replacement))
                return self
            end,

            at = function(self, i)
                i = _coerce_number(i)
                local character = _character_at(self[_string_value], i)
                if character == nil then return nil end
                return String(character)
            end,

            sub = function(self, from, to)
                local value = self[_string_value]
                local count = _character_count(value)
                from = _coerce_number(from)
                to = to == nil and count or _coerce_number(to)
                if from < 0 then from = count + from + 1 end
                if to < 0 then to = count + to + 1 end
                if from < 1 then from = 1 end
                if to > count then to = count end
                if from > to or from > count then return String("") end

                local first = _g_utf8_offset(value, from)
                local after = _g_utf8_offset(value, to + 1)
                return String(_g_string_sub(value, first, after and after - 1 or -1))
            end,

            upper = function(self)
                self[_string_value] = _g_string_upper(self[_string_value])
                return self
            end,

            lower = function(self)
                self[_string_value] = _g_string_lower(self[_string_value])
                return self
            end,

            as_number = function(self)
                return _coerce_number(self[_string_value])
            end,

            as_boolean = function(self)
                return Boolean(self[_string_value])
            end,

            as_tensor = function(self)
                local characters = _characters(self[_string_value])
                return Tensor(characters, 1, #characters)
            end,

            as_ascii = function(self)
                local value = self[_string_value]
                local out = {}
                for codepoint in _g_utf8_codes(value) do
                    if codepoint > 127 then
                        _error("In String.as_ascii: character `", _g_utf8_char(codepoint), "` is not ASCII")
                    end
                    out[#out + 1] = codepoint
                end
                return Tensor(out, 1, #out)
            end,

            from_ascii = function(self, tensor)
                _assert_arg_is_tensor("String.from_ascii", 1, tensor)
                local dim = tensor[_tensor_dim]
                if #dim ~= 2 or dim[1] ~= 1 or dim[2] < 1 then
                    _error("In String.from_ascii: wrong type for argument #1: expected `Scalar` or `Array`, got `", _tensor_type(tensor), "`")
                end

                local out = {}
                for i = 1, dim[2] do
                    local codepoint = tensor[_tensor_data][i]
                    if _g_typeof(codepoint) ~= _native_number_t
                        or codepoint ~= _g_floor(codepoint)
                        or codepoint < 0 or codepoint > 127
                    then
                        _error("In String.from_ascii: value at index ", i, " is not an ASCII code")
                    end
                    out[i] = _g_utf8_char(codepoint)
                end

                self[_string_value] = _g_concat(out)
                return self:reset()
            end,
        }
        String.__index = String

        _g_setmetatable(String, {
            __call = function(_, x)
                local self = {}
                self[_object_type] = _string_t
                self[_string_value] = x == nil and "" or _coerce_string(x)
                self[_string_iterator] = 0
                return _g_setmetatable(self, String)
            end
        })
    end -- String

    do
        Tensor = {

        }

        _g_setmetatable(Tensor, {
            __call = function(_, data, ...)
                _assert_arg_is_table(data, "Tensor", 1)
                for i = 1, _vararg_n(...) do
                    _assert_arg_is_number(_vararg_i, 1 + i, ...)
                end

                local self = _g_setmetatable({}, Tensor)
                self[_tensor_data] = data
                self[_tensor_dim] = { ... }
                return self
            end
        })

        Scalar = function(x)
            local x_t = _g_typeof(x)
            if x_t == _native_function_t or x_t == _native_table_t then
                if x[_object_type] == _boolean_t then
                    x = x[_boolean_value]
                elseif x[_object_type] == _tensor_t and #x[_tensor_dim] == 1 then
                    x = x[_tensor_data][1]
                elseif x[_object_type] == _string_t then
                    x = x[_string_value]
                else
                    _error("In Scalar: wrong type for argument #1, expected `Scalar`, got `", x, "`")
                end
            end

            Tensor({ x }, 1)
        end

        Array = function(...)
            Tensor({ ... }, _vararg_n(...))
        end
    end -- Tensor
end -- cache

do
    local _test = function(id, x)
        assert(type(id) == "string")

        if type(x) == "function" then
            x = x()
        end

        if type(x) == "table" and x.type == "Boolean" then
            x = x.value
        end

        assert(type(x) == "boolean", "In _test: condition does not evaluate to boolean")
        io.write(x and "[PASSED] " or "[FAILED] ", id, "\n")
    end

    do
        local a = Series("-1", "+1", 1 / 100):multiply(10)
        local b = Series():deserialize("Series(-10, 10, 0.01)")
        _test("series serialization", a:equals(b))
    end

    local function run(s)
        local out = {}
        for x in s do out[#out + 1] = x end
        return table.concat(out, " ")
    end

    local s = Series(1, 10)
    _test("iteration", run(s) == "1 2 3 4 5 6 7 8 9 10")
    _test("repeated iteration", run(s) == "1 2 3 4 5 6 7 8 9 10")
    _test("descending", run(Series(3, 1)) == "3 2 1")
    _test("wrong direction is empty", run(Series(1, 3, -1)) == "")
    _test("float end included", #Series(0, 0.3, 0.1):collect() == 4)
    _test("skip then previous", Series(1, 10):skip():previous() == 10)
    _test("arithmetic", run(Series(1, 3):add(1):multiply(-1)) == "-2 -3 -4")
    _test("clone", Series(1, 3):clone():equals(Series(1, 3)))

    _test("boolean coercion",
        Boolean(1):unpack() == true
            and Boolean(0):unpack() == false
            and Boolean("true"):unpack() == true
            and Boolean("1"):unpack() == true
            and Boolean("false"):unpack() == false
            and Boolean("0"):unpack() == false
            and Boolean(function() return false end):unpack() == false)

    for _, a in ipairs({ false, true }) do
        _test("boolean flip " .. tostring(a), Boolean(a):flip():unpack() == not a)

        local selected
        Boolean(a):bif(
            function() selected = true end,
            function() selected = false end
        )
        _test("boolean branch " .. tostring(a), selected == a)

        for _, b in ipairs({ false, true }) do
            for _, other in ipairs({ b, Boolean(b) }) do
                local input_kind = type(other) == "table" and "wrapped" or "native"
                local case = tostring(a) .. ", " .. tostring(b) .. " (" .. input_kind .. ")"
                _test("boolean or " .. case, Boolean(a):bor(other):unpack() == (a or b))
                _test("boolean and " .. case, Boolean(a):band(other):unpack() == (a and b))
                _test("boolean xor " .. case, Boolean(a):bxor(other):unpack() == (a ~= b))
            end
        end
    end

    _test("boolean apply", Boolean(false):apply(function(value) return not value end):unpack())
    for _, value in ipairs({ false, true }) do
        local serialized = Boolean(value):serialize()
        _test("boolean round trip " .. tostring(value),
            serialized == "Boolean(" .. tostring(value) .. ")"
                and Boolean(not value):deserialize(serialized):unpack() == value
                and tostring(Boolean(value)) == serialized)
    end
    _test("boolean deserialize whitespace",
        Boolean(false):deserialize(" Boolean ( true ) "):unpack() == true)
    _test("boolean rejects invalid values",
        not pcall(function() Boolean(2) end)
            and not pcall(function() Boolean(true):deserialize("Boolean(maybe)") end))

    local function collect_string(value)
        local out = {}
        for character in value do out[#out + 1] = character:unpack() end
        return table.concat(out)
    end

    _test("string coercion",
        String():unpack() == ""
            and String(12):unpack() == "12"
            and String(false):unpack() == "false"
            and String(Boolean(true)):unpack() == "true"
            and String(String("nested")):unpack() == "nested"
            and String(function() return "computed" end):unpack() == "computed")

    local original = " leading (text) ) trailing "
    local serialized = String(original):serialize()
    _test("string serialization round trip",
        String():deserialize(serialized):unpack() == original
            and String():deserialize("String()"):unpack() == ""
            and tostring(String(original)) == serialized)

    local text = String("abc")
    _test("string iteration", collect_string(text) == "abc")
    _test("string repeated iteration", collect_string(text) == "abc")

    local cursor = String("abc")
    local first = cursor:next():unpack()
    local second = cursor:next():unpack()
    local previous = cursor:previous():unpack()
    cursor:skip()
    local skipped = cursor:next() == nil
    cursor:reset()
    local reset = cursor:next():unpack()
    _test("string cursor navigation",
        first == "a" and second == "b" and previous == "a" and skipped and reset == "a")

    local source = String("abc")
    source:next()
    local clone = source:clone()
    _test("string clone preserves cursor",
        clone:next():unpack() == "b" and source:next():unpack() == "b")

    _test("string mutations",
        String("ab"):append("c"):prepend("!"):replace("b", "B"):reverse():unpack() == "cBa!")
    _test("string interlace", String("abc"):interlace("X"):unpack() == "aXbc")
    _test("string case conversion",
        String("MiXeD"):upper():unpack() == "MIXED"
            and String("MiXeD"):lower():unpack() == "mixed")
    _test("string apply",
        String("ab"):apply(function(character)
            return character == "a" and "A" or "b"
        end):unpack() == "Ab")

    local function sort_characters(value)
        local out = {}
        for i = 1, #value do out[i] = _g_string_sub(value, i, i) end
        table.sort(out)
        return _g_concat(out)
    end

    local shuffled_input = "aabccde"
    local shuffled_output = String(shuffled_input):shuffle():unpack()
    _test("string shuffle preserves characters",
        #shuffled_output == #shuffled_input
            and sort_characters(shuffled_output) == sort_characters(shuffled_input))

    local searchable = String("aabcc")
    _test("string contains pattern",
        searchable:contains("a+"):unpack() == true
            and searchable:contains("^b"):unpack() == false)
    _test("string indexing",
        String("abc"):at(2):unpack() == "b"
            and String("abc"):at(-1):unpack() == "c"
            and String("abc"):at(0) == nil
            and String("abc"):at(4) == nil)
    _test("string substring",
        String("abcdef"):sub(2, 4):unpack() == "bcd"
            and String("abcdef"):sub(4):unpack() == "def")
    _test("string conversions and equality",
        String("12.5"):as_number() == 12.5
            and String("true"):as_boolean():unpack() == true
            and String("false"):as_boolean():unpack() == false
            and String("same"):equals("same"):unpack() == true
            and String("same"):equals("other"):unpack() == false)
    _test("string unicode character operations",
        String("aé水"):at(2):unpack() == "é"
            and String("aé水"):at(-1):unpack() == "水"
            and String("aé水"):sub(2, 3):unpack() == "é水"
            and String("aé水"):reverse():unpack() == "水éa"
            and String("aé"):interlace("XY"):unpack() == "aXéY"
            and collect_string(String("aé水")) == "aé水")

    local ascii_tensor = String("A~"):as_ascii()
    _test("string ascii tensor round trip",
        ascii_tensor.dim[1] == 1
            and ascii_tensor.dim[2] == 2
            and ascii_tensor.data[1] == 65
            and ascii_tensor.data[2] == 126
            and String():from_ascii(ascii_tensor):unpack() == "A~")
    _test("string ascii single element tensor",
        String():from_ascii(Tensor({ 65 }, 1, 1)):unpack() == "A")
    _test("string ascii rejects non-ascii and invalid tensor",
        not pcall(function() String("é"):as_ascii() end)
            and not pcall(function() String():from_ascii(Tensor({ 128 }, 1, 1)) end)
            and not pcall(function() String():from_ascii(Tensor({ 65, 66 }, 2, 1)) end))

    _test("string rejects invalid input",
        not pcall(function() String():deserialize("not a string") end)
            and not pcall(function() String("maybe"):as_boolean() end))
end -- test

return {
    Series = Series,
    Boolean = Boolean
}
