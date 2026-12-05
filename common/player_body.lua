require "common.smoothed_motion_1d"
require "common.polyline"
require "common.soft_body"
require "common.lch_texture"
require "common.player_body_core_type"

rt.settings.player_body = {
    outline_darkening = 0.5,
    texture_scale = 4,
    msaa = 2,

    core_n_particles = 16,
    bubble_n_particles = 24,
    hair_n_particles = 21,

    core_radius_offset = -3,
    hair_radius_offset = 10,
    bubble_radius_offset = -2,

    hair_stretch = 2,

    outline_width = 2,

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
for x in values(meta.instances(rt.PlayerBodyCoreType)) do
    if _core_type_to_shader[x] == nil then
        rt.error("In rt.PlayerBody: not shader is associated with `PlayerBodyCoreType` `", x, "`")
        _core_type_to_shader[x] = _core_type_to_shader[rt.PlayerBodyCoreType.DEFAULT]
    end
end

local _lch_texture = rt.LCHTexture(256, 64, 256)
local _squished = 1
local _not_squished = 0

--- @brief
function rt.PlayerBody:instantiate(position_x, position_y)
    meta.typecheck(position_x, mt.Number, position_y, mt.Number)

    -- appearance
    self._color = rt.Palette.WHITE
    self._bubble_body_color = rt.Palette.BLACK
    self._hue = select(3, rt.rgba_to_lcha(self._color:unpack()))
    self._opacity = 1
    self._saturation = 1

    self._bubble_contraction_motion = rt.SmoothedMotion1D(1)
    self._hair_contraction_motion = rt.SmoothedMotion1D(1)
    self._global_contraction_motion = rt.SmoothedMotion1D(1)

    self._position_x = position_x
    self._position_y = position_y
    self._gravity_x = 0
    self._gravity_y = 200
    self._trail_query = nil
    self._trail_use_collision = true

    self._is_disabled = false

    do
        local core_contour = rt.PolylineCircle(
            position_x, position_y,
            rt.settings.player.radius + rt.settings.player_body.core_radius_offset,
            rt.settings.player_body.core_n_particles
        )

        local bubble_contour = rt.PolylineCircle(
            position_x, position_y,
            rt.settings.player.bubble_radius_factor * rt.settings.player.radius + rt.settings.player_body.bubble_radius_offset,
            rt.settings.player_body.bubble_n_particles
        )

        local hair_contour = rt.PolylineCircle(
            position_x, position_y,
            rt.settings.player.radius + rt.settings.player_body.hair_radius_offset,
            rt.settings.player_body.hair_n_particles
        )

        self._bubble_body = rt.SoftBody(bubble_contour)
        self._core_body = rt.SoftBody(core_contour)
        self._hair_body = rt.SoftBody(hair_contour)

        self._hair_body:set_stretch(rt.settings.player_body.hair_stretch)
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

    self._state = rt.PlayerBodyState.BUBBLE
    self:set_state(rt.PlayerBodyState.NON_BUBBLE) -- force update
    self:set_gravity(self._gravity_x, self._gravity_y)

    do
        local mass = 1
        self._trail_body = {
            n_sub_steps = 1,
            n_constraint_iterations = 1,
            x = position_x,
            y = position_y,
            previous_x = position_x,
            previous_y = position_y,
            velocity_x = 0,
            velocity_y = 0,
            radius = 0.5 * rt.settings.player.radius,
            distance = 4 * rt.settings.player.radius,
            distance_compliance = 1e-6,
            collision_compliance = 1e-6,
            damping = 0.92,
            gravity = 800,
            mass = mass,
            inverse_mass = 1 / mass,
            distance_lambda = 0,
            collision_lambdas = {}
        }
    end
end

--- @brief
function rt.PlayerBody:relax()
    for body in range(
        self._core_body,
        self._bubble_body,
        self._hair_body
    ) do
        body:relax()
    end

    local x, y = self._position_x, self._position_y
    local body = self._trail_body
    body.x = x
    body.y = y
    body.previous_x = x
    body.previous_y = y
    body.velocity_x = 0
    body.velocity_y = 0
    table.clear(body.collision_lambdas)
end

--- @brief
function rt.PlayerBody:update(delta)
    for body in range(
        self._core_body,
        self._bubble_body,
        self._hair_body
    ) do
        body:update(delta)
    end

    local t = self._global_contraction_motion:get_value()
    self._bubble_body:set_contraction(t * self._bubble_contraction_motion:get_value())
    self._hair_body:set_contraction(t * self._hair_contraction_motion:get_value())

    for motion in range(
        self._bubble_contraction_motion,
        self._hair_contraction_motion,
        self._global_contraction_motion,

        self._down_squish_motion,
        self._right_squish_motion,
        self._up_squish_motion,
        self._left_squish_motion
    ) do
        motion:update(delta)
    end

    local body = self._trail_body

    if delta > 0 then
        local n_sub_steps = body.n_sub_steps
        local n_constraint_iterations = body.n_constraint_iterations
        local sub_delta = delta / n_sub_steps
        local distance_alpha = body.distance_compliance / (sub_delta * sub_delta)
        local collision_alpha = body.collision_compliance / (sub_delta * sub_delta)
        local enforce_collision = self._trail_use_collision
            and self._trail_query ~= nil

        table.clear(body.collision_lambdas)
        local collision_segments = {}
        if enforce_collision then
            local radius = body.radius
            local bounds = rt.AABB(
                body.x - radius, body.y - radius,
                2 * radius, 2 * radius
            )

            for segment_data in values(self._trail_query:get_visible_segments(
                body.x, body.y, bounds
            )) do
                local ax, ay, bx, by = table.unpack(segment_data.segment)
                table.insert(collision_segments, {
                    ax = ax, ay = ay,
                    bx = bx, by = by,
                    normal_x = segment_data.normal_x,
                    normal_y = segment_data.normal_y
                })
            end
        end

        for _ = 1, n_sub_steps do
            local x, y,
            velocity_x, velocity_y,
            previous_x, previous_y = rt.SoftBody._pre_solve(
                body.x, body.y,
                body.velocity_x, body.velocity_y,
                body.inverse_mass,
                body.gravity * self._gravity_x, body.gravity * self._gravity_y,
                body.damping,
                sub_delta
            )

            dbg(self._gravity_x, self._gravity_y)

            body.x, body.y = x, y
            body.velocity_x, body.velocity_y = velocity_x, velocity_y
            body.previous_x, body.previous_y = previous_x, previous_y

            body.distance_lambda = 0
            for _ = 1, n_constraint_iterations do
                local correction_x, correction_y, _, _, lambda_new =
                rt.SoftBody._enforce_maximum_distance(
                    body.x, body.y,
                    self._position_x, self._position_y,
                    body.inverse_mass, 0,
                    body.distance,
                    distance_alpha,
                    body.distance_lambda
                )

                body.x = body.x + correction_x
                body.y = body.y + correction_y
                body.distance_lambda = lambda_new

                if enforce_collision then
                    for segment_i, segment_data in ipairs(collision_segments) do
                        local correction_x, correction_y, lambda_new =
                        rt.SoftBody._enforce_line_segment_collision(
                            body.x, body.y,
                            body.inverse_mass,
                            body.radius,
                            segment_data.ax, segment_data.ay,
                            segment_data.bx, segment_data.by,
                            segment_data.normal_x, segment_data.normal_y,
                            collision_alpha,
                            body.collision_lambdas[segment_i] or 0
                        )

                        body.x = body.x + correction_x
                        body.y = body.y + correction_y
                        body.collision_lambdas[segment_i] = lambda_new
                    end
                end
            end

            body.velocity_x, body.velocity_y = rt.SoftBody._post_solve(
                body.x, body.y,
                body.previous_x, body.previous_y,
                sub_delta
            )
        end
    end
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
    self._trail_use_collision = b
    for body in range(self._core_body, self._bubble_body, self._hair_body) do
        body:set_use_collision(b)
    end
end

--- @brief
function rt.PlayerBody:set_contraction(t)
    self._global_contraction_motion:set_target_value(t)
end

--- @brief
function rt.PlayerBody:set_contour_query(query)
    meta.typecheck(query, ow.VisibilityQuery)
    self._trail_query = query
    for body in range(
        self._core_body,
        self._bubble_body,
        self._hair_body
    ) do
        body:set_contour_query(query)
    end
end

--- @brief
function rt.PlayerBody:_apply_transform()
    local magnitude = rt.settings.player_body.squish_magnitude
    local radius = rt.settings.player.radius

    local function apply(motion, normal_x, normal_y, origin_x, origin_y)
        local amount = motion:get_value()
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
function rt.PlayerBody:draw_body()
    love.graphics.push("all")

    local stencil_value = rt.graphics.get_stencil_value()
    rt.graphics.set_stencil_mode(stencil_value, rt.StencilMode.DRAW)
    for body in values(self._body_stencil_bodies) do
        body:draw(true) -- mask only
    end

    rt.graphics.set_stencil_mode(nil) --stencil_value, rt.StencilMode.TEST, rt.StencilCompareMode.NOT_EQUAL)

    self:_apply_transform()

    rt.Palette.BLACK:bind()

    if self._hair_body ~= nil then
        self._hair_body:draw_base()
    end

    if self._bubble_body ~= nil then
        self._bubble_body:draw_base()
    end

    love.graphics.setLineStyle("smooth")
    love.graphics.setLineWidth(rt.settings.player_body.outline_width)
    love.graphics.setLineJoin("bevel")
    self._color:bind()

    if self._hair_body ~= nil then
        self._hair_body:draw_outline()
    end

    if self._bubble_body ~= nil then
        self._bubble_body:draw_outline()
    end

    rt.graphics.set_stencil_mode(nil)

    love.graphics.pop()

    love.graphics.setLineWidth(1)
    love.graphics.circle("line", meta.get(self._trail_body, "x", "y", "radius"))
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

    love.graphics.setLineWidth(rt.settings.player_body.outline_width)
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

    self._color:clone():lighten(0.2):bind()
    self._core_body:draw_outline()

    rt.graphics.set_stencil_mode(nil)
    love.graphics.pop()
end

--- @brief
function rt.PlayerBody:set_position(x, y)
    meta.typecheck(x, mt.Number, y, mt.Number)
    self._position_x = x
    self._position_y = y

    for body in range(self._core_body, self._bubble_body, self._hair_body) do
        body:set_anchor(x, y)
    end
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
    self._bubble_body_color = color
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
    self._state = state
    if state == rt.PlayerBodyState.BUBBLE then
        self._bubble_contraction_motion:set_target_value(1)
        self._hair_contraction_motion:set_target_value(0)
    else
        self._bubble_contraction_motion:set_target_value(0)
        self._hair_contraction_motion:set_target_value(1)
    end
end

--- @brief
function rt.PlayerBody:draw_bloom()
    love.graphics.setLineStyle("smooth")
    love.graphics.setLineWidth(rt.settings.player_body.outline_width)
    love.graphics.setLineJoin("bevel")
    self._color:bind()

    for body in range(self._core_body, self._bubble_body, self._hair_body) do
        body:draw_outline()
    end
end

--- @brief
function rt.PlayerBody:set_down_squish(b, nx, ny, contact_x, contact_y)
    self._down_squish = b
    self._down_squish_normal_x = nx or self._down_squish_normal_x
    self._down_squish_normal_y = ny or self._down_squish_normal_y
    self._down_squish_origin_x = contact_x or self._down_squish_origin_x
    self._down_squish_origin_y = contact_y or self._down_squish_origin_y

    if b == true then
        self._down_squish_motion:set_target_value(_squished)
    else
        self._down_squish_motion:set_target_value(_not_squished)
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
        self._left_squish_motion:set_target_value(_squished)
    else
        self._left_squish_motion:set_target_value(_not_squished)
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
        self._right_squish_motion:set_target_value(_squished)
    else
        self._right_squish_motion:set_target_value(_not_squished)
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
        self._up_squish_motion:set_target_value(_squished)
    else
        self._up_squish_motion:set_target_value(_not_squished)
    end
end

--- @brief
function rt.PlayerBody:set_gravity(gravity_x, gravity_y)
    self._gravity_x = gravity_x
    self._gravity_y = gravity_y

    for body in range(self._core_body, self._bubble_body, self._hair_body) do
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
