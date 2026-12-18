require "common.filesystem"

rt.settings.profiler = {
    n_measurements = 100000,
    max_stack_depth = 256,
    reference_duration = 1 / 60,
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
        "Spline:(.*)"
    },

    blacklist = {
    }
}

rt.Profiler = meta.class("Profile")

local _stack_start_offset = 1
local _stack_child_time_offset = 2
local _stack_frame_i_offset = 3
local _stack_entry_offset = 4
local _stack_stride = 4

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

    self._frame_i = 1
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

local function _notify_frame_entry(self, entry, frame_i, duration)
    if entry.frame_i == nil then
        entry.frame_i = frame_i
    elseif entry.frame_i ~= frame_i then
        _push_frame(entry, entry.frame_sum, self._measurement_capacity)
        entry.frame_i = frame_i
        entry.frame_sum = 0
    end

    entry.frame_sum = entry.frame_sum + duration
    self._frame_i = self._frame_i + 1
end

function rt.Profiler:register_region(region)
    meta.typecheck(region, mt.String)

    if self._data[region] ~= nil then
        return true
    end

    local capacity = self._measurement_capacity
    local entry = table.new(0, 12)

    entry.region = region
    entry.measurements = table.new(capacity, 0)
    entry.n = 0
    entry.sum = 0
    entry.next_measurement = 1

    entry.frame_measurements = table.new(capacity, 0)
    entry.frame_n = 0
    entry.frame_sum_total = 0
    entry.frame_next = 1
    entry.frame_i = nil
    entry.frame_sum = 0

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
    stack[i + _stack_frame_i_offset] = self._frame_i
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
    local frame_i = stack[i + _stack_frame_i_offset]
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
    stack[i + _stack_frame_i_offset] = 0
    stack[i + _stack_entry_offset] = 0
    self._stack_size = depth - 1

    _push(entry, duration, self._measurement_capacity)
    _notify_frame_entry(self, entry, frame_i, duration)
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

    _push(entry, duration, self._measurement_capacity)
end

function rt.Profiler:_notify_frame(region, frame_i, duration)
    local entry = self._data[region]
    if entry == nil then
        rt.error(
            "In rt.Profiler: region `", region,
            "` was not registered before recording"
        )
        return
    end

    _notify_frame_entry(self, entry, frame_i, duration)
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

local function _median(t)
    table.sort(t)

    local n = #t
    if n % 2 == 1 then
        return t[(n + 1) / 2]
    else
        return (t[n / 2] + t[n / 2 + 1]) / 2
    end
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
    local rows = table.new(self._n_regions, 0)
    local dur = rt.settings.profiler.reference_duration
    local capacity = self._measurement_capacity

    for region, entry in pairs(self._data) do
        if entry.n > 0 then
            local data = _copy_ring(
                entry.measurements,
                entry.n,
                entry.next_measurement,
                capacity
            )

            local mean = entry.sum / entry.n
            local median = _median(data)
            local min, max = data[1], data[#data]
            local stddev = _stddev(data, mean)

            local row = table.new(0, 10)
            row.region = region
            row.n_samples = entry.n
            row.mean = mean / dur
            row.median = median / dur
            row.stddev = stddev / dur
            row.min = min / dur
            row.max = max / dur

            row.frame_mean = 0
            row.frame_max = 0

            if entry.frame_n > 0 then
                local frame_max = 0
                local frame_measurements = entry.frame_measurements

                local index
                if entry.frame_n == capacity then
                    index = entry.frame_next
                else
                    index = 1
                end

                for i = 1, entry.frame_n do
                    frame_max = math.max(
                        frame_max,
                        frame_measurements[index]
                    )

                    index = index + 1
                    if index > capacity then
                        index = 1
                    end
                end

                row.frame_mean =
                (entry.frame_sum_total / entry.frame_n) / dur

                row.frame_max = frame_max / dur
            end

            local threshold = 0.0001
            if row.max > threshold
                or row.mean > threshold
                or row.median > threshold
                or row.frame_max > threshold
            then
                table.insert(rows, row)
            end
        end
    end

    table.sort(rows, function(a, b)
        return a.frame_max > b.frame_max
    end)

    local format = function(x)
        return string.format("%.4f", x)
    end

    local max_ws = {
        region = 0,
        n_samples = 0,
        mean = 0,
        median = 0,
        stddev = 0,
        min = 0,
        max = 0,
        frame_mean = 0,
        frame_max = 0
    }

    for _, row in ipairs(rows) do
        row.region = tostring(row.region)
        row.n_samples = tostring(row.n_samples)
        row.mean = format(row.mean)
        row.median = format(row.median)
        row.stddev = format(row.stddev)
        row.min = format(row.min)
        row.max = format(row.max)
        row.frame_mean = format(row.frame_mean)
        row.frame_max = format(row.frame_max)

        max_ws.region = math.max(max_ws.region, string.len(row.region))
        max_ws.n_samples = math.max(max_ws.n_samples, string.len(row.n_samples))
        max_ws.mean = math.max(max_ws.mean, string.len(row.mean))
        max_ws.median = math.max(max_ws.median, string.len(row.median))
        max_ws.stddev = math.max(max_ws.stddev, string.len(row.stddev))
        max_ws.min = math.max(max_ws.min, string.len(row.min))
        max_ws.max = math.max(max_ws.max, string.len(row.max))
        max_ws.frame_mean = math.max(max_ws.frame_mean, string.len(row.frame_mean))
        max_ws.frame_max = math.max(max_ws.frame_max, string.len(row.frame_max))
    end

    local header = {
        "region",
        "frame_max",
        "max",
        "median",
        "mean",
        "stddev",
        "min",
        "frame_mean",
        "n_samples"
    }

    for _, label in ipairs(header) do
        max_ws[label] = math.max(max_ws[label], string.len(label))
    end

    local h = "|"
    local v = "-"
    local hv = "+"

    local res = table.new(#rows + 3, 0)

    local pad = function(str, width, left)
        local fill = string.rep(" ", width - string.len(str))
        if left then
            return str .. fill
        end
        return fill .. str
    end

    local separator = hv
    for _, label in ipairs(header) do
        separator = separator .. string.rep(v, max_ws[label] + 2) .. hv
    end

    local line = h
    for _, label in ipairs(header) do
        line = line .. " " .. pad(label, max_ws[label], true) .. " " .. h
    end

    table.insert(res, separator)
    table.insert(res, line)
    table.insert(res, separator)

    for _, row in ipairs(rows) do
        line = h

        for _, label in ipairs(header) do
            line = line .. " " .. pad(
                row[label],
                max_ws[label],
                label == "region"
            ) .. " " .. h
        end

        table.insert(res, line)
    end

    table.insert(res, separator)

    local out = table.concat(res, "**\n**")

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

function rt.Profiler:set_is_recording(b)
    local stack = self._stack

    for depth = 1, self._stack_size do
        local i = (depth - 1) * _stack_stride

        stack[i + _stack_start_offset] = 0
        stack[i + _stack_child_time_offset] = 0
        stack[i + _stack_frame_i_offset] = 0
        stack[i + _stack_entry_offset] = 0
    end

    self._stack_size = 0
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

rt.Profiler = meta.as_singleton(rt.Profiler)
