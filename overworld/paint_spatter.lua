require "overworld.contour_query"

rt.settings.overworld.paint_spatter = {
    line_width = 3.5,
    segment_light_intensity = 0.15
}

--- @class ow.PaintSpatter
ow.PaintSpatter = meta.class("PaintSpatter")

--- @brief
function ow.PaintSpatter:instantiate(stage)
    meta.typecheck(stage, ow.Stage)
    meta.install(self, {
        _stage = stage,
        _scene = stage:get_scene(),

        _segments = {}, -- Table<Table<Number, Number, Number, Number>>
        _segment_colors = {}, -- Table<rt.RGBA>
        _n_segments = 0,

        _impulse = rt.ImpulseSubscriber()
    })
end

--- @brief
function ow.PaintSpatter:update(_)
    local query = self._stage:get_contour_query()

    local player = self._scene:get_player()
    if player:get_is_trail_enabled() and not (player:get_is_disabled() or player:get_is_ghost()) then
        local x, y = player:get_position()
        local radius = player:get_body():get_radius() -- use graphical radius
        query:add_paint(x, y, radius, player:get_color())
    end

    local recorder = self._scene:get_player_recorder()
    if recorder ~= nil and recorder:get_state() == ow.PlayerRecorderState.PLAYBACK then
        local x, y = recorder:get_position()
        local radius = recorder:get_body():get_radius()
        query:add_paint(x, y, radius, recorder:get_color())
    end

    self._bounds = self._scene:get_camera():get_world_bounds()
    self._segments, self._segment_colors, self._n_segments = query:get_paint(self._bounds)
end

local _t = 0.1 -- experimentally determined to compensate best

--- @brief
function ow.PaintSpatter:draw()
    love.graphics.push("all")

    local line_width = rt.settings.overworld.paint_spatter.line_width
    love.graphics.setLineWidth(line_width)
    love.graphics.setLineStyle("rough")
    love.graphics.setLineJoin("bevel")

    local brightness_offset = math.mix(1, rt.settings.impulse_manager.max_brightness_factor, self._impulse:get_pulse())
    for i = 1, self._n_segments do
        local r, g, b, a = self._segment_colors[i]:unpack()
        love.graphics.setColor(
            (r - _t) * brightness_offset,
            (g - _t) * brightness_offset,
            (b - _t) * brightness_offset,
            a
        )
        love.graphics.line(self._segments[i])
    end

    love.graphics.pop()
end

--- @brief
function ow.PaintSpatter:draw_bloom()
    love.graphics.push("all")

    local brightness_offset = math.mix(1, rt.settings.impulse_manager.max_brightness_factor, self._impulse:get_pulse())
    local line_width = rt.settings.overworld.paint_spatter.line_width
    love.graphics.setLineWidth(line_width)
    love.graphics.setLineStyle("rough")
    love.graphics.setLineJoin("bevel")

    for i = 1, self._n_segments do
        local r, g, b, a = self._segment_colors[i]:unpack()
        love.graphics.setColor(
            r * brightness_offset,
            r * brightness_offset,
            r * brightness_offset,
            a
        )

        love.graphics.line(self._segments[i])
    end

    love.graphics.pop()
end

--- @brief
function ow.PaintSpatter:collect_segment_lights(callback)
    local intensity = rt.settings.overworld.paint_spatter.segment_light_intensity
    for i = 1, self._n_segments do
        local segment = self._segments[i]
        local color = self._segment_colors[i]

        local r, g, b, a = color:unpack()
        callback(segment[1], segment[2], segment[3], segment[4], r, g, b, a * intensity)
    end
end

--- @brief
function ow.PaintSpatter:reset()
    self._segments, self._segment_colors, self._n_segments = {}, {}, 0
end