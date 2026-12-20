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

        -- flat arrays with four numbers per segment/color
        _segments = {},
        _segment_colors = {},
        _n_segments = 0,

        _impulse = rt.ImpulseSubscriber()
    })
end



local last_x, last_y, last_radius = 0, 0, 0
local last_r, last_g, last_b = 0, 0, 0

local last_recorder_x, last_recorder_y, last_recorder_radius = 0, 0, 0
local last_recorder_r, last_recorder_g, last_recorder_b = 0, 0, 0

local xy_eps, rgb_eps = 1, 0.01

--- brief
function ow.PaintSpatter:update(_)
    local query = self._stage:get_contour_query()

    local player = self._scene:get_player()
    if player:get_is_trail_enabled() and not (player:get_is_disabled() or player:get_is_ghost()) then
        local x, y = player:get_position()
        local radius = player:get_radius()
        local r, g, b = player:get_color():unpack()

        if math.distance(x, y, last_x, last_y) > xy_eps
            or math.abs(radius - last_radius) > 1
            or math.distance3(r, g, b, last_r, last_g, last_b) > rgb_eps then
            query:add_paint(x, y, radius, player:get_color())
            last_x, last_y, last_radius = x, y, radius
            last_r, last_g, last_b = r, g, b
        end
    end

    local recorder = self._scene:get_player_recorder()
    if recorder ~= nil and recorder:get_state() == ow.PlayerRecorderState.PLAYBACK then
        local x, y = recorder:get_position()
        local radius = recorder:get_radius()
        local r, g, b = player:get_color():unpack()

        if math.distance(x, y, last_recorder_x, last_recorder_y) > xy_eps
            or math.abs(radius - last_recorder_radius) > 1
            or math.distance3(r, g, b, last_recorder_r, last_recorder_g, last_recorder_b) > rgb_eps then
            query:add_paint(x, y, radius, player:get_color())
            last_recorder_x, last_recorder_y, last_recorder_radius = x, y, radius
            last_recorder_r, last_recorder_g, last_recorder_b = r, g, b
        end
    end

    self._bounds = self._scene:get_camera():get_world_bounds()
    self._segments, self._segment_colors, self._n_segments = query:get_paint(
        self._bounds,
        self._segments,
        self._segment_colors
    )
end

local _t = 0.1 -- experimentally determined to compensate best

--- @brief
function ow.PaintSpatter:draw()
    love.graphics.push("all")

    love.graphics.setLineWidth(rt.settings.overworld.paint_spatter.line_width)
    love.graphics.setLineStyle("rough")
    love.graphics.setLineJoin("bevel")

    local brightness_offset = math.mix(
        1,
        rt.settings.impulse_manager.max_brightness_factor,
        self._impulse:get_pulse()
    )

    local segments = self._segments
    local colors = self._segment_colors
    for i = 0, self._n_segments - 1 do
        local base = i * 4
        local r = colors[base + 1]
        local g = colors[base + 2]
        local b = colors[base + 3]
        local a = colors[base + 4]

        love.graphics.setColor(
            (r - _t) * brightness_offset,
            (g - _t) * brightness_offset,
            (b - _t) * brightness_offset,
            a
        )
        love.graphics.line(
            segments[base + 1],
            segments[base + 2],
            segments[base + 3],
            segments[base + 4]
        )
    end

    love.graphics.pop()
end

--- @brief
function ow.PaintSpatter:draw_bloom()
    love.graphics.push("all")

    local brightness_offset = math.mix(
        1,
        rt.settings.impulse_manager.max_brightness_factor,
        self._impulse:get_pulse()
    )
    love.graphics.setLineWidth(rt.settings.overworld.paint_spatter.line_width)
    love.graphics.setLineStyle("rough")
    love.graphics.setLineJoin("bevel")

    local segments = self._segments
    local colors = self._segment_colors
    for i = 0, self._n_segments - 1 do
        local base = i * 4
        local r = colors[base + 1]
        local a = colors[base + 4]

        -- bloom uses luminance from the red channel, matching the previous renderer
        local brightness = r * brightness_offset
        love.graphics.setColor(brightness, brightness, brightness, a)
        love.graphics.line(
            segments[base + 1],
            segments[base + 2],
            segments[base + 3],
            segments[base + 4]
        )
    end

    love.graphics.pop()
end

--- @brief
function ow.PaintSpatter:collect_segment_lights(callback)
    local intensity = rt.settings.overworld.paint_spatter.segment_light_intensity
    local segments = self._segments
    local colors = self._segment_colors

    for i = 0, self._n_segments - 1 do
        local base = i * 4
        callback(
            segments[base + 1],
            segments[base + 2],
            segments[base + 3],
            segments[base + 4],
            colors[base + 1],
            colors[base + 2],
            colors[base + 3],
            colors[base + 4] * intensity
        )
    end
end

--- @brief
function ow.PaintSpatter:reset()
    table.clear(self._segments)
    table.clear(self._segment_colors)
    self._n_segments = 0
end
