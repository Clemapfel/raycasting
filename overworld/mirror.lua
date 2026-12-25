require "overworld.visibility_query"

local f = 1
rt.settings.overworld.mirror = {
    distance_threshold = math.huge,
    player_attenuation_radius = f *  0.25, -- fraction of screen size
    segment_detection_radius_factor = f * 3, -- time player radius
    max_n_mirror_segments = 8
}

--- @class ow.Mirror
ow.Mirror = meta.class("Mirror")

local _shader = rt.Shader("overworld/mirror.glsl")
local _noop = function() end

--- @brief
function ow.Mirror:instantiate(stage)
    meta.typecheck(stage, ow.Stage)

    self._stage = stage
    self._scene = stage:get_scene()
    self._radius = 4 * rt.settings.player.radius * rt.settings.player.bottom_wall_ray_length_factor
    self._intensity = 1
    self._mirror_images = nil
    self._last_x, self._last_y = nil, nil
    self._last_aabb_x, self._last_aabb_y = nil, nil
    self._last_aabb_w, self._last_aabb_h = nil, nil
end

local xy_eps, aabb_eps = 1, 1

--- brief
function ow.Mirror:update(_)
    if rt.GameState:get_are_reflections_enabled() == false then return end

    local camera = self._stage:get_camera()
    local px, py = self._scene:get_player():get_physics_body():get_position()
    local aabb_x, aabb_y, aabb_w, aabb_h = camera:get_world_bounds():unpack()

    if self._mirror_images == nil
        or math.distance(px, py, self._last_x, self._last_y) > xy_eps
        or math.abs(aabb_x - self._last_aabb_x) > aabb_eps
        or math.abs(aabb_y - self._last_aabb_y) > aabb_eps
        or math.abs(aabb_w - self._last_aabb_w) > aabb_eps
        or math.abs(aabb_h - self._last_aabb_h) > aabb_eps
    then
        self._mirror_images = self._stage:get_contour_query():get_mirror_images(
            px, py, camera:get_world_bounds()
        )

        self._last_x, self._last_y = px, py
        self._last_aabb_x, self._last_aabb_y = aabb_x, aabb_y
        self._last_aabb_w, self._last_aabb_h = aabb_w, aabb_h
    end
end


--- @brief
function ow.Mirror:set_intensity(intensity)
    self._intensity = intensity
end

--- @brief
function ow.Mirror:draw()
    if rt.GameState:get_are_reflections_enabled() == false then return end

    local player = self._scene:get_player()
    if self._mirror_images == nil
        or #self._mirror_images == 0
        or player:get_is_ghost()
        or player:get_is_disabled()
        or not player:get_is_visible()
    then return end

    local stencil_value = rt.graphics.get_stencil_value()

    love.graphics.push("all")

    -- stencil mirror areas
    rt.graphics.set_stencil_mode(stencil_value, rt.StencilMode.DRAW)
    ow.Hitbox:draw_mask(false, true) -- no sticky, slippery
    ow.MovableHitbox:draw_mask(false, true)

    rt.graphics.set_stencil_mode(stencil_value, rt.StencilMode.TEST, rt.StencilCompareMode.EQUAL)

    -- draw canvases
    local canvas, scale_x, scale_y = self._scene:get_player_canvas()
    local canvas_w, canvas_h = canvas:get_size()

    local camera = self._stage:get_camera()
    local player_opacity = ternary(player:get_is_visible(), 1, 0) * player:get_opacity()

    _shader:bind()
    _shader:send("player_color", { player:get_color():unpack() })
    _shader:send("player_position", { camera:world_xy_to_screen_xy(player:get_position()) })
    _shader:send("camera_scale", camera:get_final_scale())
    _shader:send("intensity", self._intensity)

    local n_drawn = 0
    for image in values(self._mirror_images) do
        local x1, y1, x2, y2 = table.unpack(image.segment)
        local lx1, ly1 = camera:world_xy_to_screen_xy(x1, y1)
        local lx2, ly2 = camera:world_xy_to_screen_xy(x2, y2)

        _shader:send("axis_of_reflection", { lx1, ly1, lx2, ly2 })

        love.graphics.setColor(1, 1, 1, player_opacity)
        love.graphics.draw(
            canvas:get_native(),
            image.x,
            image.y,
            2 * image.angle, -- double rotation = flip
            1 / scale_x,
            -1 / scale_y, -- flip y
            0.5 * canvas_w,
            0.5 * canvas_h
        )

        n_drawn = n_drawn + 1
        if n_drawn >= rt.settings.overworld.mirror.max_n_mirror_segments then
            break
        end
    end
    _shader:unbind()

    rt.graphics.set_stencil_mode(nil)
    love.graphics.pop()
end

--- @brief
function ow.Mirror:draw_bloom()
    -- noop placeholder
end

--- @brief
function ow.Mirror:reset()
    self._mirror_images = nil
    self._last_x, self._last_y = nil, nil
    self._last_aabb_x, self._last_aabb_y = nil, nil
    self._last_aabb_w, self._last_aabb_h = nil, nil
end
