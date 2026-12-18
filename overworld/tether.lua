require "common.soft_body"
require "common.path"

rt.settings.overworld.tether = {
    segment_length = 4,
    min_n_nodes = 3,
    max_n_nodes = 1024,
    length_overshoot = 1.1, -- fraction
    line_width = 3,

    n_sub_steps = 2,
    distance_n_constraint_iterations = 2,
    bending_n_constraint_iterations = 1,
    enforce_distance = true,
    enforce_bending = true,
    distance_compliance = 1e7,
    bending_compliance = 1e7,
    damping = 1 - 0.3,
    gravity = 9000
}

--- @class ow.Tether
ow.Tether = meta.class("Tether")

--- @brief
function ow.Tether:instantiate()
    self._particle_data = {}
    self._n_particles = 0
    self._is_tethered = false
    self._path = nil -- rt.Path
    self._path_needs_update = false
    self._reverse_iteration = true

    self._from_x, self._from_y = 0, 0
    self._to_x, self._to_y = 0, 0
    self._rest_length = 0
end

-- keep the packed record layout aligned with rt.SoftBody's particle data.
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
local _circle_lambda_offset = 12
local _bending_previous_data_i_offset = 13
local _bending_next_data_i_offset = 14
local _bending_rest_angle_cos_offset = 15
local _bending_rest_angle_sin_offset = 16
local _bending_lambda_offset = 17
local _mesh_vertex_index_offset = 18
local _non_rotation_rest_x_offset = 19
local _non_rotation_rest_y_offset = 20
local _non_rotation_weight_offset = 21
local _non_rotation_lambda_x_offset = 22
local _non_rotation_lambda_y_offset = 23
local _particle_data_stride = _non_rotation_lambda_y_offset + 1

local _particle_i_to_data_offset = function(particle_i)
    return (particle_i - 1) * _particle_data_stride + 1 -- 1-based
end

local function _get_rest_angle(ax, ay, bx, by, cx, cy)
    local ux, uy = bx - ax, by - ay
    local vx, vy = cx - bx, cy - by
    local length_product = math.sqrt((ux * ux + uy * uy) * (vx * vx + vy * vy))

    if length_product < math.eps^2 then
        return 1, 0
    end

    local inverse_length_product = 1 / length_product
    return
    (ux * vx + uy * vy) * inverse_length_product,
    (ux * vy - uy * vx) * inverse_length_product
end

local function _append_position(points, x, y)
    table.insert(points, x)
    table.insert(points, y)
end

-- resample an open polyline by arc length without constructing a spline.
local function _resample_polyline(points, n_points, t, cumulative_lengths, total_length)
    if n_points < 2 or total_length < math.eps then
        return nil, nil
    end

    local target_length = math.clamp(t, 0, 1) * total_length
    local segment_i = 1
    while segment_i < n_points - 1
        and cumulative_lengths[segment_i + 1] < target_length do
        segment_i = segment_i + 1
    end

    local segment_start = cumulative_lengths[segment_i]
    local segment_length = cumulative_lengths[segment_i + 1] - segment_start
    local segment_t = 0
    if segment_length > math.eps then
        segment_t = math.clamp((target_length - segment_start) / segment_length, 0, 1)
    end

    local ax = points[2 * segment_i - 1]
    local ay = points[2 * segment_i]
    local bx = points[2 * (segment_i + 1) - 1]
    local by = points[2 * (segment_i + 1)]
    return math.mix2(ax, ay, bx, by, segment_t)
end

--- @brief
function ow.Tether:tether(attachment_x, attachment_y, target_x, target_y)
    meta.typecheck(
        attachment_x, mt.Number,
        attachment_y, mt.Number,
        target_x, mt.Number,
        target_y, mt.Number
    )

    local settings = rt.settings.overworld.tether
    local endpoint_distance = math.distance(attachment_x, attachment_y, target_x, target_y)
    local length_overshoot = math.max(settings.length_overshoot or 1, 0)
    local target_length = math.max(endpoint_distance * length_overshoot, math.eps)
    local segment_length = math.max(settings.segment_length or 1, math.eps)

    local min_n_nodes = math.max(settings.min_n_nodes or 2, 2)
    local max_n_nodes = math.max(settings.max_n_nodes or min_n_nodes, min_n_nodes)
    local n_segments = math.max(1, math.ceil(target_length / segment_length))
    local new_n_particles = math.clamp(n_segments + 1, min_n_nodes, max_n_nodes)

    self._from_x, self._from_y = attachment_x, attachment_y
    self._to_x, self._to_y = target_x, target_y
    self._is_tethered = true

    local data = self._particle_data
    local old_n_particles = self._n_particles

    if old_n_particles ~= new_n_particles then
        -- sample the current rope shape when changing resolution.
        local old_points = {}
        for particle_i = 1, old_n_particles do
            local i = _particle_i_to_data_offset(particle_i)
            _append_position(
                old_points,
                data[i + _x_offset],
                data[i + _y_offset]
            )
        end

        local cumulative_lengths = nil
        local old_total_length = 0
        if old_n_particles >= 2 then
            cumulative_lengths = { [1] = 0 }
            for particle_i = 1, old_n_particles - 1 do
                local ax = old_points[2 * particle_i - 1]
                local ay = old_points[2 * particle_i]
                local bx = old_points[2 * (particle_i + 1) - 1]
                local by = old_points[2 * (particle_i + 1)]
                local dx, dy = bx - ax, by - ay
                old_total_length = old_total_length + math.sqrt(dx * dx + dy * dy)
                cumulative_lengths[particle_i + 1] = old_total_length
            end
        end

        table.clear(data)
        self._n_particles = new_n_particles
        self._rest_length = target_length

        local rest_segment_length = target_length / (new_n_particles - 1)
        local radius = 0.5 * rest_segment_length

        for particle_i = 1, new_n_particles do
            local i = _particle_i_to_data_offset(particle_i)
            local t = (particle_i - 1) / (new_n_particles - 1)

            local x, y
            if cumulative_lengths ~= nil and old_total_length > math.eps then
                x, y = _resample_polyline(
                    old_points,
                    old_n_particles,
                    t,
                    cumulative_lengths,
                    old_total_length
                )
            end

            if x == nil or y == nil then
                x, y = math.mix2(
                    attachment_x, attachment_y,
                    target_x, target_y,
                    t
                )
            end

            if particle_i == 1 then
                x, y = attachment_x, attachment_y
            elseif particle_i == new_n_particles then
                x, y = target_x, target_y
            end

            local is_pinned = particle_i == 1 or particle_i == new_n_particles
            local mass = is_pinned and 0 or 1

            data[i + _x_offset] = x
            data[i + _y_offset] = y
            data[i + _previous_x_offset] = x
            data[i + _previous_y_offset] = y
            data[i + _velocity_x_offset] = 0
            data[i + _velocity_y_offset] = 0
            data[i + _radius_offset] = radius
            data[i + _mass_offset] = mass
            data[i + _inverse_mass_offset] = mass

            data[i + _distance_previous_data_i_offset] =
            (particle_i > 1) and _particle_i_to_data_offset(particle_i - 1) or 0
            data[i + _distance_target_offset] =
            (particle_i > 1) and rest_segment_length or 0
            data[i + _distance_lambda_offset] = 0
            data[i + _circle_lambda_offset] = 0

            data[i + _bending_previous_data_i_offset] =
            (particle_i > 1) and _particle_i_to_data_offset(particle_i - 1) or 0
            data[i + _bending_next_data_i_offset] =
            (particle_i < new_n_particles) and _particle_i_to_data_offset(particle_i + 1) or 0
            data[i + _bending_rest_angle_cos_offset] = 1
            data[i + _bending_rest_angle_sin_offset] = 0
            data[i + _bending_lambda_offset] = 0

            data[i + _mesh_vertex_index_offset] = particle_i
            data[i + _non_rotation_rest_x_offset] = 0
            data[i + _non_rotation_rest_y_offset] = 0
            data[i + _non_rotation_weight_offset] = 0
            data[i + _non_rotation_lambda_x_offset] = 0
            data[i + _non_rotation_lambda_y_offset] = 0
        end

        -- cache each interior particle's rest angle for the bending constraint.
        for particle_i = 2, new_n_particles - 1 do
            local previous_i = _particle_i_to_data_offset(particle_i - 1)
            local current_i = _particle_i_to_data_offset(particle_i)
            local next_i = _particle_i_to_data_offset(particle_i + 1)

            local cos_rest, sin_rest = _get_rest_angle(
                data[previous_i + _x_offset], data[previous_i + _y_offset],
                data[current_i + _x_offset], data[current_i + _y_offset],
                data[next_i + _x_offset], data[next_i + _y_offset]
            )

            data[current_i + _bending_rest_angle_cos_offset] = cos_rest
            data[current_i + _bending_rest_angle_sin_offset] = sin_rest
        end
    else
        -- keep both anchors synchronized even when the particle count is unchanged.
        local first_i = _particle_i_to_data_offset(1)
        local last_i = _particle_i_to_data_offset(self._n_particles)

        data[first_i + _x_offset] = attachment_x
        data[first_i + _y_offset] = attachment_y
        data[first_i + _previous_x_offset] = attachment_x
        data[first_i + _previous_y_offset] = attachment_y
        data[first_i + _velocity_x_offset] = 0
        data[first_i + _velocity_y_offset] = 0

        data[last_i + _x_offset] = target_x
        data[last_i + _y_offset] = target_y
        data[last_i + _previous_x_offset] = target_x
        data[last_i + _previous_y_offset] = target_y
        data[last_i + _velocity_x_offset] = 0
        data[last_i + _velocity_y_offset] = 0
    end

    self._path_needs_update = true
    return self
end

--- @brief
function ow.Tether:untether()
    self._is_tethered = false
    return self
end

--- @brief
function ow.Tether:update(delta)
    meta.typecheck(self, ow.Tether, delta, mt.Number)
    if self._is_tethered == false or self._n_particles <= 0 or delta <= 0 then
        return self
    end

    local tether_settings = rt.settings.overworld.tether
    local softbody_defaults = rt.settings.soft_body.default

    local get_setting = function(name)
        local override = tether_settings[name]
        if override ~= nil then
            return override
        end
        return softbody_defaults[name]
    end

    local n_sub_steps = math.clamp(math.floor(get_setting("n_sub_steps") or 1), 1, 8)
    local sub_delta = delta / n_sub_steps
    local sub_delta_squared = sub_delta * sub_delta

    local distance_compliance = get_setting("distance_compliance") or 0
    local bending_compliance = get_setting("bending_compliance") or 0
    local distance_alpha = distance_compliance / sub_delta_squared
    local bending_alpha = bending_compliance / sub_delta_squared

    local default_n_constraint_iterations =
    tether_settings.n_constraint_iterations or softbody_defaults.n_constraint_iterations
    local distance_n_constraint_iterations = math.clamp(math.floor(
        tether_settings.distance_n_constraint_iterations
            or softbody_defaults.distance_n_constraint_iterations
            or default_n_constraint_iterations
            or 1
    ), 1, 8)
    local bending_n_constraint_iterations = math.clamp(math.floor(
        tether_settings.bending_n_constraint_iterations
            or softbody_defaults.bending_n_constraint_iterations
            or default_n_constraint_iterations
            or 1
    ), 1, 8)

    local damping = get_setting("damping") or 1
    local gravity_x, gravity_y = 0, get_setting("gravity") or 0
    local enforce_distance = get_setting("enforce_distance") ~= false
    local enforce_bending = get_setting("enforce_bending") == true

    local data = self._particle_data
    local n_particles = self._n_particles

    local pre_solve = rt.SoftBody._pre_solve
    local post_solve = rt.SoftBody._post_solve
    local enforce_exact_distance = rt.SoftBody._enforce_exact_distance
    local enforce_bending_constraint = rt.SoftBody._enforce_bending

    for _ = 1, n_sub_steps do
        -- predict particle positions and reset per-substep constraint lambdas.
        for particle_i = 1, n_particles do
            local i = _particle_i_to_data_offset(particle_i)
            local new_x, new_y, new_vx, new_vy, previous_x, previous_y = pre_solve(
                data[i + _x_offset],
                data[i + _y_offset],
                data[i + _velocity_x_offset],
                data[i + _velocity_y_offset],
                data[i + _inverse_mass_offset],
                gravity_x,
                gravity_y,
                sub_delta
            )

            data[i + _x_offset] = new_x
            data[i + _y_offset] = new_y
            data[i + _velocity_x_offset] = new_vx
            data[i + _velocity_y_offset] = new_vy
            data[i + _previous_x_offset] = previous_x
            data[i + _previous_y_offset] = previous_y
            data[i + _distance_lambda_offset] = 0
            data[i + _bending_lambda_offset] = 0
        end

        self._reverse_iteration = not self._reverse_iteration
        local start_i, end_i, i_step
        if self._reverse_iteration then
            start_i, end_i, i_step = n_particles, 1, -1
        else
            start_i, end_i, i_step = 1, n_particles, 1
        end

        -- solve bending before distance constraints, as in rt.SoftBody:update.
        if enforce_bending then
            local first_center_i, last_center_i
            if self._reverse_iteration then
                first_center_i, last_center_i = n_particles - 1, 2
            else
                first_center_i, last_center_i = 2, n_particles - 1
            end

            for _ = 1, bending_n_constraint_iterations do
                for particle_i = first_center_i, last_center_i, i_step do
                    local bi = _particle_i_to_data_offset(particle_i)
                    local ai = data[bi + _bending_previous_data_i_offset]
                    local ci = data[bi + _bending_next_data_i_offset]

                    if ai ~= 0 and ci ~= 0 then
                        local ax, ay = data[ai + _x_offset], data[ai + _y_offset]
                        local bx, by = data[bi + _x_offset], data[bi + _y_offset]
                        local cx, cy = data[ci + _x_offset], data[ci + _y_offset]

                        local correction_ax, correction_ay,
                        correction_bx, correction_by,
                        correction_cx, correction_cy,
                        lambda_new = enforce_bending_constraint(
                            ax, ay,
                            bx, by,
                            cx, cy,
                            data[ai + _inverse_mass_offset],
                            data[bi + _inverse_mass_offset],
                            data[ci + _inverse_mass_offset],
                            data[bi + _bending_rest_angle_cos_offset],
                            data[bi + _bending_rest_angle_sin_offset],
                            bending_alpha,
                            data[bi + _bending_lambda_offset]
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
        end

        if enforce_distance then
            for _ = 1, distance_n_constraint_iterations do
                for particle_i = start_i, end_i, i_step do
                    local ai = _particle_i_to_data_offset(particle_i)
                    local bi = data[ai + _distance_previous_data_i_offset]

                    if bi ~= 0 then
                        local ax, ay = data[ai + _x_offset], data[ai + _y_offset]
                        local bx, by = data[bi + _x_offset], data[bi + _y_offset]

                        local correction_ax, correction_ay,
                        correction_bx, correction_by,
                        lambda_new = enforce_exact_distance(
                            ax, ay,
                            bx, by,
                            data[ai + _inverse_mass_offset],
                            data[bi + _inverse_mass_offset],
                            data[ai + _distance_target_offset],
                            distance_alpha,
                            data[ai + _distance_lambda_offset]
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

        -- reconstruct velocities after the constraint corrections.
        for particle_i = 1, n_particles do
            local i = _particle_i_to_data_offset(particle_i)
            local velocity_x, velocity_y = post_solve(
                data[i + _x_offset],
                data[i + _y_offset],
                data[i + _previous_x_offset],
                data[i + _previous_y_offset],
                damping,
                sub_delta
            )

            data[i + _velocity_x_offset] = velocity_x
            data[i + _velocity_y_offset] = velocity_y
        end
    end

    self._path_needs_update = true
    return self
end

--- @brief
function ow.Tether:draw()
    if self._is_tethered == false or self._n_particles <= 0 then return end

    love.graphics.push()

    local r, g, b, a = love.graphics.getColor()
    local points = self:as_path():get_points()
    local first_i, last_i = _particle_i_to_data_offset(1), _particle_i_to_data_offset(self._n_particles)

    love.graphics.setLineJoin("bevel")
    love.graphics.setLineStyle("smooth")

    local line_width = rt.settings.overworld.tether.line_width
    love.graphics.setLineWidth(line_width + 1.5)
    rt.Palette.BLACK:bind()
    love.graphics.line(points)

    love.graphics.circle("fill",
        self._particle_data[first_i + _x_offset],
        self._particle_data[first_i + _y_offset],
        line_width + 1.5
    )

    love.graphics.circle("fill",
        self._particle_data[last_i + _x_offset],
        self._particle_data[last_i + _y_offset],
        line_width + 1.5
    )

    love.graphics.setLineWidth(line_width)
    love.graphics.setColor(r, g, b, a)
    love.graphics.line(points)

    love.graphics.circle("fill",
        self._particle_data[first_i + _x_offset],
        self._particle_data[first_i + _y_offset],
        line_width
    )

    love.graphics.circle("fill",
        self._particle_data[last_i + _x_offset],
        self._particle_data[last_i + _y_offset],
        line_width
    )

    love.graphics.pop()
end

--- @brief
function ow.Tether:draw_bloom()
    if self._is_tethered == false or self._n_particles <= 0 then return end

    love.graphics.push()

    local r, g, b, a = love.graphics.getColor()
    local points = self:as_path():get_points()
    local first_i, last_i = _particle_i_to_data_offset(1), _particle_i_to_data_offset(self._n_particles)

    love.graphics.setLineJoin("none")
    love.graphics.setLineStyle("rough")

    local line_width = 1 -- rt.settings.overworld.tether.line_width / 2

    love.graphics.setLineWidth(line_width)
    love.graphics.setColor(r, g, b, a)
    love.graphics.line(points)

    for particle_i = 1, self._n_particles do
        local i = _particle_i_to_data_offset(particle_i)
        love.graphics.circle("fill",
            self._particle_data[i + _x_offset],
            self._particle_data[i + _y_offset],
            0.5 * line_width
        )
    end

    love.graphics.circle("fill",
        self._particle_data[first_i + _x_offset],
        self._particle_data[first_i + _y_offset],
        line_width
    )

    love.graphics.circle("fill",
        self._particle_data[last_i + _x_offset],
        self._particle_data[last_i + _y_offset],
        line_width
    )

    love.graphics.pop()
end

--- @brief
function ow.Tether:as_path()
    if self._path == nil then
        self._path = rt.Path(
            self._from_x, self._from_y,
            self._to_x, self._to_y
        )
        self._path_needs_update = true
    end

    if self._path_needs_update then
        local points = {}
        for particle_i = 1, self._n_particles do
            local i = _particle_i_to_data_offset(particle_i)
            _append_position(
                points,
                self._particle_data[i + _x_offset],
                self._particle_data[i + _y_offset]
            )
        end

        if #points == 0 then
            _append_position(points, self._from_x, self._from_y)
            _append_position(points, self._to_x, self._to_y)
        end

        self._path:create_from(points)
        self._path_needs_update = false
    end

    return self._path
end

--- @brief
function ow.Tether:get_is_tethered()
    return self._is_tethered
end
