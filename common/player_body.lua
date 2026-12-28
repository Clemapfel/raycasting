require "common.smoothed_motion"
require "common.polyline"
require "common.soft_body"
require "common.lch_texture"
require "common.player_body_core_type"

rt.settings.player_body = {
    outline_darkening = 0.5,

    core_n_particles = 7,
    body_n_particles = 17,

    core_radius_offset = -3,
    body_radius_offset = 10,

    core_bubble_config = {
        enforce_collision = false,
        enforce_self_collision = false
    },

    core_non_bubble_config = {
        enforce_collision = true,
        enforce_self_collision = false
    },

    body_bubble_config = {
        anchor_compliance = 0,
        anchor_n_constraint_iterations = 1,
        volume_compliance = 1e-4
    },

    body_non_bubble_non_grounded_config = {
        anchor_compliance = 1e-7,
        anchor_n_constraint_iterations = 1,
        volume_compliance = 1e-5,
        volume_n_constraint_iterations = 1,
        distance_compliance = 1e-5,
        bending_n_constraint_iterations = 0,
        damping = 0.95,
        enforce_self_collision = true
    },

    body_non_bubble_grounded_config = {
        anchor_compliance = 1e-7,
        anchor_n_constraint_iterations = 1,
        volume_compliance = 2e-3,
        volume_n_constraint_iterations = 1,
        distance_compliance = 0.25e-3,
        bending_n_constraint_iterations = 1,
        damping = 0.9,
        enforce_self_collision = true
    },

    bubble_stretch = math.sqrt(2),
    bubble_body_offset = 0,

    non_bubble_stretch = 1.05,
    non_bubble_body_offset = 7, -- rope joint for core-body desync

    body_outline_width = 2,
    core_outline_width = 1.5,

    squish_speed = 2, -- fraction
    squish_magnitude = 0.2, -- fraction
}

--- @class rt.PlayerBody
rt.PlayerBody = meta.class("PlayerBody")

--- @enum rt.PlayerBodyState
rt.PlayerBodyState = meta.enum("PlayerBodyState", {
    BUBBLE = true,
    NON_BUBBLE = false
})

local _core_type_to_shader = {
    [rt.PlayerBodyCoreType.DEFAULT] = rt.Shader("common/player_body_core_default.glsl"),
    [rt.PlayerBodyCoreType.SOLID] = rt.Shader("common/player_body_core_solid.glsl")
}
for x in values(meta.get_enum_values(rt.PlayerBodyCoreType)) do
    if _core_type_to_shader[x] == nil then
        rt.error("In rt.PlayerBody: not shader is associated with `PlayerBodyCoreType` `", x, "`")
        _core_type_to_shader[x] = _core_type_to_shader[rt.PlayerBodyCoreType.DEFAULT]
    end
end

local _lch_texture = rt.LCHTexture(256, 64, 256)
local _squished = 1
local _not_squished = 0

_outline_outline_darken = 0.2

--- @brief
function rt.PlayerBody:instantiate(position_x, position_y)
    meta.typecheck(position_x, mt.Number, position_y, mt.Number)

    -- appearance
    self._color = rt.Palette.WHITE
    self._body_body_color = rt.Palette.BLACK
    self._hue = select(3, rt.rgba_to_lcha(self._color:unpack()))
    self._opacity = 1
    self._saturation = 1

    self._body_contraction_motion = rt.SmoothedMotion1D(1)
    self._core_contraction_motion = rt.SmoothedMotion1D(1)
    self._global_contraction_motion = rt.SmoothedMotion1D(1)

    self._body_offset_motion = rt.SmoothedMotion1D(0)

    self._position_x = position_x
    self._position_y = position_y
    self._previous_position_x = position_x
    self._previous_position_y = position_y
    self._frame_interpolation_t = 1
    self._snap_next_position = true
    self._gravity_x = 0
    self._gravity_y = 200

    self._is_disabled = false

    do
        self._core_radius = rt.settings.player.radius + rt.settings.player_body.core_radius_offset
        local core_contour = rt.PolylineCircle(
            position_x, position_y,
            self._core_radius,
            rt.settings.player_body.core_n_particles
        )

        self._body_radius = rt.settings.player.radius + rt.settings.player_body.body_radius_offset
        local body_contour = rt.PolylineCircle(
            position_x, position_y,
            self._body_radius,
            rt.settings.player_body.body_n_particles
        )

        self._core_body = rt.SoftBody(core_contour)
        self._body_body = rt.SoftBody(body_contour)
    end

    self._body_stencil_bodies = {}
    self._core_stencil_bodies = {}

    local squish_speed = rt.settings.player_body.squish_speed

    self._down_squish = false
    self._down_squish_normal_x = nil
    self._down_squish_normal_y = nil
    self._down_squish_origin_x = nil
    self._down_squish_origin_y = nil
    self._down_squish_motion = rt.SmoothedMotion1D(_not_squished, squish_speed)

    self._left_squish = false
    self._left_squish_normal_x = nil
    self._left_squish_normal_y = nil
    self._left_squish_origin_x = nil
    self._left_squish_origin_y = nil
    self._left_squish_motion = rt.SmoothedMotion1D(_not_squished, squish_speed)

    self._right_squish = false
    self._right_squish_normal_x = nil
    self._right_squish_normal_y = nil
    self._right_squish_origin_x = nil
    self._right_squish_origin_y = nil
    self._right_squish_motion = rt.SmoothedMotion1D(_not_squished, squish_speed)

    self._up_squish = false
    self._up_squish_normal_x = nil
    self._up_squish_normal_y = nil
    self._up_squish_origin_x = nil
    self._up_squish_origin_y = nil
    self._up_squish_motion = rt.SmoothedMotion1D(_not_squished, squish_speed)

    self._is_grounded = false

    self._state = rt.PlayerBodyState.BUBBLE
    self:set_state(rt.PlayerBodyState.NON_BUBBLE) -- force update
    self:set_gravity(self._gravity_x, self._gravity_y)
end

--- @brief
function rt.PlayerBody:relax()
    for body in range(
        self._core_body,
        self._body_body
    ) do
        body:relax()
    end

    self:reset_interpolation()
end

--- @brief don't blend across a discontinuity (teleport, reset, pause)
function rt.PlayerBody:reset_interpolation()
    self._previous_position_x = self._position_x
    self._previous_position_y = self._position_y
    self._snap_next_position = true
end

--- @brief
function rt.PlayerBody:set_frame_interpolation(t)
    self._frame_interpolation_t = t
end

--- @brief anchor position to render at this frame
function rt.PlayerBody:get_render_position()
    return math.interpolate2(
        self._previous_position_x, self._previous_position_y,
        self._position_x, self._position_y,
        self._frame_interpolation_t
    )
end

--- @brief offset from the simulated anchor to the rendered anchor
function rt.PlayerBody:_get_render_offset()
    local x, y = self:get_render_position()
    return x - self._position_x, y - self._position_y
end

--- @brief
function rt.PlayerBody:update(delta)
    for body in range(
        self._core_body,
        self._body_body
    ) do
        body:update(delta)
    end

    local t = self._global_contraction_motion:get()
    self._body_body:set_stretch(t * self._body_contraction_motion:get())
    self._core_body:set_stretch(t * self._core_contraction_motion:get())
    self._body_body:set_anchor_offset(self._body_offset_motion:get())

    for motion in range(
        self._body_contraction_motion,
        self._core_contraction_motion,
        self._body_offset_motion,
        self._global_contraction_motion,

        self._down_squish_motion,
        self._right_squish_motion,
        self._up_squish_motion,
        self._left_squish_motion
    ) do
        motion:update(delta)
    end
end

--- @brief
function rt.PlayerBody:get_radius()
    local t = self._global_contraction_motion:get()
    return (1 + t * self._body_contraction_motion:get()) * self._body_radius
end

--- @brief
function rt.PlayerBody:set_body_stencil_bodies(t)
    self._body_stencil_bodies = t
end

--- @brief
function rt.PlayerBody:set_core_stencil_bodies(t)
    self._core_stencil_bodies = t
end

--- @brief
function rt.PlayerBody:set_use_collision(b)
    for body in range(self._core_body, self._body_body) do
        body:set_use_collision(b)
    end
end

--- @brief
function rt.PlayerBody:set_contraction(t)
    self._global_contraction_motion:set_target(t)
end

--- @brief
function rt.PlayerBody:set_contour_query(query)
    meta.typecheck(query, ow.ContourQuery)
    for body in range(
        self._core_body,
        self._body_body
    ) do
        body:set_contour_query(query)
    end
end

--- @brief
function rt.PlayerBody:_apply_transform()
    local magnitude = rt.settings.player_body.squish_magnitude
    local radius = rt.settings.player.radius

    local function apply(motion, normal_x, normal_y, origin_x, origin_y)
        local amount = motion:get()
        if amount <= 0.01 then return end
        normal_x, normal_y = math.normalize(normal_x, normal_y)

        local angle = math.angle(normal_x, normal_y)
        local scale_x = 1 - magnitude * amount

        love.graphics.translate(origin_x, origin_y)
        love.graphics.rotate(angle)
        love.graphics.scale(scale_x, 1)
        love.graphics.rotate(-angle)
        love.graphics.translate(-origin_x, -origin_y)
    end

    apply(self._down_squish_motion,
        self._down_squish_normal_x, self._down_squish_normal_y,
        self._down_squish_origin_x, self._down_squish_origin_y
    )

    apply(self._up_squish_motion,
        self._up_squish_normal_x, self._up_squish_normal_y,
        self._up_squish_origin_x, self._up_squish_origin_y
    )

    apply(self._left_squish_motion,
        self._left_squish_normal_x, self._left_squish_normal_y,
        self._left_squish_origin_x, self._left_squish_origin_y
    )

    apply(self._right_squish_motion,
        self._right_squish_normal_x, self._right_squish_normal_y,
        self._right_squish_origin_x, self._right_squish_origin_y
    )
end

--- @brief
function rt.PlayerBody:get_squish_state()
    -- defaults
    local t, nx, ny, ox, oy = 0, 0, 1, 0, 0

    return
    self._up_squish_motion:get() or t,
    self._up_squish_normal_x or nx, self._up_squish_normal_y or ny,
    self._up_squish_origin_x or ox, self._up_squish_origin_y or oy,

    self._right_squish_motion:get() or t,
    self._right_squish_normal_x or nx, self._right_squish_normal_y or ny,
    self._right_squish_origin_x or ox, self._right_squish_origin_y or oy,

    self._down_squish_motion:get() or t,
    self._down_squish_normal_x or nx, self._down_squish_normal_y or ny,
    self._down_squish_origin_x or ox, self._down_squish_origin_y or oy,

    self._left_squish_motion:get() or t,
    self._left_squish_normal_x or nx, self._left_squish_normal_y or ny,
    self._left_squish_origin_x or ox, self._left_squish_origin_y or oy
end

--- @brief
function rt.PlayerBody:draw_body()
    love.graphics.push("all")

    local stencil_value = rt.graphics.get_stencil_value()
    rt.graphics.set_stencil_mode(stencil_value, rt.StencilMode.DRAW)
    for body in values(self._body_stencil_bodies) do
        body:draw(true) -- mask only
    end

    rt.graphics.set_stencil_mode(stencil_value, rt.StencilMode.TEST, rt.StencilCompareMode.NOT_EQUAL)

    self:_apply_transform()
    love.graphics.translate(self:_get_render_offset())

    rt.Palette.BLACK:bind()

    if self._body_body ~= nil then
        self._body_body:draw_base()
    end

    love.graphics.setLineStyle("smooth")
    love.graphics.setLineJoin("bevel")

    local line_width = rt.settings.player_body.body_outline_width

    if self._body_body ~= nil then
        love.graphics.setLineWidth(line_width + 1)
        rt.Palette.BLACK:bind()
        self._body_body:draw_outline()

        love.graphics.setLineWidth(line_width)
        self._color:bind()
        self._body_body:draw_outline()
    end

    rt.graphics.set_stencil_mode(nil)
    love.graphics.pop()
end

--- @brief
function rt.PlayerBody:draw_core()
    if self._core_body == nil then return end

    love.graphics.push("all")

    local stencil_value = rt.graphics.get_stencil_value()
    rt.graphics.set_stencil_mode(stencil_value, rt.StencilMode.DRAW)
    for body in values(self._core_stencil_bodies) do
        body:draw(true) -- mask only
    end

    rt.graphics.set_stencil_mode(stencil_value, rt.StencilMode.TEST, rt.StencilCompareMode.NOT_EQUAL)

    self:_apply_transform()
    love.graphics.translate(self:_get_render_offset())

    local line_width = rt.settings.player_body.core_outline_width
    love.graphics.setLineJoin("miter")
    self._color:bind()

    local r, g, b = self._color:unpack()

    local core_shader = _core_type_to_shader[rt.GameState:get_player_body_core_type()]
    core_shader:bind()
    core_shader:send("hue", self._hue)
    core_shader:send("elapsed", rt.SceneManager:get_elapsed())
    core_shader:send("saturation",  self._saturation)
    core_shader:send("lch_texture", _lch_texture)
    love.graphics.setColor(1, 1, 1, self._opacity)
    self._core_body:draw_base()
    core_shader:unbind()

    love.graphics.setLineWidth(line_width + 0.75)
    rt.Palette.BLACK:bind()
    self._core_body:draw_outline()

    love.graphics.setLineWidth(line_width)
    self._color:clone():lighten(0.2):bind()
    self._core_body:draw_outline()

    rt.graphics.set_stencil_mode(nil)
    love.graphics.pop()
end

--- @brief
function rt.PlayerBody:set_position(x, y)
    meta.typecheck(x, mt.Number, y, mt.Number)
    if self._snap_next_position then
        self._previous_position_x, self._previous_position_y = x, y
        self._snap_next_position = false
    else
        self._previous_position_x = self._position_x
        self._previous_position_y = self._position_y
    end

    self._position_x = x
    self._position_y = y

    for body in range(self._core_body, self._body_body) do
        body:set_anchor(x, y)
    end
end

--- @brief
function rt.PlayerBody:get_position()
    return self._position_x, self._position_y
end

--- @brief
function rt.PlayerBody:set_color(color)
    meta.typecheck(color, rt.RGBA)
    self._color = color
    self._hue = select(3, rt.rgba_to_lcha(self._color:unpack()))
end

--- @brief
function rt.PlayerBody:set_body_color(color)
    meta.typecheck(color, rt.RGBA)
    self._body_body_color = color
end

--- @brief
function rt.PlayerBody:set_core_color(color)
    self._color = color
end

--- @brief
function rt.PlayerBody:set_opacity(opacity)
    self._opacity = opacity
end

--- @brief
function rt.PlayerBody:set_state(state)
    local settings = rt.settings.player_body

    self._state = state
    if state == rt.PlayerBodyState.BUBBLE then
        self._body_body:set_config({
            damping = 0.9
        })

        self._core_body:set_config(settings.core_bubble_config)
        self._body_body:set_config(settings.body_bubble_config)
        self._body_contraction_motion:set_target_value(settings.bubble_stretch)
        self._body_offset_motion:set_target_value(settings.bubble_body_offset)
    else
        if self._is_grounded then
            self._body_body:set_config(settings.body_non_bubble_grounded_config)
        else
            self._body_body:set_config(settings.body_non_bubble_non_grounded_config)
        end

        self._core_body:set_config(settings.core_non_bubble_config)

        self._body_contraction_motion:set_target_value(settings.non_bubble_stretch)
        self._body_offset_motion:set_target_value(settings.non_bubble_body_offset)
    end
end

--- @brief
function rt.PlayerBody:get_state()
    return self._state
end

--- @brief
function rt.PlayerBody:draw_bloom()
    love.graphics.push("all")

    local stencil_value = rt.graphics.get_stencil_value()
    rt.graphics.set_stencil_mode(stencil_value, rt.StencilMode.DRAW)
    for body in values(self._body_stencil_bodies) do
        body:draw(true) -- mask only
    end

    rt.graphics.set_stencil_mode(stencil_value, rt.StencilMode.TEST, rt.StencilCompareMode.NOT_EQUAL)

    self:_apply_transform()
    love.graphics.translate(self:_get_render_offset())

    love.graphics.setLineStyle("smooth")
    love.graphics.setLineJoin("bevel")
    self._color:bind()

    love.graphics.setLineWidth(rt.settings.player_body.body_outline_width)
    if self._body_body ~= nil then self._body_body:draw_outline() end

    love.graphics.setLineWidth(rt.settings.player_body.core_outline_width)
    if self._core_body ~= nil then self._core_body:draw_outline() end

    love.graphics.pop()

    rt.graphics.set_stencil_mode(nil)
end

--- @brief
function rt.PlayerBody:set_down_squish(b, nx, ny, contact_x, contact_y)
    self._down_squish = b
    self._down_squish_normal_x = nx or self._down_squish_normal_x
    self._down_squish_normal_y = ny or self._down_squish_normal_y
    self._down_squish_origin_x = contact_x or self._down_squish_origin_x
    self._down_squish_origin_y = contact_y or self._down_squish_origin_y

    if b == true then
        self._down_squish_motion:set_target(_squished)
    else
        self._down_squish_motion:set_target(_not_squished)
    end
end

--- @brief
function rt.PlayerBody:set_left_squish(b, nx, ny, contact_x, contact_y)
    self._left_squish = b
    self._left_squish_normal_x = nx or self._left_squish_normal_x
    self._left_squish_normal_y = ny or self._left_squish_normal_y
    self._left_squish_origin_x = contact_x or self._left_squish_origin_x
    self._left_squish_origin_y = contact_y or self._left_squish_origin_y

    if b == true then
        self._left_squish_motion:set_target(_squished)
    else
        self._left_squish_motion:set_target(_not_squished)
    end
end

--- @brief
function rt.PlayerBody:set_right_squish(b, nx, ny, contact_x, contact_y)
    self._right_squish = b
    self._right_squish_normal_x = nx or self._right_squish_normal_x
    self._right_squish_normal_y = ny or self._right_squish_normal_y
    self._right_squish_origin_x = contact_x or self._right_squish_origin_x
    self._right_squish_origin_y = contact_y or self._right_squish_origin_y

    if b == true then
        self._right_squish_motion:set_target(_squished)
    else
        self._right_squish_motion:set_target(_not_squished)
    end
end

--- @brief
function rt.PlayerBody:set_up_squish(b, nx, ny, contact_x, contact_y)
    self._up_squish = b
    self._up_squish_normal_x = nx or self._up_squish_normal_x
    self._up_squish_normal_y = ny or self._up_squish_normal_y
    self._up_squish_origin_x = contact_x or self._up_squish_origin_x
    self._up_squish_origin_y = contact_y or self._up_squish_origin_y

    if b == true then
        self._up_squish_motion:set_target(_squished)
    else
        self._up_squish_motion:set_target(_not_squished)
    end
end

--- @brief
function rt.PlayerBody:set_squish_state(
    up, up_nx, up_ny, up_ox, up_oy,
    right, right_nx, right_ny, right_ox, right_oy,
    down, down_nx, down_ny, down_ox, down_oy,
    left, left_nx, left_ny, left_ox, left_oy
)
    -- up
    self._up_squish = up > 0.01
    self._up_squish_normal_x = up_nx
    self._up_squish_normal_y = up_ny
    self._up_squish_origin_x = up_ox
    self._up_squish_origin_y = up_oy
    self._up_squish_motion:set(up)

    -- right
    self._right_squish = right > 0.01
    self._right_squish_normal_x = right_nx
    self._right_squish_normal_y = right_ny
    self._right_squish_origin_x = right_ox
    self._right_squish_origin_y = right_oy
    self._right_squish_motion:set(right)

    -- down
    self._down_squish = down > 0.01
    self._down_squish_normal_x = down_nx
    self._down_squish_normal_y = down_ny
    self._down_squish_origin_x = down_ox
    self._down_squish_origin_y = down_oy
    self._down_squish_motion:set(down)

    -- left
    self._left_squish = left > 0.01
    self._left_squish_normal_x = left_nx
    self._left_squish_normal_y = left_ny
    self._left_squish_origin_x = left_ox
    self._left_squish_origin_y = left_oy
    self._left_squish_motion:set(left)
end

--- @brief
function rt.PlayerBody:set_gravity(gravity_x, gravity_y)
    self._gravity_x = gravity_x
    self._gravity_y = gravity_y

    for body in range(self._core_body, self._body_body) do
        body:set_gravity(gravity_x, gravity_y)
    end
end

--- @brief
function rt.PlayerBody:set_saturation(t)
    self._saturation = t
end

--- @brief
function rt.PlayerBody:get_saturation()
    return self._saturation
end

--- @brief
function rt.PlayerBody:set_is_disabled(b)
    self._is_disabled = b
end

--- @brief
function rt.PlayerBody:get_is_disabled()
    return self._is_disabled
end

--- @brief
function rt.PlayerBody:set_is_grounded(b)
    if self._is_grounded ~= b then
        self._is_grounded = b
        self:set_state(self._state)
    end
end