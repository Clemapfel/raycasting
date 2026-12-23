
require "common.stable_sort"

rt.settings.tick_manager = {
    max_n_steps_per_frame = 2
}

--- @class rt.TickManager
rt.TickManager = meta.class("TickManager")

--- @enum rt.TickPriority
rt.TickPriority = {
    HIGHEST = 1,
    HIGHER = 2,
    HIGH = 3,
    DEFAULT = 4,
    LOW = 5,
    LOWER = 6,
    LOWEST = 7
}
rt.TickPriority = meta.enum("TickPriority", rt.TickPriority)

--- @enum rt.TickFrequency
rt.TickFrequency = {
    DEFAULT = 1,
    HZ_30 = 2,
    HZ_60 = 3,
    HZ_120 = 4,
    HZ_240 = 5
}
rt.TickFrequency = meta.enum("TickFrequency", rt.TickFrequency)

local _next_hash = 0

--- @brief
function rt.TickManager:instantiate()
    self._tick_step_to_entry = {}
    self._tick_to_needs_update = {}
    self._hash_to_entry = {}

    for tick_step in values(meta.get_enum_values(rt.TickFrequency)) do
        self._tick_step_to_entry[tick_step] = {
            callbacks = {},
            elapsed = 0
        }

        self._tick_to_needs_update[tick_step] = false
    end

    self._pending_operations = {}
    self._update_depth = 0
end

local function _unregister_now(self, hash)
    local record = self._hash_to_entry[hash]
    if record == nil then
        return
    end

    local tick_step = record.tick_step
    local entry = self._tick_step_to_entry[tick_step]

    for i = #entry.callbacks, 1, -1 do
        if entry.callbacks[i] == record then
            table.remove(entry.callbacks, i)
            break
        end
    end

    self._hash_to_entry[hash] = nil
    self._tick_to_needs_update[tick_step] = true
end

local function _register_now(self, hash, callback, tick_step, tick_priority)
    local record = {
        hash = hash,
        callback = callback,
        tick_step = tick_step,
        tick_priority = tick_priority
    }

    local entry = self._tick_step_to_entry[tick_step]
    table.insert(entry.callbacks, record)

    self._hash_to_entry[hash] = record
    self._tick_to_needs_update[tick_step] = true
end

--- @brief
--- @return Number hash
function rt.TickManager:register(tick_step, callback, tick_priority)
    if tick_priority == nil then
        tick_priority = rt.TickPriority.DEFAULT
    end

    if tick_step == nil then
        tick_step = rt.TickFrequency.DEFAULT
    end

    if DEBUG then
        meta.typecheck_arg_i(tick_step, rt.TickFrequency)
        meta.typecheck_arg_i(callback, mt.Function)
        meta.typecheck_arg_i(tick_priority, rt.TickPriority)
    end

    _next_hash = _next_hash + 1
    local hash = _next_hash

    if self._update_depth > 0 then
        table.insert(self._pending_operations, {
            type = "register",
            hash = hash,
            callback = callback,
            tick_priority = tick_priority,
            tick_step = tick_step
        })
        return hash
    end

    _register_now(self, hash, callback, tick_step, tick_priority)

    return hash
end

--- @brief
function rt.TickManager:unregister(hash)
    if self._update_depth > 0 then
        table.insert(self._pending_operations, {
            type = "unregister",
            hash = hash
        })
        return
    end

    _unregister_now(self, hash)
end

local _tick_step_to_timestep = {
    [rt.TickFrequency.HZ_30] = 1 / 30,
    [rt.TickFrequency.HZ_60] = 1 / 60,
    [rt.TickFrequency.HZ_120] = 1 / 120,
    [rt.TickFrequency.HZ_240] = 1 / 240
}

local _g_debug_traceback = debug.traceback

--- @brief
function rt.TickManager:update(delta)
    self._update_depth = self._update_depth + 1

    local success, error_maybe = xpcall(function()
        -- reorder dirty caches
        for tick_step, needs_update in pairs(self._tick_to_needs_update) do
            if needs_update then
                local entry = self._tick_step_to_entry[tick_step]

                table.stable_sort(entry.callbacks, function(a, b)
                    return a.tick_priority < b.tick_priority
                end)

                self._tick_to_needs_update[tick_step] = false
            end
        end

        -- update callbacks that run every frame
        local entries = self._tick_step_to_entry

        for _, record in ipairs(entries[rt.TickFrequency.DEFAULT].callbacks) do
            record.callback(delta)
        end

        -- update fixed-timestep callbacks
        for tick_step, step in pairs(_tick_step_to_timestep) do
            local entry = entries[tick_step]
            entry.elapsed = entry.elapsed + delta

            local n_steps = 0
            local max_steps = rt.settings.tick_manager.max_n_steps_per_frame * ((1 / 60) / step)

            while entry.elapsed >= step do
                for _, record in ipairs(entry.callbacks) do
                    record.callback(step)
                end

                entry.elapsed = entry.elapsed - step
                n_steps = n_steps + 1

                if n_steps >= max_steps then
                    entry.elapsed = 0
                    break
                end
            end
        end
    end, _g_debug_traceback)

    self._update_depth = self._update_depth - 1

    -- flush pending operations
    if self._update_depth == 0 then
        local pending = self._pending_operations
        self._pending_operations = {}

        for _, operation in ipairs(pending) do
            if operation.type == "register" then
                _register_now(
                    self,
                    operation.hash,
                    operation.callback,
                    operation.tick_step,
                    operation.tick_priority
                )
            else
                _unregister_now(self, operation.hash)
            end
        end
    end

    if not success then
        rt.error(error_maybe, 0)
    end
end

--- @brief
function rt.TickManager:interpolate_position(tick_step, previous_x, previous_y, x, y)
    if DEBUG then
        meta.typecheck(tick_step, rt.TickFrequency, previous_x, mt.Number, previous_y, mt.Number, x, mt.Number, y, mt.Number)
    end

    if tick_step == rt.TickFrequency.DEFAULT then
        return x, y
    else
        local step = _tick_step_to_timestep[tick_step]
        local entry = self._tick_step_to_entry[tick_step]
        local alpha = math.clamp(entry.elapsed / step, 0, 1)
        return
            previous_x + (x - previous_x) * alpha,
            previous_y + (y - previous_y) * alpha
    end
end

--- @brief
function rt.TickManager:interpolate_position(tick_step, previous_x, previous_y, x, y)
    if DEBUG then
        meta.typecheck(tick_step, rt.TickFrequency, previous_x, mt.Number, previous_y, mt.Number, x, mt.Number, y, mt.Number)
    end

    if tick_step == rt.TickFrequency.DEFAULT then
        return x, y
    else
        local step = _tick_step_to_timestep[tick_step]
        local entry = self._tick_step_to_entry[tick_step]
        local alpha = math.clamp(entry.elapsed / step, 0, 1)
        return
        previous_x + (x - previous_x) * alpha,
        previous_y + (y - previous_y) * alpha
    end
end

--- @brief
function rt.TickManager:get_frame_interpolation(tick_step)
    meta.typecheck(tick_step, rt.TickFrequency)

    if tick_step == rt.TickFrequency.DEFAULT then return 1 end

    local step = _tick_step_to_timestep[tick_step]
    local entry = self._tick_step_to_entry[tick_step]
    if entry == nil then
        rt.error("In rt.Tickmanager.get_frame_interpolation: expected `rt.TickFrequency`, got `", meta.typeof(tick_step), "`")
        return 0
    end

    return math.clamp(entry.elapsed / step, 0, 1)
end

--- @brief
function rt.TickManager:clear()
    for tick_step, entry in pairs(self._tick_step_to_entry) do
        for _, record in ipairs(entry.callbacks) do
            self._hash_to_entry[record.hash] = nil
        end

        entry.callbacks = {}
        -- entry.elapsed = 0

        self._tick_to_needs_update[tick_step] = false
    end
end
