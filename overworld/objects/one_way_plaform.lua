require "overworld.movable_object"

rt.settings.overworld.one_way_platform = {
    mesh_thickness = 16 * 2,
    bloom_intensity = 0.5, -- fraction
    direction_light_intensity = 0.5, -- fraction
    line_width = 3,
    outline_width_increase = 4,
    allow_fallthrough = false,

    segment_thickness = 1, -- px
    push_through_coefficient = 0.57 -- the smaller, the more push through force is applied
}

--- @class ow.OneWayPlatform
--- @types Rectangle
ow.OneWayPlatform = meta.class("OneWayPlatform", ow.SolidMovableObject)

local schema = meta.schema({
    other = ow.Object,
    has_end_cap = mt.Optional(ow.Boolean),
    hue = mt.Union(mt.Nil, ow.Number, ow.String), -- hue or "player"
})

local other_schema = meta.schema({}) -- no custom attributes `other`

--- @class ow.OneWayPlatformNode
ow.OneWayPlatformNode = meta.class("OneWayPlatformNode", ow.MovableObject)

local _shader = rt.Shader("overworld/objects/one_way_platform.glsl")
local _lch_texture = rt.LCHTexture(1, 1, 256)
local _n_hue_steps = 13

-- which side of infinite line a point is one
local function _get_side(px, py, x1, y1, x2, y2)
    return math.sign(math.cross(
        x2 - x1,
        y2 - y1,
        px - x1,
        py - y1
    ))
end

--- @brief
function ow.OneWayPlatform:instantiate(object, stage, scene)
    object:validate_schema(schema, ow.ShapeType.POINT)
    self._scene = scene
    self._stage = stage

    if stage.one_way_platform_current_hue_step == nil then
        stage.one_way_platform_current_hue_step = 1
    end

    local other = object:get_object("other", true)
    other:validate_schema(other_schema, ow.ShapeType.POINT)

    local x1, y1 = object.x, object.y
    local x2, y2 = other.x, other.y

    local centroid_x, centroid_y = math.mix2(x1, y1, x2, y2, 0.5)

    x1 = x1 - centroid_x
    y1 = y1 - centroid_y
    x2 = x2 - centroid_x
    y2 = y2 - centroid_y

    self._x1, self._y1, self._x2, self._y2 = x1, y1, x2, y2

    local dx, dy = math.normalize(x2 - x1, y2 - y1)
    local left_dx, left_dy = math.turn_left(dx, dy)
    local right_dx, right_dy = math.turn_right(dx, dy)

    self._has_end_cap = object:get_boolean("has_end_cap", false)
    if self._has_end_cap == nil then self._has_end_cap = true end

    self._original_x, self._original_y = x1, y1
    local body_type = object:get_physics_body_type()
    local world = stage:get_physics_world()

    local segment_r = 3 --rt.settings.overworld.one_way_platform.segment_thickness
    local body_shape = b2.Polygon(
        x1 + left_dx  * segment_r,
        y1 + left_dy  * segment_r,
        x2 - right_dx * segment_r,
        y2 - right_dy * segment_r,
        x2 - left_dx  * segment_r,
        y2 - left_dy  * segment_r,
        x1 + right_dx * segment_r,
        y1 + right_dy * segment_r
    )

    body_shape = b2.Segment(x1, y1, x2, y2)
    body_shape:set_is_one_sided(true)

    local contour_r = rt.settings.overworld.one_way_platform.line_width
    self._contour = rt.Polyline(
        centroid_x + x1 + left_dx  * contour_r,
        centroid_y + y1 + left_dy  * contour_r,
        centroid_x + x2 - right_dx * contour_r,
        centroid_y + y2 - right_dy * contour_r,
        centroid_x + x2 - left_dx  * contour_r,
        centroid_y + y2 - left_dy  * contour_r,
        centroid_x + x1 + right_dx * contour_r,
        centroid_y + y1 + right_dy * contour_r
    )

    self._body = b2.Body(world, body_type, centroid_x, centroid_y, body_shape)
    self._body:add_tag(b2.Tag.STENCIL, b2.Tag.HITBOX, b2.Tag.NO_SQUISH)
    self._body:add_tag(b2.Tag.SEGMENT_LIGHT_SOURCE)
    self._body:set_user_data(self)

    self._body:set_use_continuous_collision(true)

    self._body:set_collides_with(rt.settings.player.player_outer_body_collision_group)
    self._body:set_collision_group(rt.settings.overworld.hitbox.collision_group)

    self._start_x, self._start_y = self._body:get_position()

    -- detect point order by using point offset by normal
    self._sidedness = _get_side(
        math.mix(x1, x2, 0.5) + left_dx * 1,
        math.mix(y1, y2, 0.5) + left_dy * 1,
        x1, y1, x2, y2
    )

    local settings = rt.settings.overworld.one_way_platform
    local thickness = settings.mesh_thickness

    local stencil_r = (settings.line_width + settings.outline_width_increase) * 0.5
    self._stencil_body = b2.Body(world, body_type, centroid_x, centroid_y, b2.Polygon(
        x1 + left_dx * stencil_r,
        y1 + left_dy * stencil_r,
        x2 - right_dx * stencil_r,
        y2 - right_dy * stencil_r,
        x2 - left_dx * stencil_r,
        y2 - left_dy * stencil_r,
        x1 + right_dx * stencil_r,
        y1 + right_dy * stencil_r
    ))

    self._stencil_body:set_collides_with(0x0)
    self._stencil_body:set_collision_group(0x0)
    self._stencil_body:add_tag(b2.Tag.STENCIL)

    -- add wide solid body on opposite site to prevent tunneling at high velocities
    self._update_range = rt.settings.player.max_velocity * rt.SceneManager:get_timestep() * 4

    local protection_r = self._update_range
    local protection_offset = stencil_r -- so raycasting still hits segment instead of protection body

    local boost_r = rt.settings.player.radius
    local boost_shape

    local protection_shape
    if self._sidedness == 1 then
        protection_shape = b2.Polygon(
            x1 + left_dx * protection_offset, y1 + left_dy * protection_offset,
            x2 + left_dx * protection_offset, y2 + left_dy * protection_offset,
            x2 + left_dx * protection_r, y2 + left_dy * protection_r,
            x1 + left_dx * protection_r, y1 + left_dy * protection_r
        )

        self._boost_axis_x, self._boost_axis_y = right_dx, right_dy
    else
        protection_shape = b2.Polygon(
            x1 + right_dx * protection_offset, y1 + right_dy * protection_offset,
            x2 + right_dx * protection_offset, y2 + right_dy * protection_offset,
            x2 + right_dx * protection_r, y2 + right_dy * protection_r,
            x1 + right_dx * protection_r, y1 + right_dy * protection_r
        )

        self._boost_axis_x, self._boost_axis_y = left_dx, left_dy
    end

    self._velocity_protection_body = b2.Body(world, body_type, centroid_x, centroid_y, protection_shape)

    if self._velocity_protection_body:get_type() == b2.BodyType.STATIC then
        self._velocity_protection_body:set_is_enabled(false)
    else
        self._velocity_protection_body:set_is_sensor(true)
    end

    -- graphic

    self._line_draw_vertices = {
        x1, y1,
        x2, y2,
    }

    local line_angle = math.angle(dx, dy)
    self._arc_angle_left_start = line_angle + math.pi / 2
    self._arc_angle_left_end = line_angle + 3 * math.pi / 2
    self._arc_angle_right_start = line_angle - math.pi / 2
    self._arc_angle_right_end = line_angle + math.pi / 2

    local line_width = rt.settings.overworld.one_way_platform.line_width
    local highlight_offset = 0.5 * line_width - 2
    local highlight_shorten = 2 -- px
    local highlight_dx, highlight_dy = math.turn_left(dx, dy)

    if self._has_end_cap then
        self._highlight_draw_vertices = {
            x1 + highlight_dx * highlight_offset + dx * highlight_shorten,
            y1 + highlight_dy * highlight_offset + dy * highlight_shorten,
            x2 + highlight_dx * highlight_offset - dx * highlight_shorten,
            y2 + highlight_dy * highlight_offset - dy * highlight_shorten,
        }
    else
        self._highlight_draw_vertices = {
            x1, y1, x2, y2
        }
    end

    do -- direction mesh, center quad with two quarter circles on both sides
        local width = 1 * thickness
        local down_x, down_y = math.turn_right(math.normalize(dx, dy))
        down_x = down_x * width
        down_y = down_y * width

        dx, dy = math.normalize(dx, dy)

        local overshoot = 10
        local left_x, left_y = -dx * overshoot, -dy * overshoot
        local right_x, right_y = dx * overshoot, dy * overshoot

        x1 = x1 + right_x / 2
        y1 = y1 + right_y / 2
        x2 = x2 + left_x / 2
        y2 = y2 + left_y / 2

        local r, alpha = 1, rt.settings.overworld.one_way_platform.direction_light_intensity
        local segments = 8

        local vertices = {}

        table.insert(vertices, { x1, y1, 0, 0, r, r, r, alpha })
        table.insert(vertices, { x2, y2, 0, 0, r, r, r, alpha })

        -- left quarter circle
        for i = 0, segments do
            local t = i / segments
            local angle = t * math.pi / 2

            local offset_x = left_x * math.cos(angle) + down_x * math.sin(angle)
            local offset_y = left_y * math.cos(angle) + down_y * math.sin(angle)

            table.insert(vertices, {
                x1 + offset_x,
                y1 + offset_y,
                math.cos(angle), math.sin(angle),
                r, r, r, 0
            })
        end

        -- right quarter circle
        for i = 0, segments do
            local t = i / segments
            local angle = t * math.pi / 2

            local offset_x = right_x * math.cos(angle) + down_x * math.sin(angle)
            local offset_y = right_y * math.cos(angle) + down_y * math.sin(angle)

            table.insert(vertices, {
                x2 + offset_x,
                y2 + offset_y,
                math.cos(angle), math.sin(angle),
                r, r, r, 0
            })
        end

        free(self._direction_mesh)
        self._direction_mesh = rt.Mesh(vertices, rt.MeshDrawMode.TRIANGLES)

        -- triangulate
        local indices = {}
        local left_start = 3
        local left_end = left_start + segments

        local right_start = left_end + 1
        local right_end = right_start + segments

        for i = left_start, left_end - 1 do
            table.insert(indices, 1)
            table.insert(indices, i)
            table.insert(indices, i + 1)
        end

        table.insert(indices, 1)
        table.insert(indices, left_end)
        table.insert(indices, 2)

        table.insert(indices, left_end)
        table.insert(indices, right_end)
        table.insert(indices, 2)

        table.insert(indices, left_end)
        table.insert(indices, right_start)
        table.insert(indices, right_end)

        for i = right_start, right_end - 1 do
            table.insert(indices, 2)
            table.insert(indices, i)
            table.insert(indices, i + 1)
        end

        self._direction_mesh:set_vertex_map(indices)
    end

    local hue = object:get_property("hue")
    if hue == nil then
        if stage.one_way_platform_current_hue_step == nil then
            stage.one_way_platform_current_hue_step = 0
        end
        self._hue = math.fract(stage.one_way_platform_current_hue_step % _n_hue_steps / _n_hue_steps)
        stage.one_way_platform_current_hue_step = stage.one_way_platform_current_hue_step + 1
        self._use_player_hue = false
    elseif meta.is_string(hue) then
        if hue == "player" then
            self._hue = 0
            self._use_player_hue = true
        else
            self._hue = rt.Palette.get_hue(hue)
            self._use_player_hue = false
        end
    else
        self._hue = object:get_number("hue", true)
        self._use_player_hue = false
    end

    self._color = rt.RGBA(rt.lcha_to_rgba(0.8, 1, self._hue, 1))
    stage.one_way_platform_current_hue_step = stage.one_way_platform_current_hue_step % _n_hue_steps + 1

    self._stage:signal_connect(self, "initialized", function()
        local other_instance = stage:object_wrapper_to_instance(other)
        -- inject properties, needed for ow.MovableObject
        for key, value in pairs(self) do
            other_instance[key] = value
        end
    end)
end

--- @param r Number buffer to add to the end of each line, only affects is_on_segment
--- @return Number, Number, Boolean
local function _closest_point_on_segment(px, py, ax, ay, bx, by, r)
    local abx = bx - ax
    local aby = by - ay
    local apx = px - ax
    local apy = py - ay
    local ab_length_sq = math.dot(abx, aby, abx, aby)
    local t = math.dot(apx, apy, abx, aby) / ab_length_sq

    local ab_length = math.sqrt(ab_length_sq)
    local t_buffer = r / ab_length

    local is_on_segment = t >= -t_buffer and t <= 1.0 + t_buffer
    t = math.clamp(t, 0.0, 1.0)
    return ax + t * abx, ay + t * aby, is_on_segment
end

local function _ray_line_intersection(px, py, vx, vy, x1, y1, x2, y2)
    local ray_dir_x, ray_dir_y = math.normalize(vx, vy)

    local line_dx = x2 - x1
    local line_dy = y2 - y1

    local diff_x = px - x1
    local diff_y = py - y1

    local det = ray_dir_x * line_dy - ray_dir_y * line_dx

    if math.abs(det) < math.eps then
        return nil -- parallel
    end

    local t = (diff_x * line_dy - diff_y * line_dx) / det
    local u = (diff_x * ray_dir_y - diff_y * ray_dir_x) / det

    local intersection_x = px + ray_dir_x * t
    local intersection_y = py + ray_dir_y * t
    return intersection_x, intersection_y, t
end

--- @brief
function ow.OneWayPlatform:update(delta)
    if not self._stage:get_is_body_visible(self._body) then return end

    local player = self._scene:get_player()
    local player_r = player:get_radius()

    local offset_x, offset_y = self._body:get_position()
    local cx1, cy1 = math.add(self._x1, self._y1, offset_x, offset_y)
    local cx2, cy2 = math.add(self._x2, self._y2, offset_x, offset_y)

    local px, py = player:get_centroid()
    local center_px, center_py = px, py
    local closest_x, closest_y, is_on_segment = _closest_point_on_segment(px, py, cx1, cy1, cx2, cy2, -0.5 * player_r)
    local segment_distance = math.distance(px, py, closest_x, closest_y)

    -- use farthest point on player circle instead of center
    local dx, dy = math.normalize(closest_x - px, closest_y - py)
    px, py = px - dx * player_r, py - dy * player_r

    --[[ if player is on non-solid side, apply force along player velocity to fully push player through
    if player:get_is_bubble() == false
        and segment_distance < player_r
        and _get_side(px, py, cx1, cy1, cx2, cy2) == self._sidedness
    then
        local farthest_px, farthest_py = center_px - dx * player_r, center_py - dy * player_r
        local target_distance = player_r + 1
        local player_vx, player_vy = player:get_physics_body():get_velocity()
        local player_nvx, player_nvy = math.normalize(player_vx, player_vy)

        if player_nvx ~= 0 or player_nvy ~= 0 then
            local intersection_x, intersection_y = _ray_line_intersection(
                farthest_px, farthest_py, player_nvx, player_nvy,
                cx1, cy1, cx2, cy2
            )

            if intersection_x ~= nil and intersection_y ~= nil then
                local axis_x, axis_y = math.normalize(math.subtract(
                    farthest_px, farthest_py,
                    intersection_x, intersection_y
                ))

                local target_x = px + axis_x * target_distance
                local target_y = py + axis_y * target_distance

                local t = rt.settings.overworld.one_way_platform.push_through_coefficient
                local alignment = math.max(0, math.dot(axis_x, axis_y, math.normalize(player_vx, player_vy)))

                local correction_vx = alignment * (target_x - px) / (t * delta)
                local correction_vy = alignment * (target_y - py) / (t * delta)

                local new_vx = player_vx + correction_vx * delta
                local new_vy = player_vy + correction_vy * delta

                player:request_force(self, correction_vx, correction_vy)
            end
        end
    else
        player:request_force(self, nil)
    end
    ]]

    -- update sensor
    if segment_distance < self._update_range then
        local player_side = _get_side(px, py, cx1, cy1, cx2, cy2)

        self._body:set_is_sensor(not (player_side == self._sidedness))
        if self._body:get_type() == b2.BodyType.STATIC then
            self._velocity_protection_body:set_is_enabled(player_side == self._sidedness and is_on_segment)
        else
            self._velocity_protection_body:set_is_sensor(not (player_side == self._sidedness and is_on_segment))
        end
    end
end

--- @brief
function ow.OneWayPlatform:draw()
    if not self._stage:get_is_body_visible(self._body) then return end

    local offset_x, offset_y = self._body:get_position()
    love.graphics.push()
    love.graphics.translate(offset_x, offset_y)

    local x1, y1, x2, y2 = table.unpack(self._line_draw_vertices)

    local base_line_width = rt.settings.overworld.one_way_platform.line_width
    local line_width = base_line_width + rt.settings.overworld.one_way_platform.outline_width_increase
    love.graphics.setLineWidth(line_width)
    rt.Palette.BLACK:bind()
    love.graphics.line(self._line_draw_vertices)

    if self._has_end_cap == true then
        love.graphics.circle("fill", x1, y1, line_width * 0.5)
        love.graphics.circle("fill", x2, y2, line_width * 0.5)
    end

    line_width = base_line_width
    love.graphics.setLineWidth(line_width)

    if self._use_player_hue then
        self._scene:get_player():get_color():bind()
    else
        self._color:bind()
    end

    _shader:bind()
    _shader:send("lch_texture", _lch_texture)
    self._direction_mesh:draw()
    _shader:unbind()

    love.graphics.line(self._line_draw_vertices)

    if self._has_end_cap == true then
        love.graphics.arc("fill", x1, y1, line_width * 0.5, self._arc_angle_left_start, self._arc_angle_left_end)
        love.graphics.arc("fill", x2, y2, line_width * 0.5, self._arc_angle_right_start, self._arc_angle_right_end)
    end

    local highlight_line_width = 2
    local highlight_x1, highlight_y1, highlight_x2, highlight_y2 = table.unpack(self._highlight_draw_vertices)
    love.graphics.setColor(1, 1, 1, 0.5)
    love.graphics.setLineWidth(highlight_line_width)
    love.graphics.line(highlight_x1, highlight_y1, highlight_x2, highlight_y2)

    if self._has_end_cap == true then
        love.graphics.arc("fill", highlight_x1, highlight_y1, 0.5 * highlight_line_width, self._arc_angle_left_start, self._arc_angle_left_end)
        love.graphics.arc("fill", highlight_x2, highlight_y2, 0.5 * highlight_line_width, self._arc_angle_right_start, self._arc_angle_right_end)
    end

    love.graphics.pop()
end

--- @brief
function ow.OneWayPlatform:draw_bloom()
    if not self._stage:get_is_body_visible(self._body) then return end

    local offset_x, offset_y = self._body:get_position()
    love.graphics.push()
    love.graphics.translate(offset_x, offset_y)

    if self._use_player_hue then
        self._scene:get_player():get_color():bind()
    else
        self._color:bind()
    end

    _shader:bind()
    _shader:send("lch_texture", _lch_texture)
    self._direction_mesh:draw()
    _shader:unbind()

    love.graphics.pop()
end

--- @brief
function ow.OneWayPlatform:collect_segment_lights(callback)
    local vertices = self._line_draw_vertices
    local offset_x, offset_y = self._body:get_position()

    local r, g, b, a
    if self._use_player_hue then
        r, g, b, a = self._scene:get_player():get_color():unpack()
    else
        r, g, b, a = self._color:unpack()
    end

    callback(
        vertices[1] + offset_x,
        vertices[2] + offset_y,
        vertices[3] + offset_x,
        vertices[4] + offset_y,
        r, g, b, a
    )
end

--- @brief
function ow.OneWayPlatform:set_position(x, y)
    for body in range(
        self._body,
        self._velocity_protection_body,
        self._stencil_body,
        self._boost_body
    ) do
        body:set_position(x, y)
    end
end

--- @brief
function ow.OneWayPlatform:set_velocity(vx, vy)
    for body in range(
        self._body,
        self._velocity_protection_body,
        self._stencil_body,
        self._boost_body
    ) do
        body:set_velocity(vx, vy)
    end
end

--- @brief
function ow.OneWayPlatform:reset()
    self._velocity_protection_body:set_is_sensor(true)
end

--- @brief
function ow.OneWayPlatform:get_contour()
    local offset_x, offset_y = self._body:get_position()

    local cx1 = offset_x + self._x1
    local cy1 = offset_y + self._y1
    local cx2 = offset_x + self._x2
    local cy2 = offset_y + self._y2

    local dx, dy = math.normalize(cx2 - cx1, cy2 - cy1)
    local left_dx, left_dy = math.turn_left(dx, dy)

    local r = (rt.settings.overworld.one_way_platform.line_width
        + rt.settings.overworld.one_way_platform.outline_width_increase) * 0.5

    local x, y = self._body:get_position()

    -- no contour if disabled
    return rt.Polyline(
        cx1 + left_dx * r - x, cy1 + left_dy * r - y,
        cx2 + left_dx * r - x, cy2 + left_dy * r - y,
        cx2 - left_dx * r - x, cy2 - left_dy * r - y,
        cx1 - left_dx * r - x, cy1 - left_dy * r - y
    )
end

--- @brief
function ow.OneWayPlatform:get_contour_offset()
    return self._body:get_position()
end

--- @brief
function ow.OneWayPlatform:get_contour_tags()
    return ow.ContourTag.PLAYER_COLLISION --, ow.ContourTag.CAST_SHADOW
    -- no shadow, passing across one-way-platform caused flickering flash otherwise
end

--- @brief
function ow.OneWayPlatform:get_contour_type()
    return self._body:get_type()
end