rt.settings.debug_information_manager = {
    performance_metrics_n_frames = 144,
    performance_metrics_interval = 1 -- seconds
}

--- @class DebugInformationManager
rt.DebugInformationManager = meta.class("DebugInformationManager")

--- @brief
function rt.DebugInformationManager:instantiate()
    local now = love.timer.getTime()
    self._update_samples = { now, 0 } -- { timestamp, duration, ... }
    self._draw_samples = { now, 0 } -- { timestamp, duration, ... }
    self._fps_samples = { now, 60 } -- { timestamp, fps, ... }
    self._draw_instants = {}
end

--- @brief
function rt.DebugInformationManager:notify_update_duration(duration)
    local samples = self._update_samples
    table.insert(samples, love.timer.getTime())
    table.insert(samples, duration)
end

--- @brief
function rt.DebugInformationManager:notify_draw_duration(duration)
    local now = love.timer.getTime()
    local samples = self._draw_samples

    table.insert(samples, now)
    table.insert(samples, duration)

    table.insert(self._draw_instants, now)

    local threshold = now - 1 -- last second
    local stale_count = 0

    for i = 1, #self._draw_instants do
        if self._draw_instants[i] >= threshold then
            stale_count = i - 1
            break
        end
    end

    if stale_count > 0 then
        local valid_count = #self._draw_instants - stale_count

        for i = 1, valid_count do
            self._draw_instants[i] = self._draw_instants[i + stale_count]
        end

        for i = valid_count + 1, #self._draw_instants do
            self._draw_instants[i] = nil
        end
    end

    samples = self._fps_samples
    table.insert(samples, now)
    table.insert(samples, #self._draw_instants)
end

local _default_font = love.graphics.getFont()

--- @brief
function rt.DebugInformationManager:draw()
    local threshold = love.timer.getTime() - rt.settings.debug_information_manager.performance_metrics_interval

    -- samples are stored as flat timestamp/value pairs
    local update_samples = function(samples)
        local max = -math.huge
        local sum = 0
        local n_samples = 0
        local first_valid = 1
        local n_values = #samples

        for i = 1, n_values, 2 do
            if samples[i] < threshold then
                first_valid = i + 2
            else
                local value = samples[i + 1]
                max = math.max(max, value)
                sum = sum + value
                n_samples = n_samples + 1
            end
        end

        if first_valid > 1 then
            local n_remaining = n_values - first_valid + 1

            for i = 1, n_remaining do
                samples[i] = samples[i + first_valid - 1]
            end

            for i = n_remaining + 1, n_values do
                samples[i] = nil
            end
        end

        return n_samples > 0 and sum / n_samples or 0, n_samples > 0 and max or 0
    end

    local update_mean, update_max = update_samples(self._update_samples)
    local draw_mean, draw_max = update_samples(self._draw_samples)
    local fps_mean = update_samples(self._fps_samples)

    if rt.GameState:get_draw_debug_information() then
        love.graphics.reset()

        local fps_variance = 0
        local n_fps_samples = #self._fps_samples / 2
        if n_fps_samples > 0 then
            for i = 2, #self._fps_samples, 2 do
                fps_variance = fps_variance + (self._fps_samples[i] - fps_mean)^2
            end
            fps_variance = math.sqrt(fps_variance / n_fps_samples)
        end

        local stats = love.graphics.getStats()
        local n_draws = tostring(stats.drawcalls)
        while #n_draws < 3 do n_draws = "0" .. n_draws end

        local gpu_side_memory = math.ceil(stats.texturememory / 1024 / 1024) -- in mb

        local _, _, refresh = love.window.getMode()
        refresh = 1 / refresh.refreshrate

        local to_percent = function(seconds)
            return math.ceil(seconds / refresh * 100)
        end

        local format = function(value)
            local str = tostring(value)
            while #str < 3 do
                str = "0" .. str
            end
            return str
        end

        local right = table.concat({
            (rt.SceneManager:get_is_screen_recording_active() and "(recording) | " or ""),
            format(math.round(fps_mean)), " fps \u{00B1} " .. format(math.round(fps_variance)) .. " | ",
            format(to_percent(update_mean)), " (", format(to_percent(update_max)), ") % | ",
            format(to_percent(draw_mean)), " (", format(to_percent(draw_max)), ") % | ",
            n_draws, " draws | ",
            gpu_side_memory, " mb "
        })

        love.graphics.setFont(_default_font)
        local str_width = _default_font:getWidth(right)

        local margin = 5
        love.graphics.setColor(1, 1, 1, 1)
        love.graphics.printf(right, love.graphics.getWidth() - str_width - margin, margin, math.huge)

        local current_scene = rt.SceneManager:get_current_scene()
        if current_scene ~= nil then
            local left = current_scene:get_debug_information() or ""
            love.graphics.printf(left, margin * 2, margin, math.huge)
        end
    end
end

rt.DebugInformationManager = meta.as_singleton(rt.DebugInformationManager)
