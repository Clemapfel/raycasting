rt.settings.spline = {
    discretize_maximum_recursion_depth = 15,
    metric_threshold = 5,
    metric_curvature_weight = 10
}

--- @class rt.Spline
rt.Spline = meta.class("Spline")

--- @brief
function rt.Spline:instantiate(...)
    self:create_from(...)
end

--- @brief
function rt.Spline:create_from(...)
    local first = select(1, ...)
    local points
    if meta.is_number(first) then
        points = {...}
    else
        points = first
    end

    if #points < 2 or #points % 2 ~= 0 then
        rt.error("In rt.Spline: number of coordinates is not a multiple of 2")
    end

    if #points < 4 then
        table.insert(points, points[1])
        table.insert(points, points[2])
    end

    if DEBUG then
        for i, x in ipairs(points) do
            if not meta.is_number(x) then
                rt.error("In rt.Spline: object at position ", i, "  is not a number")
            end
        end
    end

    local first_x, first_y = points[1], points[2]
    local last_x, last_y = points[#points - 1], points[#points]
    local is_closed = math.distance(first_x, first_y, last_x, last_y) < math.eps

    if is_closed then
        points[#points - 1] = first_x
        points[#points] = first_y
        local p0_x = points[#points - 3]
        local p0_y = points[#points - 2]
        table.insert(points, 1, p0_y)
        table.insert(points, 1, p0_x)

        local pn_x = points[5]
        local pn_y = points[6]
        table.insert(points, pn_x)
        table.insert(points, pn_y)
    else
        local p0_x = 2 * points[1] - points[3]
        local p0_y = 2 * points[2] - points[4]
        table.insert(points, 1, p0_y)
        table.insert(points, 1, p0_x)

        local n = #points
        local pn_x = 2 * points[n - 1] - points[n - 3]
        local pn_y = 2 * points[n] - points[n - 2]
        table.insert(points, pn_x)
        table.insert(points, pn_y)
    end

    self._points = points
    self._is_closed = is_closed

    -- cache cubic coefficients
    local num_segments = #points / 2 - 3
    local segments = {}

    for i = 1, num_segments do
        local base_idx = (i - 1) * 2 + 1
        local p0_x, p0_y = points[base_idx], points[base_idx + 1]
        local p1_x, p1_y = points[base_idx + 2], points[base_idx + 3]
        local p2_x, p2_y = points[base_idx + 4], points[base_idx + 5]
        local p3_x, p3_y = points[base_idx + 6], points[base_idx + 7]

        local ax = (-p0_x + 3 * p1_x - 3 * p2_x + p3_x) / 2
        local bx = (2 * p0_x - 5 * p1_x + 4 * p2_x - p3_x) / 2
        local cx = (-p0_x + p2_x) / 2
        local dx = p1_x

        local ay = (-p0_y + 3 * p1_y - 3 * p2_y + p3_y) / 2
        local by = (2 * p0_y - 5 * p1_y + 4 * p2_y - p3_y) / 2
        local cy = (-p0_y + p2_y) / 2
        local dy = p1_y

        local segment_base = (i - 1) * 8
        segments[segment_base + 1] = ax
        segments[segment_base + 2] = bx
        segments[segment_base + 3] = cx
        segments[segment_base + 4] = dx
        segments[segment_base + 5] = ay
        segments[segment_base + 6] = by
        segments[segment_base + 7] = cy
        segments[segment_base + 8] = dy
    end

    self._segments = segments
    self._num_segments = num_segments
    self._num_segments_squared = num_segments * num_segments
    self._first_x, self._first_y = points[3], points[4]
    self._last_x, self._last_y = points[#points - 3], points[#points - 2]
    self._length = nil -- computed on first query
end

--- @brief
function rt.Spline:at(t)
    t = math.clamp(t, 0, 1)

    if t == 0 then
        return self._first_x, self._first_y
    elseif t == 1 then
        return self._last_x, self._last_y
    end

    local num_segments = self._num_segments
    local segment_float = t * num_segments
    local segment_index = math.floor(segment_float) + 1
    local local_t = segment_float - (segment_index - 1)

    if segment_index > num_segments then
        segment_index = num_segments
        local_t = 1.0
    end

    local segments = self._segments
    local segment_base = (segment_index - 1) * 8
    local ax, bx, cx, dx = segments[segment_base + 1], segments[segment_base + 2], segments[segment_base + 3], segments[segment_base + 4]
    local ay, by, cy, dy = segments[segment_base + 5], segments[segment_base + 6], segments[segment_base + 7], segments[segment_base + 8]
    local x = ((ax * local_t + bx) * local_t + cx) * local_t + dx
    local y = ((ay * local_t + by) * local_t + cy) * local_t + dy

    return x, y
end

local _eps = math.eps
local _clamp = math.clamp
local _floor = math.floor
local _sqrt = math.sqrt
local _max = math.max
local _abs = math.abs

--- @brief
function rt.Spline:get_derivative_at(t)
    t = _clamp(t, 0, 1)

    local num_segments = self._num_segments
    if num_segments < 1 then
        return 0, 0
    end

    local segment_float = t * num_segments
    local segment_index = _floor(segment_float) + 1
    local local_t = segment_float - (segment_index - 1)

    if segment_index > num_segments then
        segment_index = num_segments
        local_t = 1.0
    end

    local segments = self._segments
    local segment_base = (segment_index - 1) * 8
    local ax, bx, cx = segments[segment_base + 1], segments[segment_base + 2], segments[segment_base + 3]
    local ay, by, cy = segments[segment_base + 5], segments[segment_base + 6], segments[segment_base + 7]
    local dx = ((3 * ax * local_t + 2 * bx) * local_t + cx) * num_segments
    local dy = ((3 * ay * local_t + 2 * by) * local_t + cy) * num_segments

    return dx, dy
end

local _integrate
do
    -- gauss-legendre quadrature weights
    local _nodes = { -0.9061798459, -0.5384693101, 0, 0.5384693101, 0.9061798459 }
    local _weights = { 0.2369268851, 0.4786286705, 0.5688888889, 0.4786286705, 0.2369268851 }

    -- arc-length integration
    _integrate = function(a, b, f)
        local function gauss_integrate(start, stop)
            local mid = (start + stop) * 0.5
            local half_width = (stop - start) * 0.5
            local result = 0

            for i = 1, 5 do
                local x = mid + half_width * _nodes[i]
                result = result + _weights[i] * f(x)
            end

            return result * half_width
        end

        local function adaptive_step(start, stop, whole_integral, depth)
            if depth > 20 then -- hardcoded safety depth
                return whole_integral
            end

            local mid = (start + stop) * 0.5
            local left = gauss_integrate(start, mid)
            local right = gauss_integrate(mid, stop)
            local combined = left + right

            if _abs(combined - whole_integral) < _eps then
                return combined
            else
                return adaptive_step(start, mid, left, depth + 1) +
                    adaptive_step(mid, stop, right, depth + 1)
            end
        end

        return adaptive_step(a, b, gauss_integrate(a, b), 0)
    end
end

--- @brief get arc length
function rt.Spline:get_length()
    if self._length then return self._length end
    self._length = _integrate(0, 1, function(t)
        return math.magnitude(self:get_derivative_at(t))
    end)

    return self._length
end

local _evaluate_at
do
    _evaluate_at = function(segments, num_segments, first_x, first_y, last_x, last_y, t)
        t = _clamp(t, 0, 1)

        if t == 0 then
            return first_x, first_y
        elseif t == 1 then
            return last_x, last_y
        end

        local segment_float = t * num_segments
        local segment_index = _floor(segment_float) + 1
        local local_t = segment_float - (segment_index - 1)

        if segment_index > num_segments then
            segment_index = num_segments
            local_t = 1.0
        end

        local segment_base = (segment_index - 1) * 8
        local ax, bx, cx, dx = segments[segment_base + 1], segments[segment_base + 2], segments[segment_base + 3], segments[segment_base + 4]
        local ay, by, cy, dy = segments[segment_base + 5], segments[segment_base + 6], segments[segment_base + 7], segments[segment_base + 8]
        local x = ((ax * local_t + bx) * local_t + cx) * local_t + dx
        local y = ((ay * local_t + by) * local_t + cy) * local_t + dy

        return x, y
    end
end

local _min_t = 1
local _max_t = 2
local _x_start = 3
local _y_start = 4
local _x_end = 5
local _y_end = 6
local _next_depth = 7

--- @brief
function rt.Spline:discretize(min_t, max_t)
    if min_t == nil then min_t = 0 end
    if max_t == nil then max_t = 1 end
    meta.typecheck(min_t, mt.Number, max_t, mt.Number)

    local segments = self._segments
    local num_segments = self._num_segments
    local num_segments_squared = self._num_segments_squared
    local first_x, first_y = self._first_x, self._first_y
    local last_x, last_y = self._last_x, self._last_y
    local max_depth = rt.settings.spline.discretize_maximum_recursion_depth
    local metric_threshold = rt.settings.spline.metric_threshold
    local curvature_weight = rt.settings.spline.metric_curvature_weight

    local result = {}
    local result_size = 2
    local x_start, y_start = _evaluate_at(segments, num_segments, first_x, first_y, last_x, last_y, min_t)
    local x_end, y_end = _evaluate_at(segments, num_segments, first_x, first_y, last_x, last_y, max_t)
    result[1], result[2] = x_start, y_start

    local stack = {}
    local stack_size = 1
    stack[_min_t] = min_t
    stack[_max_t] = max_t
    stack[_x_start] = x_start
    stack[_y_start] = y_start
    stack[_x_end] = x_end
    stack[_y_end] = y_end
    stack[_next_depth] = 0

    while stack_size > 0 do
        local base = (stack_size - 1) * _next_depth
        local t_start = stack[base + _min_t]
        local t_end = stack[base + _max_t]
        local x_interval_start = stack[base + _x_start]
        local y_interval_start = stack[base + _y_start]
        local x_interval_end = stack[base + _x_end]
        local y_interval_end = stack[base + _y_end]
        local depth = stack[base + _next_depth]
        stack_size = stack_size - 1

        local append_endpoint = depth >= max_depth
        if not append_endpoint then
            local t_mid = (t_start + t_end) * 0.5
            local t_quarter = t_start + (t_end - t_start) * 0.25
            local t_three_quarters = t_start + (t_end - t_start) * 0.75
            local x_mid, y_mid = _evaluate_at(segments, num_segments, first_x, first_y, last_x, last_y, t_mid)
            local x_quarter, y_quarter = _evaluate_at(segments, num_segments, first_x, first_y, last_x, last_y, t_quarter)
            local x_three_quarters, y_three_quarters = _evaluate_at(segments, num_segments, first_x, first_y, last_x, last_y, t_three_quarters)

            local error_x = x_mid - (x_interval_start + x_interval_end) * 0.5
            local error_y = y_mid - (y_interval_start + y_interval_end) * 0.5
            local error_squared = error_x * error_x + error_y * error_y

            error_x = x_quarter - (x_interval_start * 0.75 + x_interval_end * 0.25)
            error_y = y_quarter - (y_interval_start * 0.75 + y_interval_end * 0.25)
            error_squared = _max(error_squared, error_x * error_x + error_y * error_y)

            error_x = x_three_quarters - (x_interval_start * 0.25 + x_interval_end * 0.75)
            error_y = y_three_quarters - (y_interval_start * 0.25 + y_interval_end * 0.75)
            error_squared = _max(error_squared, error_x * error_x + error_y * error_y)

            local metric
            do
                local t = _clamp(t_mid, 0, 1)

                local segment_float = t * num_segments
                local segment_index = _floor(segment_float) + 1
                local local_t = segment_float - (segment_index - 1)

                if segment_index > num_segments then
                    segment_index = num_segments
                    local_t = 1.0
                end

                -- horner's method
                local segment_base = (segment_index - 1) * 8
                local ax, bx, cx = segments[segment_base + 1], segments[segment_base + 2], segments[segment_base + 3]
                local ay, by, cy = segments[segment_base + 5], segments[segment_base + 6], segments[segment_base + 7]
                local dx = ((3 * ax * local_t + 2 * bx) * local_t + cx) * num_segments
                local dy = ((3 * ay * local_t + 2 * by) * local_t + cy) * num_segments
                local ddx = (6 * ax * local_t + 2 * bx) * num_segments_squared
                local ddy = (6 * ay * local_t + 2 * by) * num_segments_squared

                local speed = _sqrt(dx * dx + dy * dy)
                local acceleration = _sqrt(ddx * ddx + ddy * ddy)

                metric = speed + acceleration * curvature_weight
            end

            local threshold = _max(metric_threshold / (1 + metric), 0.5)
            if error_squared > threshold * threshold then
                local next_depth = depth + 1

                -- right half
                local right_base = stack_size * _next_depth
                stack[right_base + _min_t] = t_mid
                stack[right_base + _max_t] = t_end
                stack[right_base + _x_start] = x_mid
                stack[right_base + _y_start] = y_mid
                stack[right_base + _x_end] = x_interval_end
                stack[right_base + _y_end] = y_interval_end
                stack[right_base + _next_depth] = next_depth

                -- left half
                stack_size = stack_size + 1
                local left_base = stack_size * _next_depth
                stack[left_base + _min_t] = t_start
                stack[left_base + _max_t] = t_mid
                stack[left_base + _x_start] = x_interval_start
                stack[left_base + _y_start] = y_interval_start
                stack[left_base + _x_end] = x_mid
                stack[left_base + _y_end] = y_mid
                stack[left_base + _next_depth] = next_depth
                stack_size = stack_size + 1
            else
                append_endpoint = true
            end
        end

        if append_endpoint then
            result_size = result_size + 1
            result[result_size] = x_interval_end
            result_size = result_size + 1
            result[result_size] = y_interval_end
        end
    end

    return rt.Polyline(result)
end