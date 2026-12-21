
require "common.filesystem"

rt.settings.profiler = {
    n_measurements = 100000,
    max_stack_depth = 256,
    reference_duration = 1 / 60,
    report_threshold = 0.1, -- percent
    out_folder = "profile",
    whitelist = {
        --"HairBody:update",
        --"PlayerBody:(.*)",
        --"SoftBody:(.*)",
        --"VisibilityQuery:(.*)",
        "DelaunayTriangulation:(.*)",
        "ContourQuery:(.*)",
        "BVH:(.*)",
        "SoftBody:(.*)",
        "Spline:(.*)",
        "BoostField:(.*)",
        "(.*)"
    },

    blacklist = {
    }
}

rt.Profiler = meta.class("Profile")

local _stack_start_offset = 1
local _stack_child_time_offset = 2
local _stack_entry_offset = 3
local _stack_stride = 3

function rt.Profiler:instantiate()
    local settings = rt.settings.profiler

    self._measurement_capacity = settings.n_measurements
    self._max_stack_depth = settings.max_stack_depth

    self._data = table.new(0, 256)
    self._n_regions = 0

    local stack_capacity = self._max_stack_depth * _stack_stride
    self._stack = table.new(stack_capacity, 0)
    for i = 1, stack_capacity do
        self._stack[i] = 0
    end
    self._stack_size = 0

    self._frame_start_time = nil
    self._lag_frames_only = false
    self._frame_stats = {
        measurements = table.new(self._measurement_capacity, 0),
        n = 0,
        sum = 0,
        next_measurement = 1
    }
    self._is_recording = false
end

-- writes a measurement into a fixed-size circular buffer
local function _push(entry, duration, capacity)
    local measurements = entry.measurements
    local index = entry.next_measurement

    if entry.n == capacity then
        entry.sum = entry.sum - measurements[index]
    else
        entry.n = entry.n + 1
    end

    measurements[index] = duration
    entry.sum = entry.sum + duration

    index = index + 1
    if index > capacity then
        index = 1
    end

    entry.next_measurement = index
end

local function _push_frame(entry, duration, capacity)
    local measurements = entry.frame_measurements
    local index = entry.frame_next

    if entry.frame_n == capacity then
        entry.frame_sum_total = entry.frame_sum_total - measurements[index]
    else
        entry.frame_n = entry.frame_n + 1
    end

    measurements[index] = duration
    entry.frame_sum_total = entry.frame_sum_total + duration

    index = index + 1
    if index > capacity then
        index = 1
    end

    entry.frame_next = index
end

local function _queue_measurement(entry, duration)
    table.insert(entry.pending_measurements, duration)
    entry.frame_sum = entry.frame_sum + duration
end

function rt.Profiler:register_region(region)
    meta.typecheck(region, mt.String)

    if self._data[region] ~= nil then
        return true
    end

    local capacity = self._measurement_capacity
    local entry = table.new(0, 14)

    entry.measurements = table.new(capacity, 0)
    entry.n = 0
    entry.sum = 0
    entry.next_measurement = 1

    entry.frame_measurements = table.new(capacity, 0)
    entry.frame_n = 0
    entry.frame_sum_total = 0
    entry.frame_next = 1
    entry.frame_sum = 0
    entry.pending_measurements = table.new(16, 0)

    entry.total_samples = 0
    entry.max_samples_per_frame = 0

    entry.lag = {
        measurements = table.new(capacity, 0),
        n = 0,
        sum = 0,
        next_measurement = 1
    }

    self._data[region] = entry
    self._n_regions = self._n_regions + 1

    return true
end

function rt.Profiler:start_region(region)
    meta.typecheck(region, mt.String)

    if self._is_recording == false then
        return
    end

    local entry = self._data[region]
    if entry == nil then
        rt.error(
            "In rt.Profiler: region `", region,
            "` was not registered before recording"
        )
        return
    end

    local depth = self._stack_size + 1
    if depth > self._max_stack_depth then
        rt.error(
            "In rt.Profiler: maximum stack depth exceeded (",
            self._max_stack_depth, ")"
        )
        return
    end

    local stack = self._stack
    local i = (depth - 1) * _stack_stride

    stack[i + _stack_start_offset] = love.timer.getTime()
    stack[i + _stack_child_time_offset] = 0
    stack[i + _stack_entry_offset] = entry

    self._stack_size = depth
end

function rt.Profiler:end_region(region)
    local end_time = love.timer.getTime()

    meta.typecheck(region, mt.String)

    if self._is_recording == false then
        return
    end

    local depth = self._stack_size
    if depth == 0 then
        return
    end

    local stack = self._stack
    local i = (depth - 1) * _stack_stride

    local start_time = stack[i + _stack_start_offset]
    local child_time = stack[i + _stack_child_time_offset]
    local entry = stack[i + _stack_entry_offset]

    local total = end_time - start_time

    if depth > 1 then
        local parent_i = i - _stack_stride
        local parent_child_time_i = parent_i + _stack_child_time_offset

        stack[parent_child_time_i] =
        stack[parent_child_time_i] + total
    end

    local duration = total - child_time

    stack[i + _stack_start_offset] = 0
    stack[i + _stack_child_time_offset] = 0
    stack[i + _stack_entry_offset] = 0
    self._stack_size = depth - 1

    if self._frame_start_time ~= nil then
        _queue_measurement(entry, duration)
    end
end

function rt.Profiler:notify(region, duration)
    meta.typecheck(region, mt.String, duration, mt.Number)

    if self._is_recording == false then
        return
    end

    local entry = self._data[region]
    if entry == nil then
        rt.error(
            "In rt.Profiler: region `", region,
            "` was not registered before recording"
        )
        return
    end

    if self._frame_start_time ~= nil then
        _queue_measurement(entry, duration)
    end
end

function rt.Profiler:notify_start_frame()
    if self._is_recording == false then
        return
    end

    self._frame_start_time = love.timer.getTime()
end

function rt.Profiler:notify_end_of_frame()
    if self._is_recording == false then
        return
    end

    local start_time = self._frame_start_time
    if start_time == nil then
        return
    end

    local duration = love.timer.getTime() - start_time
    self._frame_start_time = nil

    if duration <= 0 then
        for _, entry in pairs(self._data) do
            entry.pending_measurements = table.new(16, 0)
            entry.frame_sum = 0
        end
        return
    end

    local capacity = self._measurement_capacity
    local reference_duration = rt.settings.profiler.reference_duration
    local is_lag_frame = duration > reference_duration
    local should_record_frame = self._lag_frames_only == false or is_lag_frame

    -- divisor is never lower than the reference duration
    local divisor = math.max(duration, reference_duration)

    if should_record_frame then
        _push(self._frame_stats, duration, capacity)
    end

    for _, entry in pairs(self._data) do
        if should_record_frame then
            local n_samples_this_frame = #entry.pending_measurements

            entry.total_samples = entry.total_samples + n_samples_this_frame
            entry.max_samples_per_frame = math.max(
                entry.max_samples_per_frame,
                n_samples_this_frame
            )

            for _, measurement in ipairs(entry.pending_measurements) do
                local normalized = measurement / divisor

                _push(entry, normalized, capacity)

                if is_lag_frame then
                    _push(entry.lag, normalized, capacity)
                end
            end

            _push_frame(entry, entry.frame_sum / divisor, capacity)
        end

        entry.pending_measurements = table.new(16, 0)
        entry.frame_sum = 0
    end
end

local function _copy_ring(values, n, next_index, capacity)
    local result = table.new(n, 0)

    local index
    if n == capacity then
        index = next_index
    else
        index = 1
    end

    for i = 1, n do
        result[i] = values[index]

        index = index + 1
        if index > capacity then
            index = 1
        end
    end

    return result
end

local function _percentiles(t)
    table.sort(t)

    local n = #t
    local function interpolate(p)
        local index = 1 + (n - 1) * p
        local lower = math.floor(index)
        local upper = math.ceil(index)
        local fraction = index - lower

        return t[lower] + (t[upper] - t[lower]) * fraction
    end

    return interpolate(0.50), interpolate(0.75), interpolate(0.95), interpolate(0.99)
end

local function _stddev(t, mean)
    local n = #t
    local sum = 0

    for i = 1, n do
        local delta = t[i] - mean
        sum = sum + delta * delta
    end

    return math.sqrt(sum / n)
end

function rt.Profiler:report()
    local _width = function(str)
        return utf8.len(str) or string.len(str)
    end

    local rows = table.new(self._n_regions, 0)
    local capacity = self._measurement_capacity
    local frame_summary = "frame duration: no measurements"

    if self._frame_stats.n > 0 then
        local frame_data = _copy_ring(
            self._frame_stats.measurements,
            self._frame_stats.n,
            self._frame_stats.next_measurement,
            capacity
        )

        local frame_mean = self._frame_stats.sum / self._frame_stats.n
        local frame_p50, frame_p75, frame_p95, frame_p99 = _percentiles(frame_data)
        local frame_min, frame_max = frame_data[1], frame_data[#frame_data]
        local frame_stddev = _stddev(frame_data, frame_mean)

        local reference_duration = rt.settings.profiler.reference_duration
        frame_summary = string.format(
            "frame data: count = %i | mean = %.2f | p50 = %.2f | p75 = %.2f | p95 = %.2f | p99 = %.2f | max = %.2f | min = %.2f | stddev = %.2f",
            self._frame_stats.n,
            frame_mean / reference_duration * 100,
            frame_p50 / reference_duration * 100,
            frame_p75 / reference_duration * 100,
            frame_p95 / reference_duration * 100,
            frame_p99 / reference_duration * 100,
            frame_max / reference_duration * 100,
            frame_min / reference_duration * 100,
            frame_stddev / reference_duration * 100
        )
    end

    for region, entry in pairs(self._data) do
        if entry.n > 0 then
            local data = _copy_ring(
                entry.measurements,
                entry.n,
                entry.next_measurement,
                capacity
            )

            local mean = entry.sum / entry.n
            local p50, p95, p99 = _percentiles(data)
            local min, max = data[1], data[#data]
            local stddev = _stddev(data, mean)

            local row = table.new(0, 18)
            row.region = region
            row.n_samples = entry.total_samples
            row.max_samples_per_frame = entry.max_samples_per_frame
            row.mean = mean
            row.p50 = p50
            row.p95 = p95
            row.p99 = p99
            row.stddev = stddev
            row.min = min
            row.max = max

            row.frame_mean = 0
            row.frame_p50 = 0
            row.frame_p75 = 0
            row.frame_p95 = 0
            row.frame_p99 = 0
            row.frame_stddev = 0
            row.frame_min = 0
            row.frame_max = 0

            if entry.frame_n > 0 then
                local frame_data = _copy_ring(
                    entry.frame_measurements,
                    entry.frame_n,
                    entry.frame_next,
                    capacity
                )

                local frame_mean = entry.frame_sum_total / entry.frame_n
                local frame_p50, frame_p75, frame_p95, frame_p99 = _percentiles(frame_data)

                row.frame_mean = frame_mean
                row.frame_p50 = frame_p50
                row.frame_p75 = frame_p75
                row.frame_p95 = frame_p95
                row.frame_p99 = frame_p99
                row.frame_min = frame_data[1]
                row.frame_max = frame_data[#frame_data]
                row.frame_stddev = _stddev(frame_data, frame_mean)
            end

            local threshold = 0.1 / 100
            if row.frame_max > threshold then
                table.insert(rows, row)
            end
        end
    end

    table.sort(rows, function(a, b)
        return a.frame_max > b.frame_max
    end)

    local format = function(x)
        return string.format("%.1f", 100 * x)
    end

    local region = "region"
    if rt.Profiler._lag_frames_only == true then
        region = region .. " (lag frames only)"
    end

    local column_headers = {
        region = region,
        frame_max = "fmax",
        frame_p50 = "fp50",
        frame_p75 = "fp75",
        frame_p95 = "fp95",
        frame_p99 = "fp99",
        frame_mean = "fmean",
        frame_stddev = "fσ",
        frame_min = "fmin",
        max = "max",
        p50 = "p50",
        p95 = "p95",
        p99 = "p99",
        mean = "mean",
        stddev = "σ",
        min = "min",
        n_samples = "total samples",
        max_samples_per_frame = "max # samples"
    }

    local column_order = {
        "region",

        "frame_max",
        "frame_mean",
        "frame_p50",
        "frame_p75",
        "frame_p95",
        "frame_p99",
        --"frame_min",
        "frame_stddev",
        --"n_samples",
        "max_samples_per_frame",
        "max",
        "mean",
        "p50",
        "p95",
        "p99",
        "stddev",
        --"min",
    }

    local max_ws = {}
    for _, property in ipairs(column_order) do
        max_ws[property] = _width(column_headers[property])
    end

    for _, row in ipairs(rows) do
        row.region = tostring(row.region)
        row.n_samples = tostring(row.n_samples)
        row.max_samples_per_frame = tostring(row.max_samples_per_frame)

        for _, property in ipairs(column_order) do
            if property ~= "region"
                and property ~= "n_samples"
                and property ~= "max_samples_per_frame"
            then
                row[property] = format(row[property])
            end

            max_ws[property] = math.max(
                max_ws[property],
                _width(row[property])
            )
        end
    end

    local h = "|"
    local v = "-"
    local hv = "+"

    local res = table.new(#rows + 5, 0)

    local pad = function(str, width, left)
        local fill = string.rep(" ", width - _width(str))
        if left then
            return str .. fill
        end
        return fill .. str
    end

    local separator = hv
    for _, property in ipairs(column_order) do
        separator = separator .. string.rep(v, max_ws[property] + 2) .. hv
    end

    local line = h
    for _, property in ipairs(column_order) do
        local label = column_headers[property]
        line = line .. " " .. pad(label, max_ws[property], true) .. " " .. h
    end

    table.insert(res, frame_summary)
    table.insert(res, separator)
    table.insert(res, line)
    table.insert(res, separator)

    for _, row in ipairs(rows) do
        line = h

        for _, property in ipairs(column_order) do
            line = line .. " " .. pad(
                row[property],
                max_ws[property],
                property == "region"
            ) .. " " .. h
        end

        table.insert(res, line)
    end

    table.insert(res, separator)

    local out = table.concat(res, "\n")

    local out_dir = rt.settings.profiler.out_folder
    if bd.is_file(out_dir) then
        rt.error("In rt.Profiler: object at `", out_dir, "` is not a directory")
    elseif not bd.exists(out_dir) then
        bd.create_directory(out_dir)
    end

    local filename = bd.join_path(
        out_dir,
        "profile_" .. string.unique_timestamp() .. ".txt"
    )

    bd.write_file(filename, out)
    rt.log("wrote profiling session to `", filename, "`")

    return out
end

function rt.Profiler:should_profile(name)
    meta.typecheck(name, mt.String)

    for _, x in ipairs(rt.settings.profiler.blacklist) do
        if string.match(name, x) ~= nil then
            return false
        end
    end

    for _, x in ipairs(rt.settings.profiler.whitelist) do
        if string.match(name, x) ~= nil then
            self:register_region(name)
            return true
        end
    end

    return false
end

local function _reset_ring(ring)
    ring.n = 0
    ring.sum = 0
    ring.next_measurement = 1
end

function rt.Profiler:set_is_recording(b)
    if b == true and _G.PROFILE ~= true then
        rt.error("In rt.Profiler: `_G.PROFILE` is disabled, modify conf.lua to enable profiling")
    end

    if b == true then
        -- reset
        local stack = self._stack
        for i = 1, self._max_stack_depth * _stack_stride do
            stack[i] = 0
        end
        self._stack_size = 0
        self._frame_start_time = nil
        _reset_ring(self._frame_stats)

        for _, entry in pairs(self._data) do
            _reset_ring(entry)
            _reset_ring(entry.lag)

            entry.frame_n = 0
            entry.frame_sum_total = 0
            entry.frame_next = 1
            entry.frame_sum = 0
            entry.pending_measurements = table.new(16, 0)
        end
    else
        local stack = self._stack
        for i = 1, self._max_stack_depth * _stack_stride do
            stack[i] = 0
        end
        self._stack_size = 0
        self._frame_start_time = nil
        for _, entry in pairs(self._data) do
            entry.pending_measurements = table.new(16, 0)
            entry.frame_sum = 0
        end
    end

    self._is_recording = b

    if b == true then
        rt.log("In rt.Profiler: profiler is now recording")
    else
        rt.log("In rt.Profiler: profiler is no longer recording")
    end
end

function rt.Profiler:get_is_recording()
    return self._is_recording
end

function rt.Profiler:set_lag_frames_only(b)
    self._lag_frames_only = b
end

rt.Profiler = meta.as_singleton(rt.Profiler)
