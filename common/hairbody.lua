require "common.interpolation_functions"

rt.settings.hairbody = {
    default = {
        damping = 0.95,
        n_sub_steps = 4,
        n_constraint_iterations = 4,

        distance_compliance = 0,
        enforce_distance = true,

        orthogonal_compliance = 0,
        enforce_orthogonal = true,

        bending_compliance = 0,
        enforce_bending = true,

        contour_collision_compliance = 1e-7,
        enforce_contour_collision = false,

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

local _angle_previous_data_i_offset = 12
local _orthogonal_ai_offset = 13
local _orthogonal_bi_offset = 14
local _orthogonal_lambda_offset = 15

local _bending_previous_data_i_offset = 16
-- bending target is always straight line
local _bending_next_data_i_offset = 17
local _bending_lambda_offset = 18

local _noop_index = 0
local _stride = _bending_lambda_offset + 1
local _particle_i_to_data_offset = function(particle_i)
    if particle_i == _noop_index then return _noop_index end
    return (particle_i - 1) * _stride + 1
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
    if tail_n_particles == nil then tail_n_particles = 24 end

    meta.typecheck(
        x, mt.Number, y, mt.Number,
        tail_length, mt.Number, tail_n_particles, mt.Number,
        head_radius, mt.Number, head_n_particles, mt.Number
    )

    self._particles = {}
    self._collision_contours = {}

    self._gravity_x, self._gravity_y = 0, 0
    self._anchor_x, self._anchor_y = x, y
    self._anchor_lambda_x, self._anchor_lambda_y = 0, 0
    self._contraction = 0

    self._reverse_iteration = true
    self._n_particles = head_n_particles + 1 + 3 * tail_n_particles

    local particle_i = 0
    local data = self._particles

    local add = function(
        px, py,
        distance_previous_i,
        angle_previous_ai, angle_previous_bi,
        bending_previous_i, bending_next_i,
        radius, mass
    )
        meta.typecheck(px, mt.Number, py, mt.Number,
            distance_previous_i, mt.Number,
            angle_previous_ai, mt.Number, angle_previous_bi, mt.Number,
            bending_previous_i, mt.Number, bending_next_i, mt.Number,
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

        local angle_direction_data_ai = _particle_i_to_data_offset(angle_previous_ai)
        local angle_direction_data_bi = _particle_i_to_data_offset(angle_previous_ai)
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

        data[base + _orthogonal_bi_offset] = angle_direction_data_ai
        data[base + _orthogonal_ai_offset] = angle_direction_data_bi
        data[base + _orthogonal_lambda_offset] = 0

        data[base + _bending_previous_data_i_offset] = bending_previous_data_i
        data[base + _bending_next_data_i_offset] = bending_next_data_i
        data[base + _bending_lambda_offset] = 0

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
        _noop_index, _noop_index, -- angle
        _noop_index, _noop_index, -- bending
        1,
        1
    )

    self._head_start_i = particle_i + 1

    local outer_head_indices = {}
    for j = 1, head_n_particles do
        local angle = (j - 1) / head_n_particles * math.tau

        local px = cx + math.cos(angle) * head_radius
        local py = cy + math.sin(angle) * head_radius
        local outer_head_i = add(
            px, py,
            head_i, -- distance,
            _noop_index, _noop_index, -- angle,
            _noop_index, _noop_index, -- bending set later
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

    local get_angle_indices = function(is, ai, bi)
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
        return (1 - t) * head_radius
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
            _noop_index, _noop_index, -- angle set later
            _noop_index, _noop_index, -- bending set later
            tail_particle_r,
            mass
        )

        -- top rib
        local top_i = add(
            mid_x + tail_tdx * height,
            mid_y + tail_tdy * height,
            mid_i, -- distance
            _noop_index, _noop_index, -- angle
            _noop_index, _noop_index, -- bending
            tail_particle_r,
            mass
        )

        -- bottom rib
        local bottom_i = add(
            mid_x + tail_bdx * height,
            mid_y + tail_bdy * height,
            mid_i, -- distance
            _noop_index, _noop_index, -- angle
            _noop_index, _noop_index, -- bending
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
        data[current + _orthogonal_ai_offset] = _noop_index
        data[current + _orthogonal_bi_offset] = _noop_index
    end

    -- ribs orthogonal to last two spine vertices
    do
        local spine_i = 1
        for j = 1, #top_indices, 1 do
            local particle_i = top_indices[j]
            local ai, bi = get_angle_indices(spine_indices, spine_i, spine_i - 1)
            local i = _particle_i_to_data_offset(particle_i)
            data[i + _orthogonal_ai_offset] = ai
            data[i + _orthogonal_bi_offset] = bi
            spine_i = spine_i + 1
        end

        spine_i = 1
        for j = 1, #bottom_indices, 1 do
            local particle_i = bottom_indices[j]
            local ai, bi = get_angle_indices(spine_indices, spine_i, spine_i - 1)
            local i = _particle_i_to_data_offset(particle_i)
            data[i + _orthogonal_ai_offset] = bi -- sic, invert so the rib points downwards
            data[i + _orthogonal_bi_offset] = ai
            spine_i = spine_i + 1
        end
    end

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
    end

    self._tail_end_i = particle_i
end

function rt.HairBody:set_collision_contours(contours)
    -- TODO
end

function rt.HairBody:get_collision_contours()
    -- TODO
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
    -- TODO
end


do -- update
    local _enforce_distance = rt.SoftBody._enforce_exact_distance
    local _enforce_bending = rt.SoftBody._enforce_bending
    local _enforce_orthogonal = rt.SoftBody._enforce_orthogonal
    local _enforce_polygon_collision = rt.SoftBody._enforce_polygon_collision
    local _pre_solve = rt.SoftBody._pre_solve
    local _post_solve = rt.SoftBody._post_solve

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

        local enforce_distance = get_setting("enforce_distance")
        local enforce_contour_collision = get_setting("enforce_contour_collision")
        local enforce_bending = get_setting("enforce_bending")
        local enforce_anchor = get_setting("enforce_anchor")
        local enforce_orthogonal = get_setting("enforce_orthogonal")

        local data = self._particles
        local n_particles = self._n_particles
        local collision_contours = self._collision_contours
        local n_collision_contours = #collision_contours

        local anchor_x, anchor_y = self._anchor_x, self._anchor_y
        enforce_anchor = enforce_anchor and anchor_x ~= nil and anchor_y ~= nil

        local gravity_x, gravity_y = self._gravity_x / damping, self._gravity_y / damping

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

                                local correction_ax, correction_ay, lambda_new = _enforce_distance(
                                    ax, ay, bx, by,
                                    inverse_mass_a, inverse_mass_b,
                                    data[ai + _distance_target_offset] * contraction,
                                    distance_alpha,
                                    lambda_before
                                )

                                local correction_bx, correction_by = _enforce_distance(
                                    bx, by, ax, ay,
                                    inverse_mass_b, inverse_mass_a,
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
                        local bi = data[ai + _orthogonal_ai_offset]
                        local ci = data[ai + _orthogonal_bi_offset]
                        if bi ~= _noop_index and ci ~= _noop_index then
                            local bx, by = data[bi + _x_offset], data[bi + _y_offset]
                            local cx, cy = data[ci + _x_offset], data[ci + _y_offset]
                            local ax, ay = data[bi + _x_offset], data[bi + _y_offset]

                            local inverse_mass_self = data[ai + _inverse_mass_offset]
                            local inverse_mass_a = data[bi + _inverse_mass_offset]
                            local inverse_mass_b = data[ci + _inverse_mass_offset]

                            local lambda_before = data[ai + _orthogonal_lambda_offset]

                            local correction_ax, correction_ay,
                            correction_bx, correction_by,
                            correction_cx, correction_cy,
                            lambda_new = _enforce_orthogonal(
                                data[bi + _x_offset], data[bi + _y_offset],
                                data[ci + _x_offset], data[ci + _y_offset],
                                data[ci + _x_offset], data[ci + _y_offset],
                                data[bi + _inverse_mass_offset],
                                data[ci + _inverse_mass_offset],
                                data[ci + _inverse_mass_offset],
                                orthogonal_alpha,
                                lambda_before
                            )

                            data[bi + _x_offset] = data[bi + _x_offset] + correction_ax
                            data[bi + _y_offset] = data[bi + _y_offset] + correction_ay
                            data[ci + _x_offset] = data[ci + _x_offset] + correction_bx
                            data[ci + _y_offset] = data[ci + _y_offset] + correction_by
                            data[ci + _x_offset] = data[ci + _x_offset] + correction_cx
                            data[ci + _y_offset] = data[ci + _y_offset] + correction_cy

                            data[ci + _orthogonal_lambda_offset] = lambda_new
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
                            local cx, cy = data[bi + _x_offset], data[bi + _y_offset]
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

                if enforce_anchor then
                    local i = _particle_i_to_data_offset(1)
                    data[i + _x_offset] = self._anchor_x
                    data[i + _y_offset] = self._anchor_y
                end
            end -- n_constraint_iterations

            for particle_i = 1, n_particles do
                local i = _particle_i_to_data_offset(particle_i)
                local velocity_x, velocity_y = _post_solve(
                    data[i + _x_offset],
                    data[i + _y_offset],
                    data[i + _previous_x_offset],
                    data[i + _previous_y_offset],
                    sub_delta
                )
                data[i + _velocity_x_offset] = velocity_x
                data[i + _velocity_y_offset] = velocity_y
            end
        end -- n_sub_steps

        self._reverse_iteration = reverse_iteration
        return self
    end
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

    love.graphics.setLineWidth(2)
    rt.Palette.TRUE_MAGENTA:bind()

    love.graphics.line(outer)
    for line in values(pairings) do
        love.graphics.line(line)
    end
end

function rt.HairBody:get_draw_contour()
    meta.typecheck(self, rt.HairBody)

    local dbg = {}
    for particle_i = 1, self._n_particles do
        local i = _particle_i_to_data_offset(particle_i)
        table.insert(dbg, self._particles[i + _x_offset])
        table.insert(dbg, self._particles[i + _y_offset])
    end

    return rt.Polyline(dbg)
end