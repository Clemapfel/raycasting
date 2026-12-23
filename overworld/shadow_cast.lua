require "overworld.contour_query"

rt.settings.overworld.shadow_cast = {
    line_width = 4,
    glow_intensity = 0.5,
    segment_light_intensity = 0.15
}

--- @class ow.ShadowCast
ow.ShadowCast = meta.class("ShadowCast")

local _shader = rt.Shader("overworld/shadow_cast.glsl")

--- @brief
function ow.ShadowCast:instantiate(stage)

    self._stage = stage
    self._scene = stage:get_scene()
    self._segments = {}
    self._tris = {}
    self._intensity = 1

    self._update_needed = true
end

--- @brief
function ow.ShadowCast:update(delta)
    if rt.GameState:get_are_dynamic_shadows_enabled() == false then return end

    if self._update_needed then
        local px, py = self._scene:get_player():get_position()
        self._segments, self._tris = self._stage:get_contour_query():get_shadow_cast(
            px, py, self._stage:get_camera():get_world_bounds()
        )

        self._update_needed = false
    end
end

--- @brief
function ow.ShadowCast:set_intensity(t)
    self._intensity = 1 --TODO t
end

--- @brief
function ow.ShadowCast:draw()
    if rt.GameState:get_are_dynamic_shadows_enabled() == false then return end
    -- noop, only bloom
end

--- @brief
function ow.ShadowCast:draw_bloom()
    if rt.GameState:get_are_dynamic_shadows_enabled() == false
        or self._intensity < 0.01
    then
        return
    end

    self._update_needed = true

    local r, g, b, a = self._scene:get_player():get_color():unpack()

    local player = self._scene:get_player()

    if player:get_is_ghost()
        or player:get_is_disabled()
        or not player:get_is_visible()
    then return end

    local camera = self._stage:get_camera()
    local px, py = player:get_position()
    px, py = camera:world_xy_to_screen_xy(px, py)

    love.graphics.push("all")

    _shader:bind()
    _shader:send("player_position", { px, py })

    -- cast is drawn to lightmap bloom, so it will always be drawn above player
    -- Stencil native player bloom
    _shader:send("player_radius", player:get_radius() * camera:get_final_scale())
    --_shader:send("mask", rt.SceneManager:get_light_map():get_mask())

    do
        love.graphics.push()
        love.graphics.setLineWidth(rt.settings.overworld.shadow_cast.line_width)
        local t = self._intensity
        love.graphics.setColor(t * r, t * g, t * b, t * a)
        for segment in values(self._segments) do
            love.graphics.line(segment)
        end
        love.graphics.pop()
    end

    do
        local value = rt.graphics.get_stencil_value()
        rt.graphics.set_stencil_mode(value, rt.StencilMode.DRAW)
        ow.Hitbox:draw_mask(true, true)
        ow.Hitbox:draw_mask(true, true)
        rt.graphics.set_stencil_mode(value, rt.StencilMode.TEST, rt.StencilCompareMode.NOT_EQUAL)

        local t = self._intensity * rt.settings.overworld.shadow_cast.glow_intensity
        love.graphics.setColor(t * r, t * g, t * b, t * a)
        for tri in values(self._tris) do
            love.graphics.polygon("fill", tri)
        end

        rt.graphics.set_stencil_mode(nil)
    end

    _shader:unbind()

    love.graphics.pop()
end

--- @brief
function ow.ShadowCast:collect_segment_lights(callback)
    local r, g, b, a = self._scene:get_player():get_color():unpack()
    local t = self._intensity

    love.graphics.setColor(r, g, b, a)
    for entry in values(self._entries) do
        local ax, ay, bx, by = table.unpack(entry.subsegment)
        callback(
            ax, ay ,
            bx, by,
            r, g, b, rt.settings.overworld.shadow_cast.segment_light_intensity
        )
    end
end

--- @brief
function ow.ShadowCast:reset()
    self._segments, self._tris = {}, {}
end
