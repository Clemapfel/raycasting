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
    local _g_pairs = pairs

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
    local _tensor_iterator = "it"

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
            if #x[_tensor_dim] == 1 and x[_tensor_dim][1] == 1 then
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
            if #x[_tensor_dim] == 1 and x[_tensor_dim][1] == 1 then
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
                for _, codepoint in _g_utf8_codes(value) do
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

            add = function()

            end,

            subtract = function()

            end,

            reverse_subtract = function()

            end,

            multiply = function()

            end,

            divide = function()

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
            __call = function(self, _, previous)
                if previous == nil then self:reset() end
                return self:next()
            end,

            __tostring = function(self)
                return self:serialize()
            end,

            __newindex = function(self, key, value)
                _error("In Tensor: trying to modify property `", key, "` of `", _tensor_type(self), "`, but no such property exists")
            end,

            _numel = function(self)
                local n = 1
                for i = 1, #self[_tensor_dim] do
                    n = n * self[_tensor_dim][i]
                end
                return n
            end,

            _strides = function(self)
                local dims = self[_tensor_dim]
                local strides = {}
                local stride = 1
                for i = #dims, 1, -1 do
                    strides[i] = stride
                    stride = stride * dims[i]
                end
                return strides
            end,

            _copy_value = function(self, value, seen)
                local value_type = _g_typeof(value)
                if value_type ~= _native_table_t then return value end

                seen = seen or {}
                if seen[value] ~= nil then return seen[value] end

                local object_type = value[_object_type]
                if object_type == _boolean_t then
                    local out = Boolean(value[_boolean_value])
                    seen[value] = out
                    return out
                elseif object_type == _string_t then
                    local out = String(value[_string_value])
                    seen[value] = out
                    return out
                elseif object_type == _tensor_t then
                    local dims = {}
                    for i = 1, #value[_tensor_dim] do dims[i] = value[_tensor_dim][i] end
                    local data = {}
                    local out = _g_setmetatable({
                        [_object_type] = _tensor_t,
                        [_tensor_data] = data,
                        [_tensor_dim] = dims,
                        [_tensor_iterator] = value[_tensor_iterator] or 0,
                        [_tensor_n_rows] = dims[1] or 1,
                        [_tensor_n_columns] = dims[2] or 1
                    }, Tensor)
                    seen[value] = out
                    for i = 1, value:_numel() do
                        data[i] = self:_copy_value(value[_tensor_data][i], seen)
                    end
                    return out
                end

                local out = {}
                seen[value] = out
                for key, item in _g_pairs(value) do
                    out[self:_copy_value(key, seen)] = self:_copy_value(item, seen)
                end
                return out
            end,

            _equals_value = function(self, a, b, seen)
                if a == b then return true end
                if _g_typeof(a) ~= _g_typeof(b) then return false end
                if _g_typeof(a) ~= _native_table_t then return false end

                local a_type = a[_object_type]
                local b_type = b[_object_type]
                if a_type ~= b_type then return false end

                seen = seen or {}
                seen[a] = seen[a] or {}
                if seen[a][b] then return true end
                seen[a][b] = true

                if a_type == _boolean_t then
                    return a[_boolean_value] == b[_boolean_value]
                elseif a_type == _string_t then
                    return a[_string_value] == b[_string_value]
                elseif a_type == _tensor_t then
                    if #a[_tensor_dim] ~= #b[_tensor_dim] then return false end
                    for i = 1, #a[_tensor_dim] do
                        if a[_tensor_dim][i] ~= b[_tensor_dim][i] then return false end
                    end
                    local n = a:_numel()
                    if n ~= b:_numel() then return false end
                    for i = 1, n do
                        if not self:_equals_value(a[_tensor_data][i], b[_tensor_data][i], seen) then
                            return false
                        end
                    end
                    return true
                end

                local a_count, b_count = 0, 0
                for _ in _g_pairs(a) do a_count = a_count + 1 end
                for _ in _g_pairs(b) do b_count = b_count + 1 end
                if a_count ~= b_count then return false end

                local function copy_seen(source)
                    local out = {}
                    for left, right_set in _g_pairs(source) do
                        out[left] = {}
                        for right, matched in _g_pairs(right_set) do
                            out[left][right] = matched
                        end
                    end
                    return out
                end

                local matched_keys = {}
                for key, value in _g_pairs(a) do
                    local found = false
                    for other_key, other_value in _g_pairs(b) do
                        if not matched_keys[other_key] then
                            local candidate_seen = copy_seen(seen)
                            if self:_equals_value(key, other_key, candidate_seen)
                                and self:_equals_value(value, other_value, candidate_seen)
                            then
                                matched_keys[other_key] = true
                                found = true
                                break
                            end
                        end
                    end
                    if not found then return false end
                end
                return true
            end,

            reset = function(self)
                self[_tensor_iterator] = 0
                return self
            end,

            skip = function(self)
                self[_tensor_iterator] = self:_numel() + 1
                return self
            end,

            next = function(self)
                local n = self:_numel()
                local index = _g_min((self[_tensor_iterator] or 0) + 1, n + 1)
                self[_tensor_iterator] = index
                if index > n then return nil end
                return self[_tensor_data][index]
            end,

            previous = function(self)
                local n = self:_numel()
                local index = _g_max(_g_min(self[_tensor_iterator] or 0, n + 1) - 1, 0)
                self[_tensor_iterator] = index
                if index == 0 then return nil end
                return self[_tensor_data][index]
            end,

            get_dimensions = function(self)
                local out = {}
                for i = 1, #self[_tensor_dim] do out[i] = self[_tensor_dim][i] end
                return out
            end,

            serialize = function(self)
                local function encode_length_value(prefix, value)
                    return prefix .. _g_tostring(#value) .. ":" .. value
                end

                local encode_value
                local function encode_tensor(tensor, seen)
                    if seen[tensor] then _error("In Tensor.serialize: cyclic tensor reference cannot be serialized") end
                    seen[tensor] = true

                    local dims = {}
                    for i = 1, #tensor[_tensor_dim] do
                        dims[i] = _g_tostring(tensor[_tensor_dim][i])
                    end

                    local values = {}
                    for i = 1, tensor:_numel() do
                        values[i] = encode_value(tensor[_tensor_data][i], seen)
                    end

                    seen[tensor] = nil
                    return "Tensor[" .. _g_concat(dims, ",") .. "](" .. _g_concat(values, ",") .. ")"
                end

                encode_value = function(value, seen)
                    local value_type = _g_typeof(value)
                    if value == nil then return "z" end
                    if value_type == _native_boolean_t then return value and "b1" or "b0" end
                    if value_type == _native_number_t then
                        local text
                        if value ~= value then
                            text = "nan"
                        elseif value == _g_positive_infinity then
                            text = "inf"
                        elseif value == _g_negative_infinity then
                            text = "-inf"
                        else
                            text = _g_tostring(value)
                        end
                        return encode_length_value("n", text)
                    elseif value_type == _native_string_t then
                        return encode_length_value("s", value)
                    elseif value_type == _native_table_t then
                        local object_type = value[_object_type]
                        if object_type == _boolean_t then
                            return "B" .. (value[_boolean_value] and "b1" or "b0")
                        elseif object_type == _string_t then
                            return "S" .. encode_length_value("s", value[_string_value])
                        elseif object_type == _tensor_t then
                            return "X" .. encode_tensor(value, seen)
                        end

                        if seen[value] then _error("In Tensor.serialize: cyclic table reference cannot be serialized") end
                        seen[value] = true
                        local entries = {}
                        local count = 0
                        for key, item in _g_pairs(value) do
                            count = count + 1
                            entries[#entries + 1] = encode_value(key, seen)
                            entries[#entries + 1] = encode_value(item, seen)
                        end
                        seen[value] = nil
                        return "t" .. _g_tostring(count) .. "{" .. _g_concat(entries, ",") .. "}"
                    end

                    _error("In Tensor.serialize: unsupported element type `", value_type, "`")
                    return nil
                end

                return encode_tensor(self, {})
            end,

            deserialize = function(self, text)
                _assert_arg_is_string("Tensor.deserialize", 1, text)

                local position = 1
                local text_length = #text

                local function fail(message)
                    _error("In Tensor.deserialize: ", message, " at character ", position)
                end

                local function skip_space()
                    while position <= text_length do
                        local character = _g_string_sub(text, position, position)
                        if not _g_string_match(character, "%s") then break end
                        position = position + 1
                    end
                end

                local function expect(token)
                    skip_space()
                    if _g_string_sub(text, position, position + #token - 1) ~= token then
                        fail("expected `" .. token .. "`")
                    end
                    position = position + #token
                end

                local function read_unsigned()
                    skip_space()
                    local first = position
                    while position <= text_length do
                        local character = _g_string_sub(text, position, position)
                        if not _g_string_match(character, "%d") then break end
                        position = position + 1
                    end
                    if first == position then fail("expected an unsigned integer") end
                    return _g_tonumber(_g_string_sub(text, first, position - 1))
                end

                local function read_length_value(prefix)
                    expect(prefix)
                    local length = read_unsigned()
                    expect(":")
                    if length > text_length - position + 1 then fail("value exceeds input length") end
                    local value = _g_string_sub(text, position, position + length - 1)
                    position = position + length
                    return value
                end

                local read_value
                local function read_tensor()
                    expect("Tensor[")
                    local dims = {}
                    repeat
                        dims[#dims + 1] = read_unsigned()
                        skip_space()
                        local character = _g_string_sub(text, position, position)
                        if character == "," then
                            position = position + 1
                        elseif character == "]" then
                            break
                        else
                            fail("expected `,` or `]` in dimensions")
                        end
                    until false
                    expect("]")
                    expect("(")

                    local count = 1
                    for i = 1, #dims do count = count * dims[i] end
                    local data = {}
                    for i = 1, count do
                        data[i] = read_value()
                        if i < count then expect(",") end
                    end
                    expect(")")
                    return Tensor(data, _g_unpack(dims, 1, #dims))
                end

                read_value = function()
                    skip_space()
                    local token = _g_string_sub(text, position, position)
                    if token == "n" then
                        local value = read_length_value("n")
                        if value == "nan" then return _g_nan end
                        if value == "inf" then return _g_positive_infinity end
                        if value == "-inf" then return _g_negative_infinity end
                        local number = _g_tonumber(value)
                        if number == nil then fail("invalid number") end
                        return number
                    elseif token == "s" then
                        return read_length_value("s")
                    elseif token == "b" then
                        expect("b")
                        local value = _g_string_sub(text, position, position)
                        if value == "1" then
                            position = position + 1
                            return true
                        elseif value == "0" then
                            position = position + 1
                            return false
                        end
                        fail("invalid boolean")
                    elseif token == "z" then
                        position = position + 1
                        return nil
                    elseif token == "B" then
                        position = position + 1
                        local value = read_value()
                        if _g_typeof(value) ~= _native_boolean_t then fail("Boolean wrapper requires a boolean") end
                        return Boolean(value)
                    elseif token == "S" then
                        position = position + 1
                        local value = read_value()
                        if _g_typeof(value) ~= _native_string_t then fail("String wrapper requires a string") end
                        return String(value)
                    elseif token == "X" then
                        position = position + 1
                        return read_tensor()
                    elseif token == "t" then
                        position = position + 1
                        local count = read_unsigned()
                        expect("{")
                        local out = {}
                        for _ = 1, count do
                            local key = read_value()
                            if key == nil then fail("table key cannot be nil") end
                            expect(",")
                            local value = read_value()
                            out[key] = value
                            if _ < count then expect(",") end
                        end
                        expect("}")
                        return out
                    end
                    fail("unknown value token")
                end

                local decoded = read_tensor()
                skip_space()
                if position <= text_length then fail("unexpected trailing content") end
                self[_tensor_data] = decoded[_tensor_data]
                self[_tensor_dim] = decoded[_tensor_dim]
                self[_tensor_iterator] = 0
                self[_tensor_n_rows] = self[_tensor_dim][1] or 1
                self[_tensor_n_columns] = self[_tensor_dim][2] or 1
                return self
            end,

            print = function(self)
                _print(self:serialize())
                return self
            end,

            apply = function(self, f)
                _assert_arg_is_function("Tensor.apply", 1, f)
                local visited = {}

                local function apply_tensor(tensor)
                    if visited[tensor] then return end
                    visited[tensor] = true
                    for i = 1, tensor:_numel() do
                        local value = tensor[_tensor_data][i]
                        if _g_typeof(value) == _native_table_t and value[_object_type] == _tensor_t then
                            apply_tensor(value)
                        else
                            local result = _g_call(f, value)
                            if result == nil then
                                _error("In Tensor.apply: callback returned nil at element ", i)
                            end
                            tensor[_tensor_data][i] = result
                        end
                    end
                end

                apply_tensor(self)
                return self
            end,

            collect = function(self, f)
                _assert_arg_is_function("Tensor.collect", 1, f)
                return self:clone():apply(f)
            end,

            unpack = function(self)
                return _g_unpack(self[_tensor_data], 1, self:_numel())
            end,

            clone = function(self)
                local out = _g_setmetatable({
                    [_object_type] = _tensor_t,
                    [_tensor_data] = {},
                    [_tensor_dim] = self:get_dimensions(),
                    [_tensor_iterator] = self[_tensor_iterator] or 0,
                    [_tensor_n_rows] = self[_tensor_n_rows] or 1,
                    [_tensor_n_columns] = self[_tensor_n_columns] or 1
                }, Tensor)
                local seen = { [self] = out }
                for i = 1, self:_numel() do
                    out[_tensor_data][i] = self:_copy_value(self[_tensor_data][i], seen)
                end
                return out
            end,

            equals = function(self, other)
                _assert_arg_is_tensor("Tensor.equals", 1, other)
                if #self[_tensor_dim] ~= #other[_tensor_dim] then return Boolean(false) end
                for i = 1, #self[_tensor_dim] do
                    if self[_tensor_dim][i] ~= other[_tensor_dim][i] then return Boolean(false) end
                end
                if self:_numel() ~= other:_numel() then return Boolean(false) end
                local seen = {}
                for i = 1, self:_numel() do
                    if not self:_equals_value(self[_tensor_data][i], other[_tensor_data][i], seen) then
                        return Boolean(false)
                    end
                end
                return Boolean(true)
            end,

            reshape = function(self, ...)
                local count = _vararg_n(...)
                if count == 1 and _g_typeof(_vararg_i(1, ...)) == _native_table_t then
                    local dimensions = _vararg_i(1, ...)
                    count = #dimensions
                    local out = {}
                    for i = 1, count do out[i] = dimensions[i] end
                    dimensions = out
                    if count == 0 then _error("In Tensor.reshape: at least one dimension is required") end
                    local n = 1
                    for i = 1, count do
                        local value = dimensions[i]
                        _assert_arg_is_number("Tensor.reshape", i, value)
                        if value < 0 or value ~= _g_floor(value) then
                            _error("In Tensor.reshape: dimension #", i, " must be a non-negative integer")
                        end
                        n = n * value
                    end
                    if n ~= self:_numel() then
                        _error("In Tensor.reshape: cannot reshape ", self:_numel(), " elements into ", _g_concat(dimensions, "x"))
                    end
                    self[_tensor_dim] = dimensions
                else
                    if count == 0 then _error("In Tensor.reshape: at least one dimension is required") end
                    local dimensions = {}
                    local n = 1
                    for i = 1, count do
                        local value = _vararg_i(i, ...)
                        _assert_arg_is_number("Tensor.reshape", i, value)
                        if value < 0 or value ~= _g_floor(value) then
                            _error("In Tensor.reshape: dimension #", i, " must be a non-negative integer")
                        end
                        dimensions[i] = value
                        n = n * value
                    end
                    if n ~= self:_numel() then
                        _error("In Tensor.reshape: cannot reshape ", self:_numel(), " elements into ", _g_concat(dimensions, "x"))
                    end
                    self[_tensor_dim] = dimensions
                end
                self[_tensor_n_rows] = self[_tensor_dim][1] or 1
                self[_tensor_n_columns] = self[_tensor_dim][2] or 1
                self:reset()
                return self
            end,

            append = function(self, ...)
                local argument_count = _vararg_n(...)
                if argument_count == 0 then return self end

                local dims = self[_tensor_dim]
                local rank = #dims
                local slice_size = 1
                for i = 2, rank do slice_size = slice_size * dims[i] end
                local additions = {}
                local added_slices = 0

                if rank == 1 then
                    for i = 1, argument_count do
                        local value = _vararg_i(i, ...)
                        if value == nil then _error("In Tensor.append: nil elements are not supported") end
                        additions[#additions + 1] = value
                        added_slices = added_slices + 1
                    end
                else
                    for i = 1, argument_count do
                        local value = _vararg_i(i, ...)
                        _assert_arg_is_tensor("Tensor.append", i, value)
                        local value_dims = value[_tensor_dim]
                        local value_rank = #value_dims
                        if value_rank == rank - 1 then
                            for d = 1, rank - 1 do
                                if value_dims[d] ~= dims[d + 1] then
                                    _error("In Tensor.append: slice #", i, " has incompatible dimensions")
                                end
                            end
                            if value:_numel() ~= slice_size then
                                _error("In Tensor.append: slice #", i, " has an incompatible element count")
                            end
                            for j = 1, slice_size do additions[#additions + 1] = value[_tensor_data][j] end
                            added_slices = added_slices + 1
                        elseif value_rank == rank then
                            for d = 2, rank do
                                if value_dims[d] ~= dims[d] then
                                    _error("In Tensor.append: tensor #", i, " has incompatible trailing dimensions")
                                end
                            end
                            for j = 1, value:_numel() do additions[#additions + 1] = value[_tensor_data][j] end
                            added_slices = added_slices + value_dims[1]
                        else
                            _error("In Tensor.append: argument #", i, " must be a tensor slice or a tensor with matching rank")
                        end
                    end
                end

                for i = 1, #additions do
                    self[_tensor_data][self:_numel() + i] = additions[i]
                end
                dims[1] = dims[1] + added_slices
                self[_tensor_n_rows] = dims[1]
                self:reset()
                return self
            end,

            prepend = function(self, ...)
                local argument_count = _vararg_n(...)
                if argument_count == 0 then return self end

                local dims = self[_tensor_dim]
                local rank = #dims
                local slice_size = 1
                for i = 2, rank do slice_size = slice_size * dims[i] end
                local additions = {}
                local added_slices = 0

                if rank == 1 then
                    for i = 1, argument_count do
                        local value = _vararg_i(i, ...)
                        if value == nil then _error("In Tensor.prepend: nil elements are not supported") end
                        additions[#additions + 1] = value
                        added_slices = added_slices + 1
                    end
                else
                    for i = 1, argument_count do
                        local value = _vararg_i(i, ...)
                        _assert_arg_is_tensor("Tensor.prepend", i, value)
                        local value_dims = value[_tensor_dim]
                        local value_rank = #value_dims
                        if value_rank == rank - 1 then
                            for d = 1, rank - 1 do
                                if value_dims[d] ~= dims[d + 1] then
                                    _error("In Tensor.prepend: slice #", i, " has incompatible dimensions")
                                end
                            end
                            if value:_numel() ~= slice_size then
                                _error("In Tensor.prepend: slice #", i, " has an incompatible element count")
                            end
                            for j = 1, slice_size do additions[#additions + 1] = value[_tensor_data][j] end
                            added_slices = added_slices + 1
                        elseif value_rank == rank then
                            for d = 2, rank do
                                if value_dims[d] ~= dims[d] then
                                    _error("In Tensor.prepend: tensor #", i, " has incompatible trailing dimensions")
                                end
                            end
                            for j = 1, value:_numel() do additions[#additions + 1] = value[_tensor_data][j] end
                            added_slices = added_slices + value_dims[1]
                        else
                            _error("In Tensor.prepend: argument #", i, " must be a tensor slice or a tensor with matching rank")
                        end
                    end
                end

                local out = {}
                for i = 1, #additions do out[#out + 1] = additions[i] end
                for i = 1, self:_numel() do out[#out + 1] = self[_tensor_data][i] end
                self[_tensor_data] = out
                dims[1] = dims[1] + added_slices
                self[_tensor_n_rows] = dims[1]
                self:reset()
                return self
            end,

            reverse = function(self, ...)
                local dims = self[_tensor_dim]
                local rank = #dims
                local axis_count = _vararg_n(...)
                if axis_count == 0 then axis_count = 1 end
                local n = self:_numel()

                for argument_index = 1, axis_count do
                    local axis = axis_count == 1 and _vararg_n(...) == 0 and 1 or _coerce_number(_vararg_i(argument_index, ...))
                    if axis ~= _g_floor(axis) or axis < 1 or axis > rank then
                        _error("In Tensor.reverse: dimension must be an integer between 1 and ", rank)
                    end
                    local stride = 1
                    for d = axis + 1, rank do stride = stride * dims[d] end
                    local out = {}
                    for i = 0, n - 1 do
                        local coordinate = _g_floor(i / stride) % dims[axis]
                        local source = i + (dims[axis] - 1 - 2 * coordinate) * stride
                        out[i + 1] = self[_tensor_data][source + 1]
                    end
                    self[_tensor_data] = out
                end

                self:reset()
                return self
            end,

            interlace = function(self, ...)
                local argument_count = _vararg_n(...)
                if argument_count == 0 then return self end

                local dims = self[_tensor_dim]
                local rank = #dims
                local slice_size = 1
                for i = 2, rank do slice_size = slice_size * dims[i] end
                local other_data = {}
                local other_slices = 0

                for i = 1, argument_count do
                    local value = _vararg_i(i, ...)
                    if rank == 1 then
                        if _g_typeof(value) == _native_table_t and value[_object_type] == _tensor_t and #value[_tensor_dim] == 1 then
                            for j = 1, value:_numel() do other_data[#other_data + 1] = value[_tensor_data][j] end
                            other_slices = other_slices + value[_tensor_dim][1]
                        else
                            if value == nil then _error("In Tensor.interlace: nil elements are not supported") end
                            other_data[#other_data + 1] = value
                            other_slices = other_slices + 1
                        end
                    else
                        _assert_arg_is_tensor("Tensor.interlace", i, value)
                        local value_dims = value[_tensor_dim]
                        if #value_dims == rank - 1 then
                            for d = 1, rank - 1 do
                                if value_dims[d] ~= dims[d + 1] then
                                    _error("In Tensor.interlace: slice #", i, " has incompatible dimensions")
                                end
                            end
                            for j = 1, slice_size do other_data[#other_data + 1] = value[_tensor_data][j] end
                            other_slices = other_slices + 1
                        elseif #value_dims == rank then
                            for d = 2, rank do
                                if value_dims[d] ~= dims[d] then
                                    _error("In Tensor.interlace: tensor #", i, " has incompatible trailing dimensions")
                                end
                            end
                            for j = 1, value:_numel() do other_data[#other_data + 1] = value[_tensor_data][j] end
                            other_slices = other_slices + value_dims[1]
                        else
                            _error("In Tensor.interlace: argument #", i, " must be a tensor slice or a tensor with matching rank")
                        end
                    end
                end

                local out = {}
                local left_count = dims[1]
                local right_count = other_slices
                local max_count = _g_max(left_count, right_count)
                for row = 1, max_count do
                    if row <= left_count then
                        local first = (row - 1) * slice_size + 1
                        for j = 0, slice_size - 1 do out[#out + 1] = self[_tensor_data][first + j] end
                    end
                    if row <= right_count then
                        local first = (row - 1) * slice_size + 1
                        for j = 0, slice_size - 1 do out[#out + 1] = other_data[first + j] end
                    end
                end
                self[_tensor_data] = out
                dims[1] = left_count + right_count
                self[_tensor_n_rows] = dims[1]
                self:reset()
                return self
            end,

            shuffle = function(self, axis)
                local dims = self[_tensor_dim]
                local rank = #dims
                axis = axis == nil and 1 or _coerce_number(axis)
                if axis ~= _g_floor(axis) or axis < 1 or axis > rank then
                    _error("In Tensor.shuffle: dimension must be an integer between 1 and ", rank)
                end

                local inner = 1
                for d = axis + 1, rank do inner = inner * dims[d] end
                local prefix_count = 1
                for d = 1, axis - 1 do prefix_count = prefix_count * dims[d] end
                local axis_size = dims[axis]
                local block_size = axis_size * inner

                for prefix = 0, prefix_count - 1 do
                    local base = prefix * block_size
                    for i = axis_size, 2, -1 do
                        local j = _g_random(i)
                        if i ~= j then
                            for offset = 0, inner - 1 do
                                local a = base + (i - 1) * inner + offset + 1
                                local b = base + (j - 1) * inner + offset + 1
                                self[_tensor_data][a], self[_tensor_data][b] = self[_tensor_data][b], self[_tensor_data][a]
                            end
                        end
                    end
                end
                self:reset()
                return self
            end,

            contains = function(self, ...)
                local function matches_value(value, target)
                    if self:_equals_value(value, target, {}) then return true end
                    if _g_typeof(value) == _native_table_t and value[_object_type] == _string_t then
                        if _g_typeof(target) == _native_string_t then return value[_string_value] == target end
                        if _g_typeof(target) == _native_table_t and target[_object_type] == _string_t then
                            return value[_string_value] == target[_string_value]
                        end
                    elseif _g_typeof(value) == _native_table_t and value[_object_type] == _boolean_t then
                        if _g_typeof(target) == _native_boolean_t then return value[_boolean_value] == target end
                        if _g_typeof(target) == _native_table_t and target[_object_type] == _boolean_t then
                            return value[_boolean_value] == target[_boolean_value]
                        end
                    elseif _g_typeof(target) == _native_table_t and target[_object_type] == _string_t
                        and _g_typeof(value) == _native_string_t
                    then
                        return value == target[_string_value]
                    elseif _g_typeof(target) == _native_table_t and target[_object_type] == _boolean_t
                        and _g_typeof(value) == _native_boolean_t
                    then
                        return value == target[_boolean_value]
                    end
                    return false
                end

                local function matches(tensor, target, visited)
                    if visited[tensor] then return false end
                    visited[tensor] = true
                    for i = 1, tensor:_numel() do
                        local value = tensor[_tensor_data][i]
                        if matches_value(value, target) then return true end
                        if _g_typeof(value) == _native_table_t and value[_object_type] == _tensor_t then
                            if matches(value, target, visited) then return true end
                        end
                    end
                    return false
                end

                for i = 1, _vararg_n(...) do
                    if matches(self, _vararg_i(i, ...), {}) then return Boolean(true) end
                end
                return Boolean(false)
            end,

            at = function(self, ...)
                local index_count = _vararg_n(...)
                local dims = self[_tensor_dim]
                local rank = #dims
                if index_count == 0 then _error("In Tensor.at: at least one index is required") end
                if index_count > rank then
                    _error("In Tensor.at: received ", index_count, " indices for a ", rank, "-dimensional tensor")
                end

                local strides = self:_strides()
                local offset = 0
                for axis = 1, index_count do
                    local index = _coerce_number(_vararg_i(axis, ...))
                    if index ~= _g_floor(index) then _error("In Tensor.at: index #", axis, " must be an integer") end
                    if index < 0 then index = dims[axis] + index + 1 end
                    if index < 1 or index > dims[axis] then return nil end
                    offset = offset + (index - 1) * strides[axis]
                end

                if index_count == rank then return self[_tensor_data][offset + 1] end

                local remaining_dims = {}
                for i = index_count + 1, rank do remaining_dims[#remaining_dims + 1] = dims[i] end
                local count = 1
                for i = 1, #remaining_dims do count = count * remaining_dims[i] end
                local out = {}
                for i = 1, count do out[i] = self[_tensor_data][offset + i] end
                return Tensor(out, _g_unpack(remaining_dims, 1, #remaining_dims))
            end,

            sub = function(self, start_i, end_i)
                local dims = self[_tensor_dim]
                local count = dims[1]
                start_i = start_i == nil and 1 or _coerce_number(start_i)
                end_i = end_i == nil and count or _coerce_number(end_i)
                if start_i ~= _g_floor(start_i) or end_i ~= _g_floor(end_i) then
                    _error("In Tensor.sub: indices must be integers")
                end
                if start_i < 0 then start_i = count + start_i + 1 end
                if end_i < 0 then end_i = count + end_i + 1 end
                start_i = _g_max(1, start_i)
                end_i = _g_min(count, end_i)

                local new_dims = self:get_dimensions()
                local first_count = _g_max(0, end_i - start_i + 1)
                new_dims[1] = first_count
                local slice_size = 1
                for i = 2, #dims do slice_size = slice_size * dims[i] end
                local out = {}
                if first_count > 0 then
                    local first = (start_i - 1) * slice_size + 1
                    for i = 0, first_count * slice_size - 1 do
                        out[#out + 1] = self[_tensor_data][first + i]
                    end
                end
                return Tensor(out, _g_unpack(new_dims, 1, #new_dims))
            end,

            as_boolean = function(self)
                return self:apply(_coerce_boolean)
            end,

            as_string = function(self)
                return self:apply(_coerce_string)
            end,

            from_ascii = function(self)
                return self:apply(function(value)
                    local codepoint = _coerce_number(value)
                    if codepoint ~= _g_floor(codepoint) or codepoint < 0 or codepoint > 127 then
                        _error("In Tensor.from_ascii: value is not an ASCII code")
                    end
                    return _g_utf8_char(codepoint)
                end)
            end,

            to_ascii = function(self)
                return self:apply(function(value)
                    local text = _coerce_string(value)
                    local length = _g_utf8_len(text)
                    if length ~= 1 then _error("In Tensor.to_ascii: each element must contain exactly one character") end
                    local codepoint
                    for _, value_codepoint in _g_utf8_codes(text) do codepoint = value_codepoint end
                    if codepoint > 127 then _error("In Tensor.to_ascii: character is not ASCII") end
                    return codepoint
                end)
            end,
        }
        Tensor.__index = Tensor

        _g_setmetatable(Tensor, {
            __call = function(_, data, ...)
                _assert_arg_is_table("Tensor", 1, data)
                local dimension_count = _vararg_n(...)
                if dimension_count == 0 then
                    _error("In Tensor: at least one dimension is required")
                end

                local dimensions = {}
                local element_count = 1
                for i = 1, dimension_count do
                    local dimension = _vararg_i(i, ...)
                    _assert_arg_is_number("Tensor", i + 1, dimension)
                    if dimension < 0 or dimension ~= _g_floor(dimension) then
                        _error("In Tensor: dimension #", i, " must be a non-negative integer")
                    end
                    dimensions[i] = dimension
                    element_count = element_count * dimension
                end

                if #data ~= element_count then
                    _error("In Tensor: data contains ", #data, " elements, but dimensions require ", element_count)
                end
                for i = 1, element_count do
                    if data[i] == nil then
                        _error("In Tensor: data must be a dense array containing only non-nil elements")
                    end
                end
                for key, value in _g_pairs(data) do
                    if _g_typeof(key) ~= _native_number_t
                        or key < 1 or key > element_count or key ~= _g_floor(key)
                        or value == nil
                    then
                        _error("In Tensor: data must be a dense array containing only non-nil elements")
                    end
                end

                local self = {
                    [_object_type] = _tensor_t,
                    [_tensor_data] = data,
                    [_tensor_dim] = dimensions,
                    [_tensor_iterator] = 0,
                    [_tensor_n_rows] = dimensions[1] or 1,
                    [_tensor_n_columns] = dimensions[2] or 1
                }
                return _g_setmetatable(self, Tensor)
            end
        })

        Scalar = function(x)
            local x_t = _g_typeof(x)
            if x_t == _native_function_t then
                x = _g_call(x)
                x_t = _g_typeof(x)
            end
            if x_t == _native_table_t then
                if x[_object_type] == _boolean_t then
                    x = x[_boolean_value]
                elseif x[_object_type] == _tensor_t and #x[_tensor_dim] == 1 and x[_tensor_dim][1] == 1 then
                    x = x[_tensor_data][1]
                elseif x[_object_type] == _string_t then
                    x = x[_string_value]
                else
                    _error("In Scalar: wrong type for argument #1, expected `Scalar`, got `", x, "`")
                end
            end
            return Tensor({ x }, 1)
        end

        Array = function(...)
            local values = {}
            for i = 1, _vararg_n(...) do values[i] = _vararg_i(i, ...) end
            return Tensor(values, #values)
        end
    end -- Tensor
end -- cache

if false then
    local _test_count = 0
    local _test_failures = 0
    local _test = function(id, x)
        assert(type(id) == "string")

        if type(x) == "function" then
            x = x()
        end

        if type(x) == "table" and x.type == "Boolean" then
            x = x.value
        end

        assert(type(x) == "boolean", "In _test: condition does not evaluate to boolean")
        _test_count = _test_count + 1
        if not x then _test_failures = _test_failures + 1 end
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
        for i = 1, #value do out[i] = string.sub(value, i, i) end
        table.sort(out)
        return table.concat(out)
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


    local function same_values(a, b)
        if #a ~= #b then return false end
        for i = 1, #a do
            if a[i] ~= b[i] then return false end
        end
        return true
    end

    local function run_tensor(value)
        local out = {}
        for item in value do out[#out + 1] = tostring(item) end
        return table.concat(out, " ")
    end

    local matrix = Tensor({ 1, 2, 3, 4, 5, 6 }, 2, 3)
    _test("tensor constructor and dimensions",
        matrix.type == "Tensor"
            and matrix.dim[1] == 2 and matrix.dim[2] == 3
            and matrix:get_dimensions()[1] == 2
            and matrix:get_dimensions()[2] == 3
            and matrix.n_rows == 2 and matrix.n_columns == 3)

    local dimensions_copy = matrix:get_dimensions()
    dimensions_copy[1] = 99
    _test("tensor dimensions are returned defensively", matrix.dim[1] == 2)
    _test("tensor row-major iteration", run_tensor(matrix) == "1 2 3 4 5 6")
    _test("tensor repeated iteration", run_tensor(matrix) == "1 2 3 4 5 6")

    local tensor_cursor = Tensor({ "a", false, 3 }, 3)
    local tensor_first = tensor_cursor:next()
    local tensor_second = tensor_cursor:next()
    local tensor_previous = tensor_cursor:previous()
    tensor_cursor:skip()
    local tensor_skipped = tensor_cursor:next() == nil
    tensor_cursor:reset()
    _test("tensor cursor navigation",
        tensor_first == "a" and tensor_second == false
            and tensor_previous == "a" and tensor_skipped
            and tensor_cursor:next() == "a")

    _test("tensor multi-dimensional indexing",
        matrix:at(2, 1) == 4
            and matrix:at(-1, -1) == 6
            and matrix:at(1, 4) == nil
            and matrix:at(2):equals(Tensor({ 4, 5, 6 }, 3)):unpack())
    _test("tensor partial indexing returns a sub-tensor",
        matrix:at(1):equals(Tensor({ 1, 2, 3 }, 3)):unpack())

    local cube = Tensor({ 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12 }, 2, 2, 3)
    _test("tensor rank-three indexing",
        cube:at(2, 1, 2) == 8
            and cube:at(1, 2):equals(Tensor({ 4, 5, 6 }, 3)):unpack()
            and cube:at(-1, -1, -1) == 12)
    _test("tensor leading-axis subrange",
        matrix:sub(2):equals(Tensor({ 4, 5, 6 }, 1, 3)):unpack()
            and matrix:sub(-1, -1):equals(Tensor({ 4, 5, 6 }, 1, 3)):unpack()
            and matrix:sub(3, 2):equals(Tensor({}, 0, 3)):unpack())

    _test("tensor reverse first axis",
        Tensor({ 1, 2, 3, 4, 5, 6 }, 2, 3):reverse(1):equals(Tensor({ 4, 5, 6, 1, 2, 3 }, 2, 3)):unpack())
    _test("tensor reverse inner axis",
        Tensor({ 1, 2, 3, 4, 5, 6 }, 2, 3):reverse(2):equals(Tensor({ 3, 2, 1, 6, 5, 4 }, 2, 3)):unpack())
    _test("tensor reverse multiple axes",
        Tensor({ 1, 2, 3, 4, 5, 6 }, 2, 3):reverse(1, 2):equals(Tensor({ 6, 5, 4, 3, 2, 1 }, 2, 3)):unpack())

    _test("tensor append and prepend rows",
        Tensor({ 1, 2, 3, 4 }, 2, 2)
            :append(Tensor({ 5, 6 }, 2))
            :prepend(Tensor({ -1, 0 }, 1, 2))
            :equals(Tensor({ -1, 0, 1, 2, 3, 4, 5, 6 }, 4, 2)):unpack())
    _test("tensor append one-dimensional mixed values",
        Tensor({ 1, "two" }, 2):append(Boolean(true), String("four"))
                               :equals(Tensor({ 1, "two", Boolean(true), String("four") }, 4)):unpack())
    _test("tensor interlace one-dimensional values",
        Tensor({ 1, 3, 5 }, 3):interlace(2, 4, 6)
                              :equals(Tensor({ 1, 2, 3, 4, 5, 6 }, 6)):unpack())
    _test("tensor interlace multidimensional slices",
        Tensor({ 1, 2, 3, 4 }, 2, 2):interlace(Tensor({ 5, 6 }, 1, 2))
                                    :equals(Tensor({ 1, 2, 5, 6, 3, 4 }, 3, 2)):unpack())

    local shuffled = Tensor({ 1, 2, 3, 4, 5, 6 }, 3, 2):shuffle(1)
    local rows_preserved = {}
    for i = 1, 3 do
        local first = shuffled.data[(i - 1) * 2 + 1]
        local second = shuffled.data[(i - 1) * 2 + 2]
        rows_preserved[first] = second == first + 1
    end
    _test("tensor shuffle preserves multidimensional slices",
        rows_preserved[1] and rows_preserved[3] and rows_preserved[5]
            and (rows_preserved[1] and 1 or 0)
            + (rows_preserved[3] and 1 or 0)
            + (rows_preserved[5] and 1 or 0) == 3)

    local nested_inner = Tensor({ 2, Boolean(true), String("nested") }, 3)
    local nested_outer = Tensor({ 1, nested_inner, "end" }, 3)
    _test("tensor contains native and wrapped values recursively",
        nested_outer:contains(1):unpack()
            and nested_outer:contains(Boolean(true)):unpack()
            and nested_outer:contains("nested"):unpack()
            and not nested_outer:contains("missing"):unpack())

    local recursive = Tensor({ Tensor({ 1, 2 }, 2), 3 }, 2)
    recursive:apply(function(value)
        return type(value) == "number" and value * 10 or value
    end)
    _test("tensor apply recurses into nested tensors",
        recursive.data[1]:equals(Tensor({ 10, 20 }, 2)):unpack()
            and recursive.data[2] == 30)
    local function_tensor = Tensor({ function() return 7 end, { value = 2 } }, 2)
    function_tensor:apply(function(value)
        if type(value) == "function" then return value() end
        if type(value) == "table" then return value.value end
        return value
    end)
    _test("tensor apply accepts function and native table elements",
        function_tensor:equals(Tensor({ 7, 2 }, 2)):unpack())

    local collect_source = Tensor({ Tensor({ 1, 2 }, 2), 3 }, 2)
    local collected = collect_source:collect(function(value)
        return type(value) == "number" and value + 1 or value
    end)
    _test("tensor collect is recursive and non-mutating",
        collect_source.data[1]:equals(Tensor({ 1, 2 }, 2)):unpack()
            and collect_source.data[2] == 3
            and collected.data[1]:equals(Tensor({ 2, 3 }, 2)):unpack()
            and collected.data[2] == 4)

    local mixed = Tensor({ 1, true, "text", Boolean(false), String("wrapped") }, 5)
    local mixed_clone = mixed:clone()
    _test("tensor clone and deep equality",
        mixed:equals(mixed_clone):unpack()
            and mixed_clone ~= mixed
            and mixed_clone.data ~= mixed.data
            and mixed_clone.data[4] ~= mixed.data[4]
            and mixed_clone.data[5] ~= mixed.data[5])
    mixed_clone.data[5] = String("changed")
    _test("tensor equality detects changed wrapped element", not mixed:equals(mixed_clone):unpack())

    local table_element = { name = "original", nested = { 1, 2 } }
    local table_tensor = Tensor({ table_element }, 1)
    local table_clone = table_tensor:clone()
    table_clone.data[1].nested[1] = 99
    _test("tensor clone deep-copies native table elements",
        table_tensor.data[1].nested[1] == 1 and table_clone.data[1].nested[1] == 99)

    local reshaped = Tensor({ 1, 2, 3, 4, 5, 6 }, 6):reshape(2, 3)
    _test("tensor reshape preserves row-major values",
        reshaped:equals(Tensor({ 1, 2, 3, 4, 5, 6 }, 2, 3)):unpack()
            and not pcall(function() reshaped:reshape(4, 2) end))

    local boolean_tensor = Tensor({ "true", Boolean(false), 1, 0 }, 4):as_boolean()
    _test("tensor boolean conversion",
        same_values(boolean_tensor.data, { true, false, true, false }))
    local string_tensor = Tensor({ 12, false, Boolean(true), String("x") }, 4):as_string()
    _test("tensor string conversion",
        same_values(string_tensor.data, { "12", "false", "true", "x" }))

    local ascii_decoded = Tensor({ 65, 126 }, 2):from_ascii()
    local ascii_encoded = Tensor({ "A", "~" }, 2):to_ascii()
    _test("tensor ASCII conversion round trip",
        same_values(ascii_decoded.data, { "A", "~" })
            and same_values(ascii_encoded.data, { 65, 126 }))
    local nested_ascii = Tensor({ Tensor({ 65, 66 }, 2), 67 }, 2):from_ascii()
    _test("tensor ASCII conversion recurses into nested tensors",
        nested_ascii.data[1]:equals(Tensor({ "A", "B" }, 2)):unpack()
            and nested_ascii.data[2] == "C")
    _test("tensor ASCII conversion rejects invalid values",
        not pcall(function() Tensor({ 128 }, 1):from_ascii() end)
            and not pcall(function() Tensor({ "é" }, 1):to_ascii() end)
            and not pcall(function() Tensor({ "ab" }, 1):to_ascii() end))

    local serializable = Tensor({
        1, true, false, "comma, colon: and newline\n",
        Boolean(false), String("wrapped (text)"),
        { key = "value", [2] = false },
        Tensor({ "inner", 2.5 }, 2)
    }, 8)
    local tensor_serialized = serializable:serialize()
    local tensor_round_trip = Tensor({}, 0):deserialize(tensor_serialized)
    _test("tensor serialization round trip with mixed nested values",
        tensor_round_trip:equals(serializable):unpack()
            and tostring(serializable) == tensor_serialized)
    local keyed_table = {}
    keyed_table[{ id = 1 }] = { value = "one" }
    keyed_table[{ id = 2 }] = { value = "two" }
    local keyed_tensor = Tensor({ keyed_table }, 1)
    local keyed_round_trip = Tensor({}, 0):deserialize(keyed_tensor:serialize())
    _test("tensor serialization preserves table keys and values",
        keyed_tensor:equals(keyed_round_trip):unpack())

    local cyclic_table = {}
    cyclic_table.self = cyclic_table
    local cyclic_table_tensor = Tensor({ cyclic_table }, 1)
    _test("tensor clone and equality handle cyclic native tables",
        cyclic_table_tensor:equals(cyclic_table_tensor:clone()):unpack()
            and not pcall(function() cyclic_table_tensor:serialize() end))
    _test("tensor serialization round trip special numbers",
        Tensor({ 0 / 0, math.huge, -math.huge }, 3):serialize()
            == Tensor({}, 0):deserialize(Tensor({ 0 / 0, math.huge, -math.huge }, 3):serialize()):serialize())
    _test("tensor serialization rejects unsupported functions",
        not pcall(function() Tensor({ function() end }, 1):serialize() end))
    _test("tensor deserialization rejects malformed input",
        not pcall(function() Tensor({}, 0):deserialize("Tensor[2](n1:1)") end)
            and not pcall(function() Tensor({}, 0):deserialize("not a tensor") end))

    _test("tensor empty dimensions and iteration",
        run_tensor(Tensor({}, 0)) == ""
            and Tensor({}, 0):serialize() == "Tensor[0]()")
    _test("tensor constructor rejects invalid shapes",
        not pcall(function() Tensor({ 1, 2 }, 3) end)
            and not pcall(function() Tensor({ 1 }, -1) end)
            and not pcall(function() Tensor({ 1 }, 1.5) end)
            and not pcall(function() Tensor({ [1] = 1, [3] = 3 }, 3) end))
    _test("tensor mutations reject nil elements",
        not pcall(function() Tensor({ 1 }, 1):append(nil) end)
            and not pcall(function() Tensor({ 1 }, 1):prepend(nil) end)
            and not pcall(function() Tensor({ 1 }, 1):interlace(nil) end))

    local cyclic_tensor = Tensor({ false }, 1)
    cyclic_tensor.data[1] = cyclic_tensor
    local cyclic_clone = cyclic_tensor:clone()
    local cycle_callback_count = 0
    cyclic_tensor:apply(function(value)
        cycle_callback_count = cycle_callback_count + 1
        return value
    end)
    _test("tensor clone and traversal handle cyclic tensor references",
        cyclic_tensor:equals(cyclic_clone):unpack()
            and cyclic_clone.data[1] == cyclic_clone
            and cycle_callback_count == 0
            and not pcall(function() cyclic_tensor:serialize() end))

    io.write("\n", _test_count, " tests, ", _test_failures, " failures\n")
    assert(_test_failures == 0, "test suite failed")
end -- test

return {
    Series = Series,
    Boolean = Boolean,
    String = String,
    Tensor = Tensor,
    Scalar = Scalar,
    Array = Array
}