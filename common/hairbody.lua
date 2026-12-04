require "common.interpolation_functions"

rt.settings.hairbody = {
    default = {
        damping = 0.98,
        n_sub_steps = 4,
        n_constraint_iterations = 4,

        distance_compliance = 0,
        enforce_distance = true,

        orthogonal_compliance = 0,
        enforce_orthogonal = true,

        bending_compliance = 0,
        enforce_bending = false,

        contour_collision_compliance = 0,
        enforce_contour_collision = true,

        enforce_angle = true,
        angle_compliance = 0,

        anchor_compliance = 0,
        enforce_anchor = true
    }
}

require "common.softbody"

--- @class rt.HairBody
rt.HairBody = meta.class("HairBody")

local _x_offset = 0
local _y_offset = 1
local _previous_x_offset = 2
local _previous_y_offset = 3
local _velocity_x_offset = 4
local _velocity_y_offset = 5
local _radius_offset = 6
local _mass_offset = 7
local _inverse_mass_offset = 8

local _distance_previous_data_i_offset = 9
local _distance_target_offset = 10
local _distance_lambda_offset = 11

local _orthogonal_sign_offset = 12
local _orthogonal_bi_offset = 13
local _orthogonal_ci_offset = 14
local _orthogonal_lambda_offset = 15

local _bending_previous_data_i_offset = 16
-- bending target is always straight line
local _bending_next_data_i_offset = 17
local _bending_lambda_offset = 18

local _angle_dx_offset = 19
local _angle_dy_offset = 20
local _angle_lambda_offset = 21

local _mesh_vertex_index_offset = 22

local _noop_index = 0
local _particle_i_to_data_offset = function(particle_i)
    if particle_i == _noop_index then return _noop_index end
    return (particle_i - 1) * (_mesh_vertex_index_offset + 1) + 1
end

local _segment_ax_offset = 0
local _segment_ay_offset = 1
local _segment_bx_offset = 2
local _segment_by_offset = 3
local _segment_nx_offset = 4
local _segment_ny_offset = 5
local _segment_stride = 6

local _segment_i_to_data_offset = function(segment_i)
    return (segment_i - 1) * _segment_stride + 1
end

local _get_segment_lambda_i = function(particle_i, segment_i, n_particles)
    return (segment_i - 1) * n_particles + particle_i
end

--- @brief
function rt.HairBody:instantiate(
    x, y,
    tail_length, tail_n_particles,
    head_radius, head_n_particles
)
    if head_radius == nil then head_radius = rt.settings.player.radius end
    if head_n_particles == nil then head_n_particles = 16 end
    if tail_length == nil then tail_length = 4 * head_radius end
    if tail_n_particles == nil then tail_n_particles = 19 end

    meta.typecheck(
        x, mt.Number, y, mt.Number,
        tail_length, mt.Number, tail_n_particles, mt.Number,
        head_radius, mt.Number, head_n_particles, mt.Number
    )

    self._particles = {}
    self._query = nil

    self._gravity_x, self._gravity_y = 0, 0
    self._anchor_x, self._anchor_y = x, y
    self._anchor_lambda_x, self._anchor_lambda_y = 0, 0
    self._contraction = 1
    self._should_collide = true
    self._reverse_iteration = true
    self._n_particles = head_n_particles + 1 + 3 * tail_n_particles

    self._collision_segments = {}
    self._collision_lambdas = table.new(self._n_particles, 0)

    local particle_i = 0
    local data = self._particles

    local add = function(
        px, py,
        distance_previous_i,
        orthogonal_sign, orthogonal_bi, orthogonal_ci,
        bending_previous_i, bending_next_i,
        angle_dx, angle_dy,
        radius, mass
    )
        meta.typecheck(px, mt.Number, py, mt.Number,
            distance_previous_i, mt.Number,
            orthogonal_sign, mt.Number, orthogonal_bi, mt.Number, orthogonal_ci, mt.Number,
            bending_previous_i, mt.Number, bending_next_i, mt.Number,
            angle_dx, mt.Number, angle_dy, mt.Number,
            radius, mt.Number, mass, mt.Number
        )

        particle_i = particle_i + 1
        local base = _particle_i_to_data_offset(particle_i)

        local distance_previous_data_i, length
        if distance_previous_i ~= _noop_index then
            -- rest length
            distance_previous_data_i = _particle_i_to_data_offset(distance_previous_i)
            length = math.distance(
                px, py,
                data[distance_previous_data_i + _x_offset],
                data[distance_previous_data_i + _y_offset]
            )
        else
            distance_previous_data_i = _noop_index
            length = 0
        end

        local orthgonal_data_bi = _particle_i_to_data_offset(orthogonal_bi)
        local orthogonal_data_ci = _particle_i_to_data_offset(orthogonal_ci)
        local bending_previous_data_i = _particle_i_to_data_offset(bending_previous_i)
        local bending_next_data_i = _particle_i_to_data_offset(bending_next_i)

        mass = mass or 1
        data[base + _x_offset] = px
        data[base + _y_offset] = py
        data[base + _previous_x_offset] = px
        data[base + _previous_y_offset] = py
        data[base + _velocity_x_offset] = 0
        data[base + _velocity_y_offset] = 0
        data[base + _radius_offset] = radius or 1
        data[base + _mass_offset] = mass
        data[base + _inverse_mass_offset] = 1 / mass

        data[base + _distance_previous_data_i_offset] = distance_previous_data_i
        data[base + _distance_target_offset] = length
        data[base + _distance_lambda_offset] = 0

        data[base + _orthogonal_sign_offset] = orthogonal_sign
        data[base + _orthogonal_bi_offset] = orthgonal_data_bi
        data[base + _orthogonal_ci_offset] = orthogonal_data_ci
        data[base + _orthogonal_lambda_offset] = 0

        data[base + _bending_previous_data_i_offset] = bending_previous_data_i
        data[base + _bending_next_data_i_offset] = bending_next_data_i
        data[base + _bending_lambda_offset] = 0

        data[base + _angle_dx_offset] = angle_dx
        data[base + _angle_dy_offset] = angle_dy
        data[base + _angle_lambda_offset] = 0
        data[base + _mesh_vertex_index_offset] = 0

        return particle_i
    end

    local cx, cy = x, y
    self._head_start_i = nil
    self._head_end_i = nil
    self._tail_start_i = nil
    self._tail_end_i = nil

    -- head
    local head_i = add(
        cx, cy,
        _noop_index, -- distance
        0, _noop_index, _noop_index, -- orthogonal
        _noop_index, _noop_index, -- bending
        0, 0, -- angle
        1,
        1
    )

    do -- overwrite mass data
        local i = _particle_i_to_data_offset(head_i)
        data[i + _mass_offset] = 0
        data[i + _inverse_mass_offset] = 0
    end

    self._head_start_i = particle_i + 1

    local outer_head_indices = {}
    for j = 1, head_n_particles do
        local angle = (j - 1) / head_n_particles * math.tau

        local dx, dy = math.cos(angle), math.sin(angle)
        local px = cx + dx * head_radius
        local py = cy + dy * head_radius
        local outer_head_i = add(
            px, py,
            head_i, -- distance,
            0,  _noop_index, _noop_index, -- orthogonal no applicable
            _noop_index, _noop_index, -- bending set later
            dx, dy, -- angle
            head_radius,
            (math.tau * head_radius) / head_n_particles,
            1
        )

        table.insert(outer_head_indices, outer_head_i)
    end

    local get_bending_indices = function(is, j)
        local previous = _particle_i_to_data_offset(is[math.wrap(j - 1, #is)])
        local current = _particle_i_to_data_offset(is[math.wrap(j + 0, #is)])
        local next = _particle_i_to_data_offset(is[math.wrap(j + 1, #is)])
        return previous, current, next
    end

    local get_orthogonal_indices = function(is, ai, bi)
        return _particle_i_to_data_offset(is[math.wrap(ai, #is)]),
        _particle_i_to_data_offset(is[math.wrap(bi, #is)])
    end

    -- for head, bending is applied around circular contour
    local head_n = outer_head_indices
    for j = 1, #outer_head_indices do
        local previous, current, next = get_bending_indices(outer_head_indices, j)
        data[current + _bending_previous_data_i_offset] = previous
        data[current + _bending_next_data_i_offset] = next
    end

    self._head_end_i = particle_i

    local tail_height_easing = function(t)
        return math.clamp(0.05, 0.5, (1 - t)) * head_radius
    end

    local tail_mass_easing = function(t)
        return 1
    end

    local tail_radius_easing = function(t)
        return head_radius
    end

    -- tail
    local tail_particle_r = head_radius / 2
    local tail_dx, tail_dy = 1, 0
    local tail_tdx, tail_tdy = math.turn_left(tail_dx, tail_dy)
    local tail_bdx, tail_bdy = math.turn_right(tail_dx, tail_dy)
    local previous_mid_i = head_i

    self._tail_start_i = particle_i + 1

    local spine_indices, top_indices, bottom_indices = {}, {}, {}

    table.insert(spine_indices, 1) -- head root

    for j = 1, tail_n_particles do
        local t = j / tail_n_particles
        local step = t * tail_length
        local mid_x = cx + tail_dx * step
        local mid_y = cy + tail_dy * step

        local height = tail_height_easing(t)
        local mass = tail_mass_easing(t)

        -- spine
        local mid_i = add(
            mid_x, mid_y,
            previous_mid_i, -- distance
            0, _noop_index, _noop_index, -- orthogonal set later
            _noop_index, _noop_index, -- bending set later
            0, 0,
            tail_particle_r,
            mass
        )

        -- top rib
        local top_i = add(
            mid_x + tail_tdx * height,
            mid_y + tail_tdy * height,
            mid_i, -- distance
            -1, _noop_index, _noop_index, -- orthogonal
            _noop_index, _noop_index, -- bending
            0, 0,
            tail_particle_r,
            mass
        )

        -- bottom rib
        local bottom_i = add(
            mid_x + tail_bdx * height,
            mid_y + tail_bdy * height,
            mid_i, -- distance
            1, _noop_index, _noop_index, -- orthogonal
            _noop_index, _noop_index, -- bending
            0, 0,
            tail_particle_r,
            mass
        )

        table.insert(spine_indices, mid_i)
        table.insert(top_indices, top_i)
        table.insert(bottom_indices, bottom_i)

        previous_mid_i = mid_i
    end

    -- spine connected in a line
    for j = 1, #spine_indices do
        local previous, current, next = get_bending_indices(spine_indices, j)
        data[current + _bending_previous_data_i_offset] = previous
        data[current + _bending_next_data_i_offset] = next

        -- spine has no angle constraint
        data[current + _orthogonal_bi_offset] = _noop_index
        data[current + _orthogonal_ci_offset] = _noop_index
    end

    -- ribs orthogonal to last two spine vertices
    do
        rt.assert(#top_indices == #bottom_indices)
        for j = 1, #top_indices do
            local current_spine = _particle_i_to_data_offset(spine_indices[j + 1])
            local previous_spine = _particle_i_to_data_offset(spine_indices[j])

            local top = _particle_i_to_data_offset(top_indices[j])
            data[top + _orthogonal_bi_offset] = current_spine
            data[top + _orthogonal_ci_offset] = previous_spine

            local bottom = _particle_i_to_data_offset(bottom_indices[j])
            data[bottom + _orthogonal_bi_offset] = current_spine
            data[bottom + _orthogonal_ci_offset] = previous_spine
        end
    end

    self._draw_contour_indices = {}

    -- outer ribs connected in a loop, right to left through top, then left to right through bottom
    local tail_contour_indices = {}
    for j = 1, #top_indices, 1 do
        table.insert(tail_contour_indices, top_indices[j])
    end

    for j = #bottom_indices, 1, -1 do
        table.insert(tail_contour_indices, bottom_indices[j])
    end

    for j = 1, #tail_contour_indices do
        local previous, current, next = get_bending_indices(tail_contour_indices, j)
        data[current + _bending_previous_data_i_offset] = previous
        data[current + _bending_next_data_i_offset] = next

        table.insert(self._draw_contour_indices, current)
    end

    self._tail_end_i = particle_i

    do
        local min_x, min_y, max_x, max_y = math.huge, math.huge, -math.huge, -math.huge
        for i = 1, self._n_particles do
            local x, y = data[i + _x_offset], data[i + _y_offset]
            min_x = math.min(min_x, x)
            min_y = math.min(min_y, y)
            max_x = math.max(max_x, x)
            max_y = math.max(max_y, y)
        end

        self._bounds = rt.AABB(min_x, min_y, max_x - min_y, max_y - min_y)
    end

    self:_update_mesh()
    self._mesh_update_needed = false
end

function rt.HairBody:set_contour_query(query)
    meta.typecheck(query, ow.VisibilityQuery)
    self._query = query
    return self
end

function rt.HairBody:set_use_collision(b)
    meta.typecheck(b, mt.Boolean)
    self._should_collide = b
end

function rt.HairBody:set_gravity(dx, dy)
    meta.typecheck(self, rt.HairBody, dx, mt.Number, dy, mt.Number)
    self._gravity_x, self._gravity_y = dx, dy
    return self
end

function rt.HairBody:set_anchor(x, y)
    meta.typecheck(
        self, rt.HairBody,
        x, mt.Optional(mt.Number),
        y, mt.Optional(mt.Number)
    )

    self._anchor_x = x
    self._anchor_y = y
    self._anchor_lambda_x = 0
    self._anchor_lambda_y = 0
    return self
end

function rt.HairBody:set_contraction(factor)
    meta.typecheck(self, rt.HairBody, factor, mt.Number)
    self._contraction = math.max(factor, 0.001)
    return self
end

function rt.HairBody:set_config(config)
    -- TODO
end

function rt.HairBody:relax()
    local data = self._particles
    local x, y = self._anchor_x, self._anchor_y
    for particle_i = 1, self._n_particles do
        local i = _particle_i_to_data_offset(particle_i)
        data[i + _x_offset] = x
        data[i + _y_offset] = y
    end
end

do -- update
    local _enforce_distance = rt.SoftBody._enforce_exact_distance
    local _enforce_bending = rt.SoftBody._enforce_bending
    local _enforce_orthogonal = rt.SoftBody._enforce_orthogonal
    local _enforce_polygon_collision = rt.SoftBody._enforce_polygon_collision
    local _enforce_direction = rt.SoftBody._enforce_direction
    local _enforce_line_segment_collision = rt.SoftBody._enforce_line_segment_collision
    local _pre_solve = rt.SoftBody._pre_solve
    local _post_solve = rt.SoftBody._post_solve

    local _point_segment_distance = function(px, py, ax, ay, bx, by)
        local abx, aby = bx - ax, by - ay
        local length_squared = abx * abx + aby * aby

        if length_squared <= math.eps then
            return math.magnitude(px - ax, py - ay), ax, ay
        end

        local t = ((px - ax) * abx + (py - ay) * aby) / length_squared

        if t < 0 then t = 0 elseif t > 1 then t = 1 end

        local closest_x = ax + t * abx
        local closest_y = ay + t * aby

        return math.magnitude(px - closest_x, py - closest_y), closest_x, closest_y
    end

    function rt.HairBody:update(delta)
        meta.typecheck(self, rt.HairBody, delta, mt.Number)
        if delta <= 0 then return self end

        local override = self._override or {}
        local default = rt.settings.hairbody.default

        local get_setting = function(name)
            if override[name] ~= nil then
                return override[name]
            elseif default[name] ~= nil then
                return default[name]
            else
                rt.error("In rt.HairBody.update: unhandled settings key `", name, "`")
            end
        end

        local damping = get_setting("damping")
        local timestep = delta

        local contraction = self._contraction
        local n_sub_steps = get_setting("n_sub_steps")
        local n_constraint_iterations = get_setting("n_constraint_iterations")
        local max_n_steps = rt.settings.hairbody.max_n_steps
        rt.assert(timestep > 0 and n_sub_steps > 0,
            "In rt.HairBody.update: timestep and substep count must be positive")

        local sub_delta = timestep / n_sub_steps
        local sub_delta_sq = sub_delta * sub_delta

        local distance_alpha = get_setting("distance_compliance") / sub_delta_sq
        local contour_alpha = get_setting("contour_collision_compliance") / sub_delta_sq
        local bending_alpha = get_setting("bending_compliance") / sub_delta_sq
        local orthogonal_alpha = get_setting("orthogonal_compliance") / sub_delta_sq
        local angle_alpha = get_setting("angle_compliance") / sub_delta_sq

        local enforce_distance = get_setting("enforce_distance")
        local enforce_collision = get_setting("enforce_contour_collision")
        local enforce_bending = get_setting("enforce_bending")
        local enforce_anchor = get_setting("enforce_anchor")
        local enforce_angle = get_setting("enforce_angle")
        local enforce_orthogonal = get_setting("enforce_orthogonal")

        enforce_collision = enforce_collision and self._should_collide

        local data = self._particles
        local n_particles = self._n_particles
        local collision_query = self._query
        local nearby_contours = {}

        local anchor_x, anchor_y = self._anchor_x, self._anchor_y
        enforce_anchor = enforce_anchor and anchor_x ~= nil and anchor_y ~= nil

        local gravity_x, gravity_y = self._gravity_x / damping, self._gravity_y / damping

        local min_x, min_y, max_x, max_y = math.huge, math.huge, -math.huge, -math.huge

        table.clear(self._collision_segments)
        table.clear(self._collision_lambdas)

        local segments = self._collision_segments
        local segment_lambdas = self._collision_lambdas

        local n_segments = 0
        for segment_data in values(self._query:get_oriented_segments_in_area(
            self._bounds.x + 0.5 * self._bounds.width,
            self._bounds.y + 0.5 * self._bounds.height,
            self._bounds
        )) do
            local ax, ay, bx, by = table.unpack(segment_data.segment)
            local nx, ny = segment_data.normal_x, segment_data.normal_y
            local base = _segment_i_to_data_offset(n_segments + 1)
            segments[base + _segment_ax_offset] = ax
            segments[base + _segment_ay_offset] = ay
            segments[base + _segment_bx_offset] = bx
            segments[base + _segment_by_offset] = by
            segments[base + _segment_nx_offset] = nx
            segments[base + _segment_ny_offset] = ny

            n_segments = n_segments + 1
        end

        local reverse_iteration = self._reverse_iteration or false
        for _ = 1, n_sub_steps do
            -- pre solve
            for particle_i = 1, n_particles do
                local i = _particle_i_to_data_offset(particle_i)
                local new_x, new_y, new_velocity_x, new_velocity_y, previous_x, previous_y = _pre_solve(
                    data[i + _x_offset],
                    data[i + _y_offset],
                    data[i + _velocity_x_offset],
                    data[i + _velocity_y_offset],
                    data[i + _inverse_mass_offset],
                    gravity_x,
                    gravity_y,
                    damping,
                    sub_delta
                )

                data[i + _x_offset] = new_x
                data[i + _y_offset] = new_y
                data[i + _velocity_x_offset] = new_velocity_x
                data[i + _velocity_y_offset] = new_velocity_y
                data[i + _previous_x_offset] = previous_x
                data[i + _previous_y_offset] = previous_y

                data[i + _distance_lambda_offset] = 0
                data[i + _orthogonal_lambda_offset] = 0
                data[i + _bending_lambda_offset] = 0
            end

            self._anchor_lambda_x = 0
            self._anchor_lambda_y = 0

            -- reset, also preallocate lambdas
            for i = 1, n_particles * n_segments do
                segment_lambdas[i] = 0
            end

            reverse_iteration = not reverse_iteration
            local first_particle_i, last_particle_i, particle_step
            if reverse_iteration then
                first_particle_i, last_particle_i, particle_step = n_particles, 1, -1
            else
                first_particle_i, last_particle_i, particle_step = 1, n_particles, 1
            end

            for _ = 1, n_constraint_iterations do
                if enforce_distance then
                    for particle_i = first_particle_i, last_particle_i, particle_step do
                        -- distance
                        if enforce_distance then
                            local ai = _particle_i_to_data_offset(particle_i)
                            local bi = data[ai + _distance_previous_data_i_offset]
                            if bi ~= _noop_index then
                                local ax, ay = data[ai + _x_offset], data[ai + _y_offset]
                                local bx, by = data[bi + _x_offset], data[bi + _y_offset]
                                local inverse_mass_a = data[ai + _inverse_mass_offset]
                                local inverse_mass_b = data[bi + _inverse_mass_offset]
                                local lambda_before = data[ai + _distance_lambda_offset]

                                local correction_ax, correction_ay, correction_bx, correction_by, lambda_new = _enforce_distance(
                                    ax, ay, bx, by,
                                    inverse_mass_a, inverse_mass_b,
                                    data[ai + _distance_target_offset] * contraction,
                                    distance_alpha,
                                    lambda_before
                                )

                                data[ai + _x_offset] = ax + correction_ax
                                data[ai + _y_offset] = ay + correction_ay
                                data[bi + _x_offset] = bx + correction_bx
                                data[bi + _y_offset] = by + correction_by
                                data[ai + _distance_lambda_offset] = lambda_new
                            end
                        end
                    end
                end

                -- enforce line a -> b to be orthogonal to b -> c, so ribs are at a right angle to spine
                if enforce_orthogonal then
                    for particle_i = 1, n_particles do
                        local ai = _particle_i_to_data_offset(particle_i)
                        local bi = data[ai + _orthogonal_bi_offset]
                        local ci = data[ai + _orthogonal_ci_offset]
                        if bi ~= _noop_index and ci ~= _noop_index then
                            local ax, ay = data[ai + _x_offset], data[ai + _y_offset]
                            local bx, by = data[bi + _x_offset], data[bi + _y_offset]
                            local cx, cy = data[ci + _x_offset], data[ci + _y_offset]

                            local lambda_before = data[ai + _orthogonal_lambda_offset]

                            local correction_ax, correction_ay,
                            correction_bx, correction_by,
                            correction_cx, correction_cy,
                            lambda_new = _enforce_orthogonal(
                                data[ai + _x_offset], data[ai + _y_offset],
                                data[bi + _x_offset], data[bi + _y_offset],
                                data[ci + _x_offset], data[ci + _y_offset],
                                data[ai + _inverse_mass_offset],
                                data[bi + _inverse_mass_offset],
                                data[ci + _inverse_mass_offset],
                                data[ai + _orthogonal_sign_offset],
                                orthogonal_alpha,
                                lambda_before
                            )

                            data[ai + _x_offset] = data[ai + _x_offset] + correction_ax
                            data[ai + _y_offset] = data[ai + _y_offset] + correction_ay
                            data[bi + _x_offset] = data[bi + _x_offset] + correction_bx
                            data[bi + _y_offset] = data[bi + _y_offset] + correction_by
                            data[ci + _x_offset] = data[ci + _x_offset] + correction_cx
                            data[ci + _y_offset] = data[ci + _y_offset] + correction_cy

                            data[ai + _orthogonal_lambda_offset] = lambda_new -- self stores lambda
                        end
                    end
                end

                if enforce_bending then
                    for particle_i = 1, n_particles do
                        local bi = _particle_i_to_data_offset(particle_i) -- current
                        local ai = data[bi + _bending_previous_data_i_offset] -- previous
                        local ci = data[bi + _bending_next_data_i_offset] -- next

                        if ai ~= _noop_index and ci ~= _noop_index then
                            local ax, ay = data[ai + _x_offset], data[ai + _y_offset]
                            local bx, by = data[bi + _x_offset], data[bi + _y_offset]
                            local cx, cy = data[ci + _x_offset], data[ci + _y_offset]
                            local inverse_mass_a = data[ai + _inverse_mass_offset]
                            local inverse_mass_b = data[bi + _inverse_mass_offset]
                            local inverse_mass_c = data[ci + _inverse_mass_offset]

                            local lambda_before = data[bi + _bending_lambda_offset] -- `current` stroes lambda
                            local correction_ax, correction_ay,
                            correction_bx, correction_by,
                            correction_cx, correction_cy,
                            lambda_new = _enforce_bending(
                                data[ai + _x_offset], data[ai + _y_offset],
                                data[bi + _x_offset], data[bi + _y_offset],
                                data[ci + _x_offset], data[ci + _y_offset],
                                data[ai + _inverse_mass_offset],
                                data[bi + _inverse_mass_offset],
                                data[ci + _inverse_mass_offset],
                                0, -- rest
                                bending_alpha,
                                lambda_before
                            )

                            data[ai + _x_offset] = data[ai + _x_offset] + correction_ax
                            data[ai + _y_offset] = data[ai + _y_offset] + correction_ay
                            data[bi + _x_offset] = data[bi + _x_offset] + correction_bx
                            data[bi + _y_offset] = data[bi + _y_offset] + correction_by
                            data[ci + _x_offset] = data[ci + _x_offset] + correction_cx
                            data[ci + _y_offset] = data[ci + _y_offset] + correction_cy

                            data[bi + _bending_lambda_offset] = lambda_new
                        end
                    end
                end

                if enforce_angle then
                    local bi = _particle_i_to_data_offset(1)

                    for particle_i = 1, n_particles do
                        local ai = _particle_i_to_data_offset(particle_i)
                        local dx, dy = data[ai + _angle_dx_offset], data[ai + _angle_dy_offset]

                        if dx ~= 0 or dy ~= 0 then
                            local correction_ax, correction_ay, correction_bx, correction_by, lambda_new = _enforce_direction(
                                data[ai + _x_offset], data[ai + _y_offset],
                                data[bi + _x_offset], data[bi + _y_offset],
                                data[ai + _inverse_mass_offset],
                                data[bi + _inverse_mass_offset],
                                dx, dy,
                                angle_alpha,
                                data[ai + _angle_lambda_offset]
                            )

                            data[ai + _x_offset] = data[ai + _x_offset] + correction_ax
                            data[ai + _y_offset] = data[ai + _y_offset] + correction_ay
                            data[bi + _x_offset] = data[bi + _x_offset] + correction_bx
                            data[bi + _y_offset] = data[bi + _y_offset] + correction_by
                            data[ai + _angle_lambda_offset] = lambda_new
                        end
                    end
                end

                if enforce_collision and collision_query ~= nil then
                    for segment_i = 1, n_segments do
                        local si = _segment_i_to_data_offset(segment_i)
                        local ax, ay, bx, by, nx, ny =
                            segments[si + _segment_ax_offset],
                            segments[si + _segment_ay_offset],
                            segments[si + _segment_bx_offset],
                            segments[si + _segment_by_offset],
                            segments[si + _segment_nx_offset],
                            segments[si + _segment_ny_offset]

                        for particle_i = 1, n_particles, 1 do
                            local i = _particle_i_to_data_offset(particle_i)
                            local x, y = data[i + _x_offset], data[i + _y_offset]
                            local radius = 1 --data[i + _radius_offset]

                            if _point_segment_distance(x, y, ax, ay, bx, by) <= radius then
                                local lambda_i = _get_segment_lambda_i(particle_i, segment_i, n_particles)
                                local lambda = segment_lambdas[lambda_i] or 0
                                local correction_x, correction_y, new_lambda = _enforce_line_segment_collision(
                                    x, y,
                                    data[i + _inverse_mass_offset],
                                    radius,
                                    ax, ay, bx, by, nx, ny,
                                    contour_alpha,
                                    lambda
                                )

                                data[i + _x_offset] = x + correction_x
                                data[i + _y_offset] = y + correction_y
                                segment_lambdas[lambda_i] = new_lambda
                            end
                        end
                    end
                end

                if enforce_anchor then
                    local i = _particle_i_to_data_offset(1)
                    data[i + _x_offset] = self._anchor_x
                    data[i + _y_offset] = self._anchor_y
                end
            end -- n_constraint_iterations

            for particle_i = 1, n_particles do
                local i = _particle_i_to_data_offset(particle_i)
                local velocity_x, velocity_y, new_x, new_y = _post_solve(
                    data[i + _x_offset],
                    data[i + _y_offset],
                    data[i + _previous_x_offset],
                    data[i + _previous_y_offset],
                    sub_delta
                )

                local radius = data[i + _radius_offset]
                if new_x - radius < min_x then min_x = new_x - radius end
                if new_y - radius < min_y then min_y = new_y - radius end
                if new_x + radius > max_x then max_x = new_x + radius end
                if new_y + radius > max_y then max_y = new_y + radius end

                data[i + _velocity_x_offset] = velocity_x
                data[i + _velocity_y_offset] = velocity_y
            end

            self._bounds:reformat(min_x, min_y, max_x - min_x, max_y - min_y)
        end -- n_sub_steps

        self._reverse_iteration = reverse_iteration
        self._mesh_update_needed = true

        return self
    end
end

function rt.HairBody:_update_mesh()
    local data = self._particles

    if self._mesh_contour == nil then
        self._mesh_contour = {}
    end

    local points = self._mesh_contour
    local point_i = 0

    if self._mesh_data == nil then
        self._mesh_data = {}
        local mesh_data = self._mesh_data
        for particle_i = 1, self._n_particles do
            local i = _particle_i_to_data_offset(particle_i)
            local x, y =  data[i + _x_offset], data[i + _y_offset]
            table.insert(mesh_data, {
                x, y,
                0, 0, 1, 1, 1, 1
            })

            point_i = point_i + 1
            points[point_i] = x
            point_i = point_i + 1
            points[point_i] = y
        end
    else
        local mesh_data = self._mesh_data
        for particle_i = 1, self._n_particles do
            local i = _particle_i_to_data_offset(particle_i)
            local x, y =  data[i + _x_offset], data[i + _y_offset]

            local vertex = mesh_data[particle_i]
            vertex[1] = x
            vertex[2] = y

            point_i = point_i + 1
            points[point_i] = x
            point_i = point_i + 1
            points[point_i] = y
        end
    end

    if self._mesh == nil then
        self._mesh = rt.Mesh(
            self._mesh_data,
            rt.MeshDrawMode.TRIANGLES,
            nil, -- default vertex format
            rt.GraphicsBufferUsage.STREAM
        )
    else
        self._mesh:replace_data(self._mesh_data)
    end


    if self._triangulator == nil then
        self._triangulator = rt.DelaunayTriangulation()
    end

    self._triangulator:triangulate(points)
    self._mesh:set_vertex_map(self._triangulator:get_triangle_vertex_map())

    require "common.spline"
    self._mesh_draw_contour = rt.Spline(self._triangulator:get_hull():close():get_vertices()):discretize()
end

function rt.HairBody:debug_draw()
    meta.typecheck(self, rt.HairBody)

    local outer = {}
    local pairings = {}

    local data = self._particles
    for particle_i = self._head_start_i, self._head_end_i do
        local self_i = _particle_i_to_data_offset(particle_i)
        local previous_i = data[self_i + _distance_previous_data_i_offset]
        table.insert(outer, data[self_i + _y_offset])
        table.insert(outer, data[self_i + _y_offset])

        table.insert(pairings, {
            data[self_i + _x_offset],
            data[self_i + _y_offset],
            data[previous_i + _x_offset],
            data[previous_i + _y_offset]
        })
    end

    for particle_i = self._tail_start_i, self._tail_end_i do
        local self_i = _particle_i_to_data_offset(particle_i)
        local previous_i = data[self_i + _distance_previous_data_i_offset]

        table.insert(pairings, {
            data[self_i + _x_offset],
            data[self_i + _y_offset],
            data[previous_i + _x_offset],
            data[previous_i + _y_offset]
        })
    end


    if self._mesh_update_needed then
        self:_update_mesh()
    end

    rt.Palette.BLACK:bind()
    self._mesh:draw()

    love.graphics.setLineWidth(3)
    love.graphics.setLineJoin("bevel")

    rt.Palette.WHITE:bind()
    self._mesh_draw_contour:draw()

    love.graphics.setLineWidth(2)
    rt.Palette.TRUE_MAGENTA:bind()

    --love.graphics.line(outer)
    for line in values(pairings) do
        --love.graphics.line(line)
    end

    if self._subsegment_cache ~= nil then
        for entry in values(self._subsegment_cache) do
            local data = entry.data
            love.graphics.line(data[1], data[2], data[3], data[4])
        end
    end
end

function rt.HairBody:get_draw_contour()
    meta.typecheck(self, rt.HairBody)

    local data = self._particles
    local result = {}

    -- top ribs run from the head towards the tail, bottom ribs run back
    -- towards the head. This already gives us one continuous side of the
    -- outline, including the tail tip.
    local contour_indices = self._draw_contour_indices
    for i = 1, #contour_indices do
        local point_i = contour_indices[i]
        table.insert(result, data[point_i + _x_offset])
        table.insert(result, data[point_i + _y_offset])
    end

    local head_start_i = self._head_start_i
    local head_end_i = self._head_end_i
    local head_n = head_end_i - head_start_i + 1

    if #contour_indices == 0 then
        -- A body without a tail is just the complete head contour.
        for particle_i = head_start_i, head_end_i do
            local i = _particle_i_to_data_offset(particle_i)
            table.insert(result, data[i + _x_offset])
            table.insert(result, data[i + _y_offset])
        end
    elseif head_n > 0 then
        -- The head arc must close the tail along the side opposite its
        -- direction. Use the first spine segment as the local tail direction;
        -- it determines which half of the head ring remains exposed.
        local root_i = _particle_i_to_data_offset(1)
        local center_x = data[root_i + _x_offset]
        local center_y = data[root_i + _y_offset]

        local tail_dx, tail_dy = 0, 0
        for particle_i = self._tail_start_i, self._tail_end_i, 3 do
            local i = _particle_i_to_data_offset(particle_i)
            tail_dx = data[i + _x_offset] - center_x
            tail_dy = data[i + _y_offset] - center_y
            if math.magnitude(tail_dx, tail_dy) > math.eps then
                break
            end
        end

        local tail_length = math.magnitude(tail_dx, tail_dy)
        if tail_length > math.eps then
            tail_dx = tail_dx / tail_length
            tail_dy = tail_dy / tail_length
        else
            tail_dx, tail_dy = 1, 0
        end

        -- The stored head particles advance in increasing angular order.
        -- Walk backwards from the lower side to the upper side to select the
        -- rear semicircle, without sorting points or computing a convex hull.
        local bottom_dx, bottom_dy = math.turn_left(tail_dx, tail_dy)
        local top_dx, top_dy = math.turn_right(tail_dx, tail_dy)

        local bottom_particle_i = head_start_i
        local bottom_alignment = -math.huge
        for particle_i = head_start_i, head_end_i do
            local i = _particle_i_to_data_offset(particle_i)
            local dx = data[i + _x_offset] - center_x
            local dy = data[i + _y_offset] - center_y
            local length = math.magnitude(dx, dy)
            if length > math.eps then
                local alignment = (dx * bottom_dx + dy * bottom_dy) / length
                if alignment > bottom_alignment then
                    bottom_alignment = alignment
                    bottom_particle_i = particle_i
                end
            end
        end

        local top_particle_i = bottom_particle_i
        local top_alignment = -math.huge
        for particle_i = head_start_i, head_end_i do
            if particle_i ~= bottom_particle_i then
                local i = _particle_i_to_data_offset(particle_i)
                local dx = data[i + _x_offset] - center_x
                local dy = data[i + _y_offset] - center_y
                local length = math.magnitude(dx, dy)
                if length > math.eps then
                    local alignment = (dx * top_dx + dy * top_dy) / length
                    if alignment > top_alignment then
                        top_alignment = alignment
                        top_particle_i = particle_i
                    end
                end
            end
        end

        local particle_i = bottom_particle_i
        local n_sampled = 0
        while true do
            local i = _particle_i_to_data_offset(particle_i)
            table.insert(result, data[i + _x_offset])
            table.insert(result, data[i + _y_offset])

            if particle_i == top_particle_i or n_sampled >= head_n - 1 then
                break
            end

            particle_i = particle_i - 1
            if particle_i < head_start_i then
                particle_i = head_end_i
            end
            n_sampled = n_sampled + 1
        end
    end

    -- rt.Spline detects a closed contour from an explicit repeated endpoint.
    if #result >= 2 then
        table.insert(result, result[1])
        table.insert(result, result[2])
    end

    return rt.Polyline(result)
end
