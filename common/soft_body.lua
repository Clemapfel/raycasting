require "common.polyline"
require "common.spline"

rt.settings.soft_body = {
    default = {
        damping = 0.95,
        n_sub_steps = 4,
        n_constraint_iterations = 4,

        distance_compliance = 1e-7,
        enforce_distance = true,
        distance_n_constraint_iterations = nil,

        bending_compliance = 1e-7,
        enforce_bending = false,
        bending_n_constraint_iterations = nil,

        collision_compliance = 0,
        enforce_collision = true,
        collision_n_constraint_iterations = nil,
        collision_cancel_tread = true,

        non_rotation_compliance = 0,
        enforce_non_rotation = true,
        non_rotation_n_constraint_iterations = nil,

        volume_compliance = 1e-7,
        enforce_volume = true,
        volume_n_constraint_iterations = nil
    }
}

--- @class rt.SoftBody
rt.SoftBody = meta.class("SoftBody")

local ConfigSchema = meta.schema {
    damping = mt.Optional(mt.Number),
    n_sub_steps = mt.Optional(mt.Integer),
    n_constraint_iterations = mt.Optional(mt.Integer),

    distance_compliance = mt.Optional(mt.Number),
    distance_n_constraint_iterations = mt.Optional(mt.Integer),
    enforce_distance = mt.Optional(mt.Boolean),

    bending_compliance = mt.Optional(mt.Number),
    bending_n_constraint_iterations = mt.Optional(mt.Integer),
    enforce_bending = mt.Optional(mt.Boolean),

    collision_compliance = mt.Optional(mt.Number),
    collision_n_constraint_iterations = mt.Optional(mt.Integer),
    enforce_collision = mt.Optional(mt.Boolean),
    collision_cancel_tread = mt.Optional(mt.Boolean),

    non_rotation_compliance = mt.Optional(mt.Number),
    non_rotation_n_constraint_iterations = mt.Optional(mt.Integer),
    enforce_non_rotation = mt.Optional(mt.Boolean),

    volume_compliance = mt.Optional(mt.Number),
    volume_n_constraint_iterations = mt.Optional(mt.Integer),
    enforce_volume = mt.Optional(mt.Boolean)
}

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
local _collision_side_x_offset = 24 -- normal of the wall face the particle is bound to, see collision
local _collision_side_y_offset = 25
local _particle_data_stride = _collision_side_y_offset + 1

local _noop_index = 0
local _particle_i_to_data_offset = function(particle_i)
    if particle_i == _noop_index then return _noop_index end
    return (particle_i - 1) * _particle_data_stride + 1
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

function rt.SoftBody:instantiate(contour)
    meta.typecheck(contour, rt.Polyline)

    local positions, rest_distance = contour:compute_constraints()
    local n = #positions / 2 -- closing duplicate already excluded

    -- sim params
    self._override = {}
    self._gravity_x = 0
    self._gravity_y = 0
    self._contraction = 1

    self._stretch = nil

    self._reverse_iteration = true

    self._query = nil -- ow.VisibilityQuery
    self._use_collision = true

    self._collision_segments = {} -- Table<Number>
    self._collision_lambdas = {}
    self._collision_scratch = {}

    self._volume_lambda = 0
    self._volume_gradient = table.new(2 * n, 0)

    -- data
    self._particles = {}
    self._n_particles = n

    local mass_easing = function(t)
        return 1
    end

    local data = self._particles

    local radius
    do
        local mean_distance = 0
        for i = 1, n do mean_distance = mean_distance + rest_distance[i] end
        radius = 0.5 * mean_distance / n
    end

    for particle_i = 1, n do
        local base = _particle_i_to_data_offset(particle_i)

        local previous_i = math.wrap(particle_i - 1, n)
        local next_i = math.wrap(particle_i + 1, n)

        local x = positions[2 * particle_i - 1]
        local y = positions[2 * particle_i]

        local mass = mass_easing((particle_i - 1) / n)

        data[base + _x_offset] = x
        data[base + _y_offset] = y
        data[base + _previous_x_offset] = x
        data[base + _previous_y_offset] = y
        data[base + _velocity_x_offset] = 0
        data[base + _velocity_y_offset] = 0
        data[base + _radius_offset] = radius
        data[base + _mass_offset] = mass
        data[base + _inverse_mass_offset] = (mass > 0) and (1 / mass) or 0

        data[base + _distance_previous_data_i_offset] = _particle_i_to_data_offset(previous_i)
        data[base + _distance_target_offset] = rest_distance[previous_i]
        data[base + _distance_lambda_offset] = 0
        data[base + _circle_lambda_offset] = 0

        data[base + _bending_previous_data_i_offset] = _particle_i_to_data_offset(previous_i)
        data[base + _bending_next_data_i_offset] = _particle_i_to_data_offset(next_i)
        local ax = positions[2 * previous_i - 1]
        local ay = positions[2 * previous_i]
        local bx = x
        local by = y
        local cx = positions[2 * next_i - 1]
        local cy = positions[2 * next_i]
        local ux, uy = bx - ax, by - ay
        local vx, vy = cx - bx, cy - by

        local d = ux * vx + uy * vy
        local c = ux * vy - uy * vx

        local cos_rest, sin_rest
        local length_product = math.sqrt((ux * ux + uy * uy) * (vx * vx + vy * vy))
        if length_product < math.eps^2 then
            cos_rest, sin_rest = 1, 0
        else
            local inverse_length_product = 1 / length_product
            cos_rest = d * inverse_length_product
            sin_rest = c * inverse_length_product
        end

        data[base + _bending_rest_angle_cos_offset] = cos_rest
        data[base + _bending_rest_angle_sin_offset] = sin_rest
        data[base + _bending_lambda_offset] = 0

        data[base + _mesh_vertex_index_offset] = particle_i
        data[base + _collision_side_x_offset] = 0
        data[base + _collision_side_y_offset] = 0
    end

    do
        local min_x, min_y, max_x, max_y = math.huge, math.huge, -math.huge, -math.huge
        for particle_i = 1, self._n_particles do
            local i = _particle_i_to_data_offset(particle_i)
            local x, y = data[i + _x_offset], data[i + _y_offset]
            min_x = math.min(min_x, x)
            min_y = math.min(min_y, y)
            max_x = math.max(max_x, x)
            max_y = math.max(max_y, y)
        end

        self._bounds = rt.AABB(min_x, min_y, max_x - min_x, max_y - min_y)
    end

    local rest_area = 0
    local previous_x = positions[2 * n - 1]
    local previous_y = positions[2 * n]
    for particle_i = 1, n do
        local x = positions[2 * particle_i - 1]
        local y = positions[2 * particle_i]
        rest_area = rest_area + 0.5 * (previous_x * y - previous_y * x)
        previous_x, previous_y = x, y
    end
    self._rest_area = rest_area

    self._rest_contour = contour:clone()

    local total_mass = 0
    local center_x, center_y = 0, 0
    for particle_i = 1, n do
        local i = _particle_i_to_data_offset(particle_i)
        local mass = data[i + _mass_offset]
        total_mass = total_mass + mass
        center_x = center_x + mass * data[i + _x_offset]
        center_y = center_y + mass * data[i + _y_offset]
    end

    if total_mass > math.eps then
        center_x = center_x / total_mass
        center_y = center_y / total_mass
    else
        center_x = self._bounds.x + 0.5 * self._bounds.width
        center_y = self._bounds.y + 0.5 * self._bounds.height
    end

    self._rest_center_of_mass_x = center_x
    self._rest_center_of_mass_y = center_y
    self._anchor_x = center_x
    self._anchor_y = center_y

    self._mesh = nil -- rt.Mesh
    self._mesh_data = nil -- rt.Table<Vertex>
    self._mesh_contour = nil -- rt.Polyline
    self._mesh_draw_contour = nil -- rt.Polyline

    self:_update_mesh()
    self._mesh_update_needed = false
end

--- @brief
function rt.SoftBody:draw_base()
    if self._mesh_update_needed then
        self:_update_mesh()
        self._mesh_update_needed = false
    end

    love.graphics.push()
    self._mesh:draw()

    --[[
    local data = self._collision_segments
    for i = 1, #data, _segment_stride do
        love.graphics.line(
            data[i + _segment_ax_offset],
            data[i + _segment_ay_offset],
            data[i + _segment_bx_offset],
            data[i + _segment_by_offset]
        )
    end
    ]]

    love.graphics.pop()
end

--- @brief
function rt.SoftBody:draw_outline()
    if self._mesh_update_needed then
        self:_update_mesh()
        self._mesh_update_needed = false
    end

    local r = love.graphics.getLineWidth() / 2

    love.graphics.push("all")
    love.graphics.line(self._mesh_draw_contour:get_vertices())
    love.graphics.setLineJoin("none")

    love.graphics.pop()
end

--- @brief
function rt.SoftBody:draw()
    self:draw_base()
    self:draw_outline()
end

--- @brief
function rt.SoftBody:set_contour_query(query)
    meta.typecheck(query, ow.ContourQuery)
    self._query = query
end

--- @brief
function rt.SoftBody:set_gravity(dx, dy)
    meta.typecheck(self, rt.SoftBody, dx, mt.Number, dy, mt.Number)
    self._gravity_x, self._gravity_y = dx, dy
end

--- @brief
function rt.SoftBody:set_stretch(t)
    meta.typecheck(self, rt.SoftBody, t, mt.Union(mt.Nil, mt.Number))
    self._stretch = t
end

--- @brief
function rt.SoftBody:set_anchor(x, y)
    meta.typecheck(
        self, rt.SoftBody,
        x, mt.Optional(mt.Number),
        y, mt.Optional(mt.Number)
    )

    self._anchor_x = x
    self._anchor_y = y
end

--- @brief
function rt.SoftBody:set_use_collision(b)
    meta.typecheck(self, rt.SoftBody, b, mt.Boolean)
    self._use_collision = b
end

--- @brief
function rt.SoftBody:set_contraction(factor)
    meta.typecheck(self, rt.SoftBody, factor, mt.Number)
    self._contraction = math.max(factor, 0.001)
    return self
end

--- @brief
function rt.SoftBody:set_config(config)
    meta.typecheck(self, rt.SoftBody, config, mt.Table)
    ConfigSchema:validate(config)
    self._override = config
end

--- @brief
function rt.SoftBody:relax(x, y)
    meta.typecheck(
        self, rt.SoftBody,
        x, mt.Optional(mt.Number),
        y, mt.Optional(mt.Number)
    )

    local data = self._particles
    local n = self._n_particles

    local target_x = x or self._anchor_x or self._rest_center_of_mass_x
    local target_y = y or self._anchor_y or self._rest_center_of_mass_y
    local translation_x = (target_x ~= nil) and (target_x - self._rest_center_of_mass_x) or 0
    local translation_y = (target_y ~= nil) and (target_y - self._rest_center_of_mass_y) or 0

    local positions = self._rest_contour:get_vertices()

    for particle_i = 1, n do
        local base = _particle_i_to_data_offset(particle_i)
        local px = positions[2 * particle_i - 1] + translation_x
        local py = positions[2 * particle_i] + translation_y

        data[base + _x_offset] = px
        data[base + _y_offset] = py
        data[base + _previous_x_offset] = px
        data[base + _previous_y_offset] = py
        data[base + _velocity_x_offset] = 0
        data[base + _velocity_y_offset] = 0

        data[base + _distance_lambda_offset] = 0
        data[base + _circle_lambda_offset] = 0
        data[base + _bending_lambda_offset] = 0
        data[base + _collision_side_x_offset] = 0
        data[base + _collision_side_y_offset] = 0
    end

    self._volume_lambda = 0

    for i = 1, #self._collision_lambdas do
        self._collision_lambdas[i] = 0
    end

    local min_x, min_y, max_x, max_y = math.huge, math.huge, -math.huge, -math.huge
    for particle_i = 1, n do
        local base = _particle_i_to_data_offset(particle_i)
        local px, py = data[base + _x_offset], data[base + _y_offset]
        min_x = math.min(min_x, px)
        min_y = math.min(min_y, py)
        max_x = math.max(max_x, px)
        max_y = math.max(max_y, py)
    end

    self._bounds:reformat(min_x, min_y, max_x - min_x, max_y - min_y)
    self._mesh_update_needed = false

    return self
end

function rt.SoftBody:_update_mesh()
    local data = self._particles

    if self._mesh_contour == nil then
        self._mesh_contour = {}
    end

    local points = self._mesh_contour
    local point_i = 0
    local min_x, min_y = math.huge, math.huge
    local max_x, max_y = -math.huge, -math.huge

    for particle_i = 1, self._n_particles do
        local i = _particle_i_to_data_offset(particle_i)
        local x = data[i + _x_offset]
        local y = data[i + _y_offset]

        point_i = point_i + 1
        points[point_i] = x
        point_i = point_i + 1
        points[point_i] = y

        min_x = math.min(min_x, x)
        min_y = math.min(min_y, y)
        max_x = math.max(max_x, x)
        max_y = math.max(max_y, y)
    end

    local w = math.max(max_x - min_x, math.eps)
    local h = math.max(max_y - min_y, math.eps)

    if self._mesh_data == nil then
        self._mesh_data = {}
        for particle_i = 1, self._n_particles do
            local x = points[2 * particle_i - 1]
            local y = points[2 * particle_i]
            self._mesh_data[particle_i] = {
                x, y,
                (x - min_x) / w, (y - min_y) / h,
                1, 1, 1, 1
            }
        end
    else
        for particle_i = 1, self._n_particles do
            local vertex = self._mesh_data[particle_i]
            local x, y = points[2 * particle_i - 1], points[2 * particle_i]
            vertex[1] = x
            vertex[2] = y
            vertex[3] = (x - min_x) / w -- u
            vertex[4] = (y - min_y) / h -- v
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

    self._triangulator:triangulate(points, points)
    self._mesh:set_vertex_map(self._triangulator:get_triangle_vertex_map())

    local draw_points = table.deepcopy(points)
    table.insert(draw_points, draw_points[1])
    table.insert(draw_points, draw_points[2])
    self._mesh_draw_contour = rt.Polyline(draw_points)
end

do -- update
    local sqrt = math.sqrt
    local max = math.max
    local abs = math.abs
    local huge = math.huge
    local eps = math.eps
    local dot = math.dot
    local cross = math.cross
    local magnitude = math.magnitude
    local normalize = math.normalize
    local clamp = math.clamp

    local _pre_solve = function(
        position_x, position_y,
        velocity_x, velocity_y,
        inverse_mass,
        acceleration_x, acceleration_y,
        damping, delta
    )
        local previous_x, previous_y = position_x, position_y

        if inverse_mass > 0 then
            velocity_x = velocity_x * damping + acceleration_x * delta
            velocity_y = velocity_y * damping + acceleration_y * delta
            position_x = position_x + velocity_x * delta
            position_y = position_y + velocity_y * delta
        else
            velocity_x, velocity_y = 0, 0
        end

        return
        position_x, position_y,
        velocity_x, velocity_y,
        previous_x, previous_y
    end

    local _post_solve = function(
        position_x, position_y,
        previous_x, previous_y,
        delta
    )
        if delta <= 0 then
            return 0, 0
        end

        return
        (position_x - previous_x) / delta,
        (position_y - previous_y) / delta,
        position_x, position_y
    end

    local _enforce_exact_distance = function(
        position_x, position_y, neighbor_x, neighbor_y,
        inverse_mass, neighbor_inverse_mass,
        target_distance,
        alpha,
        lambda_before
    )
        local dx = position_x - neighbor_x
        local dy = position_y - neighbor_y
        local length = magnitude(dx, dy)

        if length < eps then
            return 0, 0, 0, 0, lambda_before
        end

        local denominator = inverse_mass + neighbor_inverse_mass + alpha
        if denominator < eps then
            return 0, 0, 0, 0, lambda_before
        end

        local constraint = length - target_distance
        local delta_lambda = -(constraint + alpha * lambda_before) / denominator
        local lambda_new = lambda_before + delta_lambda

        local nx = dx / length
        local ny = dy / length

        local scale = inverse_mass * delta_lambda
        local neighbor_scale = neighbor_inverse_mass * delta_lambda

        return nx * scale, ny * scale,
        -nx * neighbor_scale, -ny * neighbor_scale,
        lambda_new
    end

    local _enforce_maximum_distance = function(
        position_x, position_y, neighbor_x, neighbor_y,
        inverse_mass, neighbor_inverse_mass,
        maximum_distance,
        alpha,
        lambda_before
    )
        local dx = position_x - neighbor_x
        local dy = position_y - neighbor_y
        local length = magnitude(dx, dy)

        if length < eps then
            return 0, 0, 0, 0, lambda_before
        end

        local denominator = inverse_mass + neighbor_inverse_mass + alpha
        if denominator < eps then
            return 0, 0, 0, 0, lambda_before
        end

        local constraint = length - maximum_distance
        local delta_lambda = -(constraint + alpha * lambda_before) / denominator
        local lambda_new = math.min(lambda_before + delta_lambda, 0)
        delta_lambda = lambda_new - lambda_before

        local nx = dx / length
        local ny = dy / length

        local scale = inverse_mass * delta_lambda
        local neighbor_scale = neighbor_inverse_mass * delta_lambda

        return nx * scale, ny * scale,
        -nx * neighbor_scale, -ny * neighbor_scale,
        lambda_new
    end

    local _enforce_bending = function(
        ax, ay, bx, by, cx, cy,
        inverse_mass_a, inverse_mass_b, inverse_mass_c,
        cos_rest, sin_rest, alpha, lambda_before
    )
        local ux, uy = bx - ax, by - ay
        local vx, vy = cx - bx, cy - by
        local u_length_sq = ux * ux + uy * uy
        local v_length_sq = vx * vx + vy * vy

        if u_length_sq < eps * eps or v_length_sq < eps * eps then
            return 0, 0, 0, 0, 0, 0, lambda_before
        end

        local d = ux * vx + uy * vy
        local c = ux * vy - uy * vx

        local constraint = math.angle(
            d * cos_rest + c * sin_rest,  -- x
            c * cos_rest - d * sin_rest   -- y
        )

        local inverse_u_length_sq = 1 / u_length_sq
        local inverse_v_length_sq = 1 / v_length_sq

        local gax = -uy * inverse_u_length_sq
        local gay =  ux * inverse_u_length_sq
        local gcx = -vy * inverse_v_length_sq
        local gcy =  vx * inverse_v_length_sq
        local gbx = -gax - gcx
        local gby = -gay - gcy

        local weight_sum =
        inverse_mass_a * (gax * gax + gay * gay)
            + inverse_mass_b * (gbx * gbx + gby * gby)
            + inverse_mass_c * (gcx * gcx + gcy * gcy)

        local denominator = weight_sum + alpha
        if denominator < eps then
            return 0, 0, 0, 0, 0, 0, lambda_before
        end

        local delta_lambda = -(constraint + alpha * lambda_before) / denominator

        return
        inverse_mass_a * delta_lambda * gax,
        inverse_mass_a * delta_lambda * gay,
        inverse_mass_b * delta_lambda * gbx,
        inverse_mass_b * delta_lambda * gby,
        inverse_mass_c * delta_lambda * gcx,
        inverse_mass_c * delta_lambda * gcy,
        lambda_before + delta_lambda
    end

    local _enforce_volume = function(data, n_particles, target_area, gradient, alpha, lambda_before)
        local stride = _particle_data_stride
        local last = (n_particles - 1) * stride + 1
        local px, py = data[last + _x_offset], data[last + _y_offset]
        local x, y = data[1 + _x_offset], data[1 + _y_offset]

        local area, weight_sum = 0, 0
        for k = 1, n_particles do
            local base = (k - 1) * stride + 1
            local nbase = (k == n_particles) and 1 or base + stride
            local nx, ny = data[nbase + _x_offset], data[nbase + _y_offset]

            area = area + 0.5 * (x * ny - y * nx)
            local gx, gy = 0.5 * (ny - py), 0.5 * (px - nx)
            gradient[2 * k - 1], gradient[2 * k] = gx, gy
            weight_sum = weight_sum + data[base + _inverse_mass_offset] * (gx * gx + gy * gy)

            px, py, x, y = x, y, nx, ny
        end

        local denominator = weight_sum + alpha
        if denominator <= 0 then return lambda_before end
        local delta_lambda = -((area - target_area) + alpha * lambda_before) / denominator

        for k = 1, n_particles do
            local base = (k - 1) * stride + 1
            local s = data[base + _inverse_mass_offset] * delta_lambda
            data[base + _x_offset] = data[base + _x_offset] + s * gradient[2 * k - 1]
            data[base + _y_offset] = data[base + _y_offset] + s * gradient[2 * k]
        end
        return lambda_before + delta_lambda
    end

    local _enforce_center_of_mass = function(data, n_particles, target_x, target_y)
        if target_x == nil and target_y == nil then
            return
        end

        local total_mass = 0
        local movable_mass = 0
        local center_x, center_y = 0, 0

        for particle_i = 1, n_particles do
            local i = _particle_i_to_data_offset(particle_i)
            local mass = data[i + _mass_offset]

            total_mass = total_mass + mass
            center_x = center_x + mass * data[i + _x_offset]
            center_y = center_y + mass * data[i + _y_offset]

            if data[i + _inverse_mass_offset] > 0 then
                movable_mass = movable_mass + mass
            end
        end

        if total_mass <= eps or movable_mass <= eps then
            return
        end

        center_x = center_x / total_mass
        center_y = center_y / total_mass

        local correction_x = (target_x ~= nil) and ((target_x - center_x) * total_mass / movable_mass) or 0
        local correction_y = (target_y ~= nil) and ((target_y - center_y) * total_mass / movable_mass) or 0

        for particle_i = 1, n_particles do
            local i = _particle_i_to_data_offset(particle_i)
            if data[i + _inverse_mass_offset] > 0 then
                data[i + _x_offset] = data[i + _x_offset] + correction_x
                data[i + _y_offset] = data[i + _y_offset] + correction_y
            end
        end
    end

    local _compute_angular_momentum = function(
        particle_data, n_particles,
        pivot_x, pivot_y,
        pivot_velocity_x, pivot_velocity_y,
        delta
    )
        if pivot_x == nil or pivot_y == nil then
            local total_mass = 0
            local center_x, center_y = 0, 0
            local center_velocity_x, center_velocity_y = 0, 0

            for particle_i = 1, n_particles do
                local i = _particle_i_to_data_offset(particle_i)
                local mass = particle_data[i + _mass_offset]

                total_mass = total_mass + mass
                center_x = center_x + mass * particle_data[i + _x_offset]
                center_y = center_y + mass * particle_data[i + _y_offset]
                center_velocity_x = center_velocity_x
                    + mass * (particle_data[i + _x_offset] - particle_data[i + _previous_x_offset])
                center_velocity_y = center_velocity_y
                    + mass * (particle_data[i + _y_offset] - particle_data[i + _previous_y_offset])
            end

            if total_mass > eps then
                center_x = center_x / total_mass
                center_y = center_y / total_mass
                center_velocity_x = center_velocity_x / (total_mass * delta)
                center_velocity_y = center_velocity_y / (total_mass * delta)
            end

            if pivot_x == nil then
                pivot_x = center_x
                pivot_velocity_x = center_velocity_x
            end

            if pivot_y == nil then
                pivot_y = center_y
                pivot_velocity_y = center_velocity_y
            end
        end

        local target_angular_momentum = 0
        if delta > eps then
            local inverse_delta = 1 / delta

            for particle_i = 1, n_particles do
                local i = _particle_i_to_data_offset(particle_i)
                local mass = particle_data[i + _mass_offset]

                if mass > 0 then
                    local x, y = particle_data[i + _x_offset], particle_data[i + _y_offset]
                    local previous_x = particle_data[i + _previous_x_offset]
                    local previous_y = particle_data[i + _previous_y_offset]
                    local offset_x = x - pivot_x
                    local offset_y = y - pivot_y
                    local velocity_x = (x - previous_x) * inverse_delta - pivot_velocity_x
                    local velocity_y = (y - previous_y) * inverse_delta - pivot_velocity_y

                    target_angular_momentum = target_angular_momentum + mass
                        * (offset_x * velocity_y - offset_y * velocity_x)
                end
            end
        end

        return pivot_x, pivot_y,
        pivot_velocity_x, pivot_velocity_y,
        target_angular_momentum
    end

    local _enforce_angular_momentum = function(
        particle_data,
        start_i, end_i, i_step,
        target_angular_momentum,
        pivot_x, pivot_y,
        pivot_velocity_x, pivot_velocity_y,
        delta,
        alpha, lambda_before
    )
        if delta <= eps then
            return lambda_before
        end

        local inverse_delta = 1 / delta
        local angular_momentum = 0
        local weight_sum = 0

        for particle_i = start_i, end_i, i_step do
            local i = _particle_i_to_data_offset(particle_i)
            local mass = particle_data[i + _mass_offset]
            local inverse_mass = particle_data[i + _inverse_mass_offset]

            if mass > 0 then
                local x, y = particle_data[i + _x_offset], particle_data[i + _y_offset]
                local previous_x = particle_data[i + _previous_x_offset]
                local previous_y = particle_data[i + _previous_y_offset]

                local offset_x = x - pivot_x
                local offset_y = y - pivot_y

                local velocity_x = (x - previous_x) * inverse_delta - pivot_velocity_x
                local velocity_y = (y - previous_y) * inverse_delta - pivot_velocity_y

                angular_momentum = angular_momentum + mass
                    * (offset_x * velocity_y - offset_y * velocity_x)

                local gradient_x = mass
                    * ((pivot_y - previous_y) * inverse_delta - pivot_velocity_y)

                local gradient_y = mass
                    * ((previous_x - pivot_x) * inverse_delta + pivot_velocity_x)

                if inverse_mass > 0 then
                    weight_sum = weight_sum + inverse_mass
                        * (gradient_x * gradient_x + gradient_y * gradient_y)
                end
            end
        end

        local denominator = weight_sum + alpha
        if denominator <= eps then
            return lambda_before
        end

        local constraint = angular_momentum - target_angular_momentum
        local delta_lambda = -(constraint + alpha * lambda_before) / denominator
        local lambda_new = lambda_before + delta_lambda

        for particle_i = start_i, end_i, i_step do
            local i = _particle_i_to_data_offset(particle_i)
            local inverse_mass = particle_data[i + _inverse_mass_offset]
            local mass = particle_data[i + _mass_offset]

            if inverse_mass > 0 and mass > 0 then
                local previous_x = particle_data[i + _previous_x_offset]
                local previous_y = particle_data[i + _previous_y_offset]

                local gradient_x = mass
                    * ((pivot_y - previous_y) * inverse_delta - pivot_velocity_y)

                local gradient_y = mass
                    * ((previous_x - pivot_x) * inverse_delta + pivot_velocity_x)

                local correction_scale = inverse_mass * delta_lambda

                local x, y = particle_data[i + _x_offset], particle_data[i + _y_offset]

                particle_data[i + _x_offset] = x + correction_scale * gradient_x
                particle_data[i + _y_offset] = y + correction_scale * gradient_y
            end
        end

        return lambda_new
    end

    --- @brief keep the contour inside the region that the collision segments' normals point to
    --- Segments are limited: one only acts on a particle whose projection onto it falls between
    --- its endpoints, so it bounds a half-strip, not an infinite half-plane.
    ---
    --- Every particle is collided against exactly one feature: the closest point on any segment.
    --- If that is the inside of a segment, the particle is pushed along its normal when behind it.
    --- Testing every segment independently breaks where segments meet at a convex corner: a particle
    --- resting on one face also lies on the border of the neighboring face's strip, behind that face's
    --- line, and would get shoved sideways along it.
    ---
    --- If the closest point is an endpoint, the particle is beside / past the segment and left alone,
    --- except in the wedge behind a concave joint, which is outside the strips of both segments. There,
    --- if two or more segments meet at that vertex and the particle is behind all of them, the closest
    --- free point is the vertex itself, so the particle is pushed to it.
    ---
    --- Inequality XPBD constraint C = dot(p - a, n) >= 0, one lambda per (particle, segment)
    ---
    --- Two things make this robust where segments are collinear with opposite winding (both faces of
    --- an infinitely thin wall, or a floor that turns into a ceiling):
    ---
    --- 1) Equally close candidates are ranked by the side the particle belongs to. Coincident opposite
    ---    faces are exactly as close as each other for every particle in their strip, and exactly one
    ---    of them is violated, so "closest" alone cannot say which face is the wall the particle has to
    ---    stay in front of. Ranking by "which candidate is violated" (as an earlier revision did) pulls
    ---    every particle onto the wall, however far away it is, and ranking by "which is satisfied"
    ---    lets every particle straight through it.
    ---
    ---    The side cannot be read off the position alone, because a particle resting on a surface is
    ---    on the surface (to within solver error, on either side of it) at the start of every
    ---    sub-step. So the normal of the face the particle is bound to is remembered while it is in
    ---    such a tie, bound initially by the side its previous position was clearly on, and
    ---    forgotten as soon as it is not in one, e.g. once it has gone around the tip of the wall.
    ---
    --- 2) Not driving tread. A segment only pushes the particles inside its strip, so at its end the
    ---    contact patch is cut off and the pushes no longer cancel around the body: the net push
    ---    carries a torque about the center, clockwise at the end of a segment and counter-clockwise
    ---    at its start. The contour is a closed chain of fixed-length edges with nothing tying
    ---    particles to a body interior, so a net push along it circulates the whole chain like a belt
    ---    ("tread"). The net push of a pass along the contour tangent is therefore removed again, as
    ---    the smallest uniform slide along the contour (which changes no edge length to first
    ---    order), if it would speed up the contour's motion along itself. If it slows it down it is
    ---    left alone, up to the point where the motion is cancelled: collisions may brake tread,
    ---    they may not cause it. Symmetric contact patches have no net push and are unaffected.
    local _enforce_segment_collision = function(
        data,
        start_i, end_i, i_step,
        n_particles,
        segments, n_segments,
        lambdas,
        alpha,
        scratch,     -- optional table, reused between calls to avoid garbage
        cancel_tread -- optional, default true
    )
        if n_segments == 0 then return end
        if cancel_tread == nil then cancel_tread = true end

        -- scratch layout: [1, 2n] correction x / y per particle, [2n + 1, 4n] contour tangent x / y
        local scratch_tangent_offset = 2 * n_particles
        local corrections = scratch or {}
        for k = 1, 2 * n_particles do
            corrections[k] = 0
        end

        local tie_tolerance_sq = eps * eps
        local any_correction = false

        for particle_i = start_i, end_i, i_step do
            local i = _particle_i_to_data_offset(particle_i)
            local inverse_mass = data[i + _inverse_mass_offset]

            if inverse_mass > 0 then
                local x, y = data[i + _x_offset], data[i + _y_offset]

                -- where the particle was when this sub-step began
                local previous_x, previous_y = data[i + _previous_x_offset], data[i + _previous_y_offset]

                -- normal of the wall face the particle is bound to, (0, 0) if none
                local side_x, side_y = data[i + _collision_side_x_offset], data[i + _collision_side_y_offset]
                local has_side = (side_x ~= 0 or side_y ~= 0)

                -- find the segment feature closest to the particle
                local closest_segment_i = 0
                local closest_distance_sq = huge
                local closest_is_interior = false
                local closest_nx, closest_ny = 0, 0
                local closest_constraint = 0
                local closest_previous_constraint = 0
                local closest_has_opposed_tie = false -- an equally close, oppositely facing face exists
                local closest_vertex_x, closest_vertex_y = 0, 0
                local closest_length_sq = 0

                for segment_i = 1, n_segments do
                    local s = _segment_i_to_data_offset(segment_i)
                    local ax, ay = segments[s + _segment_ax_offset], segments[s + _segment_ay_offset]
                    local bx, by = segments[s + _segment_bx_offset], segments[s + _segment_by_offset]

                    local ex, ey = bx - ax, by - ay
                    local length_sq = ex * ex + ey * ey

                    if length_sq > eps * eps then
                        local rx, ry = x - ax, y - ay

                        -- position along the segment, 0 at a, 1 at b
                        local t = (rx * ex + ry * ey) / length_sq

                        local dx, dy
                        if t < 0 then
                            dx, dy = rx, ry
                        elseif t > 1 then
                            dx, dy = x - bx, y - by
                        else
                            dx, dy = rx - t * ex, ry - t * ey
                        end

                        local distance_sq = dx * dx + dy * dy
                        local is_interior = (t >= 0 and t <= 1)
                        local nx, ny = segments[s + _segment_nx_offset], segments[s + _segment_ny_offset]
                        local constraint = rx * nx + ry * ny -- < 0: behind the segment
                        local previous_constraint = (previous_x - ax) * nx + (previous_y - ay) * ny

                        local replace
                        local ranked_tie = false      -- decided between coincident candidates
                        local has_opposed_tie = false -- ... and they face opposite ways
                        if closest_segment_i == 0 then
                            replace = true
                        else
                            -- Distances that differ by less than a positional epsilon (or a tiny
                            -- relative amount) are a tie: coincident segments, or the same vertex
                            local tolerance = tie_tolerance_sq + 1e-9 * max(distance_sq, closest_distance_sq)
                            local distance_delta = distance_sq - closest_distance_sq

                            if distance_delta < -tolerance then
                                replace = true
                            elseif distance_delta > tolerance then
                                replace = false
                            elseif is_interior ~= closest_is_interior then
                                -- interior beats endpoint, so a face is not overruled by the
                                -- end of its neighbor at a corner
                                replace = is_interior
                            else
                                -- remaining ties are coincident faces (or the same vertex): rank by
                                -- the face the particle is bound to, which is the one it is meant
                                -- to stay in front of. The winding of the faces does not matter
                                ranked_tie = true
                                has_opposed_tie = is_interior and (nx * closest_nx + ny * closest_ny < 0)

                                local side = nx * side_x + ny * side_y
                                local closest_side = closest_nx * side_x + closest_ny * side_y

                                if has_side and abs(side - closest_side) > 1e-3 then
                                    replace = side > closest_side
                                elseif previous_constraint > closest_previous_constraint + eps then
                                    -- not bound yet: the face it was clearly in front of
                                    replace = true
                                elseif previous_constraint < closest_previous_constraint - eps then
                                    replace = false
                                else
                                    -- it was on the line, too: prefer the face it is currently in
                                    -- front of, and otherwise keep the first one (identical faces)
                                    replace = constraint > closest_constraint + eps
                                end
                            end
                        end

                        -- a new best that is not merely a tie-break winner starts without ties; either
                        -- way (winner or loser) a coincident opposite face counts as a tie of the best
                        if replace and not ranked_tie then closest_has_opposed_tie = false end
                        if has_opposed_tie then closest_has_opposed_tie = true end

                        if replace then
                            closest_segment_i = segment_i
                            closest_distance_sq = distance_sq
                            closest_is_interior = is_interior
                            closest_nx, closest_ny = nx, ny
                            closest_constraint = constraint
                            closest_previous_constraint = previous_constraint
                            closest_length_sq = length_sq

                            if t < 0 then
                                closest_vertex_x, closest_vertex_y = ax, ay
                            else
                                closest_vertex_x, closest_vertex_y = bx, by
                            end
                        end
                    end
                end

                -- bind the particle to the face while it is in a coincident-opposite tie, else release it
                if closest_is_interior and closest_has_opposed_tie then
                    data[i + _collision_side_x_offset] = closest_nx
                    data[i + _collision_side_y_offset] = closest_ny
                elseif has_side then
                    data[i + _collision_side_x_offset] = 0
                    data[i + _collision_side_y_offset] = 0
                end

                local constraint, push_x, push_y -- nil: nothing to do
                if closest_is_interior then
                    constraint, push_x, push_y = closest_constraint, closest_nx, closest_ny
                elseif closest_segment_i ~= 0 and closest_constraint < 0 and closest_distance_sq > eps * eps then
                    -- past the end of a segment but behind its line: only a collision if this vertex
                    -- joins other segments that the particle is also behind (wedge behind a concave joint)
                    local vx, vy = closest_vertex_x, closest_vertex_y
                    local tolerance_sq = 1e-8 * closest_length_sq

                    local n_joined, n_behind = 0, 0
                    for segment_i = 1, n_segments do
                        local s = _segment_i_to_data_offset(segment_i)
                        local ax, ay = segments[s + _segment_ax_offset], segments[s + _segment_ay_offset]
                        local bx, by = segments[s + _segment_bx_offset], segments[s + _segment_by_offset]

                        local da = (ax - vx) * (ax - vx) + (ay - vy) * (ay - vy)
                        local db = (bx - vx) * (bx - vx) + (by - vy) * (by - vy)
                        if da <= tolerance_sq or db <= tolerance_sq then
                            n_joined = n_joined + 1

                            local nx, ny = segments[s + _segment_nx_offset], segments[s + _segment_ny_offset]
                            if (x - ax) * nx + (y - ay) * ny < 0 then
                                n_behind = n_behind + 1
                            end
                        end
                    end

                    if n_joined >= 2 and n_behind == n_joined then
                        local distance = sqrt(closest_distance_sq)
                        constraint = -distance
                        push_x, push_y = (vx - x) / distance, (vy - y) / distance
                    end
                end

                if constraint ~= nil then
                    local lambda_i = _get_segment_lambda_i(particle_i, closest_segment_i, n_particles)
                    local lambda_before = lambdas[lambda_i]

                    if constraint < 0 or lambda_before > 0 then
                        local denominator = inverse_mass + alpha
                        if denominator >= eps then
                            local delta_lambda = -(constraint + alpha * lambda_before) / denominator

                            -- one-sided: segment may only ever push along +normal
                            local lambda_new = max(lambda_before + delta_lambda, 0)
                            delta_lambda = lambda_new - lambda_before

                            local scale = inverse_mass * delta_lambda
                            corrections[2 * particle_i - 1] = scale * push_x
                            corrections[2 * particle_i] = scale * push_y
                            if delta_lambda ~= 0 then any_correction = true end

                            lambdas[lambda_i] = lambda_new
                        end
                    end
                end
            end
        end

        if not any_correction then return end

        -- cancel the net push along the contour: find beta such that the mass-weighted sum of
        -- (correction - beta * tangent) . tangent over all movable particles is zero
        local beta = 0
        if cancel_tread then
            local belt, travelled, weight = 0, 0, 0
            for particle_i = 1, n_particles do
                local i = _particle_i_to_data_offset(particle_i)
                corrections[scratch_tangent_offset + 2 * particle_i - 1] = 0
                corrections[scratch_tangent_offset + 2 * particle_i] = 0

                if data[i + _inverse_mass_offset] > 0 then
                    local previous_i = _particle_i_to_data_offset((particle_i == 1) and n_particles or (particle_i - 1))
                    local next_i = _particle_i_to_data_offset((particle_i == n_particles) and 1 or (particle_i + 1))

                    local tx = data[next_i + _x_offset] - data[previous_i + _x_offset]
                    local ty = data[next_i + _y_offset] - data[previous_i + _y_offset]
                    local length = sqrt(tx * tx + ty * ty)

                    if length > eps then
                        tx, ty = tx / length, ty / length
                        corrections[scratch_tangent_offset + 2 * particle_i - 1] = tx
                        corrections[scratch_tangent_offset + 2 * particle_i] = ty

                        local mass = data[i + _mass_offset]
                        belt = belt + mass * (corrections[2 * particle_i - 1] * tx + corrections[2 * particle_i] * ty)
                        travelled = travelled + mass * (
                            (data[i + _x_offset] - data[i + _previous_x_offset]) * tx
                                + (data[i + _y_offset] - data[i + _previous_y_offset]) * ty
                        )
                        weight = weight + mass
                    end
                end
            end

            if weight > eps then
                local push = belt / weight         -- mean push along the contour by this pass
                local moved = travelled / weight   -- mean motion along the contour in this sub-step

                if push * moved >= 0 then
                    beta = push                    -- speeds the contour up (or starts it): remove
                elseif abs(push) > abs(moved) then
                    beta = push + moved            -- brakes it, but reverses it: remove the excess
                end
            end
        end

        for particle_i = 1, n_particles do
            local i = _particle_i_to_data_offset(particle_i)
            if data[i + _inverse_mass_offset] > 0 then
                local cx = corrections[2 * particle_i - 1]
                local cy = corrections[2 * particle_i]

                if beta ~= 0 then
                    cx = cx - beta * corrections[scratch_tangent_offset + 2 * particle_i - 1]
                    cy = cy - beta * corrections[scratch_tangent_offset + 2 * particle_i]
                end

                data[i + _x_offset] = data[i + _x_offset] + cx
                data[i + _y_offset] = data[i + _y_offset] + cy
            end
        end
    end

    function rt.SoftBody:update(delta)
        meta.typecheck(self, rt.SoftBody, delta, mt.Number)
        if delta <= 0 then return self end

        local get_setting = function(name)
            local override = self._override[name]
            local default = rt.settings.soft_body.default[name]
            if override ~= nil then
                return override
            elseif default ~= nil then
                return default
            end
        end

        local n_sub_steps = get_setting("n_sub_steps")
        local default_n_constraint_iterations = get_setting("n_constraint_iterations")

        local timestep = delta
        local sub_delta = timestep / n_sub_steps
        local sub_delta_sq = sub_delta ^ 2

        local distance_alpha = get_setting("distance_compliance") / sub_delta_sq
        local bending_alpha = get_setting("bending_compliance") / sub_delta_sq
        local collision_alpha = get_setting("collision_compliance") / sub_delta_sq
        local volume_alpha = get_setting("volume_compliance") / sub_delta_sq
        local non_rotation_alpha = get_setting("non_rotation_compliance") / sub_delta_sq

        local distance_n_constraint_iterations = get_setting("distance_n_constraint_iterations") or default_n_constraint_iterations
        local bending_n_constraint_iterations = get_setting("bending_n_constraint_iterations") or default_n_constraint_iterations
        local collision_n_constraint_iterations = get_setting("collision_n_constraint_iterations") or default_n_constraint_iterations
        local volume_n_constraint_iterations = get_setting("volume_n_constraint_iterations") or default_n_constraint_iterations
        local non_rotation_n_constraint_iterations = get_setting("non_rotation_n_constraint_iterations") or default_n_constraint_iterations

        local enforce_distance = get_setting("enforce_distance")
        local enforce_bending = get_setting("enforce_bending")
        local enforce_collision = get_setting("enforce_collision") and self._use_collision
        local collision_cancel_tread = get_setting("collision_cancel_tread")
        local enforce_volume = get_setting("enforce_volume")
        local enforce_non_rotation = get_setting("enforce_non_rotation")

        local stretch = self._stretch

        local data = self._particles
        local n_particles = self._n_particles

        local damping = get_setting("damping")
        local contraction = self._contraction
        local rest_volume = self._rest_area

        local anchor_target_x, anchor_target_y = self._anchor_x, self._anchor_y

        local gravity_x, gravity_y = self._gravity_x, self._gravity_y
        local reverse_iteration = self._reverse_iteration

        local segments = self._collision_segments
        local segment_lambdas = self._collision_lambdas
        local collision_scratch = self._collision_scratch
        local n_segments = 0

        table.clear(self._collision_segments)
        table.clear(self._collision_lambdas)

        if self._query ~= nil then
            local min_x, min_y, max_x, max_y = math.huge, math.huge, -math.huge, -math.huge

            for particle_i = 1, n_particles do
                local i = _particle_i_to_data_offset(particle_i)
                local x, y = data[i + _x_offset], data[i + _y_offset]
                local radius = data[i + _radius_offset]

                if x - radius < min_x then min_x = x - radius end
                if y - radius < min_y then min_y = y - radius end
                if x + radius > max_x then max_x = x + radius end
                if y + radius > max_y then max_y = y + radius end
            end

            self._bounds:reformat(min_x, min_y, max_x - min_x, max_y - min_y)

            local collision_segments, collision_normals, n_collision_segments = self._query:get_colliding_segments(
                self._bounds.x + 0.5 * self._bounds.width,
                self._bounds.y + 0.5 * self._bounds.height,
                self._bounds
            )

            for i = 1, n_collision_segments do
                local ax, ay, bx, by = table.unpack(collision_segments[i])
                local nx, ny = table.unpack(collision_normals[i])

                -- constraint assumes unit normals, skip zero-length segments / normals
                local normal_length = magnitude(nx, ny)
                local segment_length = magnitude(bx - ax, by - ay)

                if normal_length > eps and segment_length > eps then
                    nx, ny = nx / normal_length, ny / normal_length

                    local base = _segment_i_to_data_offset(n_segments + 1)

                    segments[base + _segment_ax_offset] = ax
                    segments[base + _segment_ay_offset] = ay
                    segments[base + _segment_bx_offset] = bx
                    segments[base + _segment_by_offset] = by
                    segments[base + _segment_nx_offset] = nx
                    segments[base + _segment_ny_offset] = ny

                    n_segments = n_segments + 1
                end
            end
        end

        for sub_step_i = 1, n_sub_steps do
            for particle_i = 1, n_particles do
                local i = _particle_i_to_data_offset(particle_i)

                local position_x, position_y = data[i + _x_offset], data[i + _y_offset]
                local new_x, new_y,
                new_velocity_x, new_velocity_y,
                previous_x, previous_y = _pre_solve(
                    position_x,
                    position_y,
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
                data[i + _circle_lambda_offset] = 0
                data[i + _bending_lambda_offset] = 0
            end

            local angular_momentum_pivot_x, angular_momentum_pivot_y,
            angular_momentum_pivot_velocity_x, angular_momentum_pivot_velocity_y,
            target_angular_momentum;

            if enforce_non_rotation then
                angular_momentum_pivot_x, angular_momentum_pivot_y,
                angular_momentum_pivot_velocity_x, angular_momentum_pivot_velocity_y,
                target_angular_momentum = _compute_angular_momentum(
                    data, n_particles,
                    nil, nil,
                    0, 0,
                    sub_delta
                )
            end

            self._volume_lambda = 0
            self._angular_momentum_lambda = 0

            for i = 1, n_particles * n_segments do
                segment_lambdas[i] = 0
            end

            -- switch gauss-seidel direction, prevents rotation artifacts
            reverse_iteration = not reverse_iteration
            local start_i, end_i, i_step
            if reverse_iteration then
                start_i, end_i, i_step = n_particles, 1, -1
            else
                start_i, end_i, i_step = 1, n_particles, 1
            end

            local distance_n_iterations_done = 0
            local bending_n_iterations_done = 0
            local collision_n_iterations_done = 0
            local volume_n_iterations_done = 0
            local non_rotation_n_iterations_done = 0

            for _ = 1, math.max(
                1,
                distance_n_constraint_iterations,
                bending_n_constraint_iterations,
                collision_n_constraint_iterations,
                volume_n_constraint_iterations,
                non_rotation_n_constraint_iterations
            ) do
                if enforce_bending then
                    if bending_n_iterations_done < bending_n_constraint_iterations then
                        for particle_i = start_i, end_i, i_step do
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

                                local lambda_before = data[bi + _bending_lambda_offset]

                                local correction_ax, correction_ay,
                                correction_bx, correction_by,
                                correction_cx, correction_cy,
                                lambda_new = _enforce_bending(
                                    ax, ay,
                                    bx, by,
                                    cx, cy,
                                    inverse_mass_a,
                                    inverse_mass_b,
                                    inverse_mass_c,
                                    data[bi + _bending_rest_angle_cos_offset],
                                    data[bi + _bending_rest_angle_sin_offset],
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
                    bending_n_iterations_done = bending_n_iterations_done + 1
                end

                if enforce_volume then
                    if volume_n_iterations_done < volume_n_constraint_iterations then
                        self._volume_lambda = _enforce_volume(
                            data, n_particles,
                            rest_volume * contraction * contraction,
                            self._volume_gradient,
                            volume_alpha,
                            self._volume_lambda
                        )
                    end
                    volume_n_iterations_done = volume_n_iterations_done + 1
                end

                if enforce_distance then
                    if distance_n_iterations_done < distance_n_constraint_iterations then
                        for particle_i = start_i, end_i, i_step do
                            local ai = _particle_i_to_data_offset(particle_i)
                            local bi = data[ai + _distance_previous_data_i_offset]

                            local ax, ay = data[ai + _x_offset], data[ai + _y_offset]
                            local bx, by = data[bi + _x_offset], data[bi + _y_offset]

                            local inverse_mass_a = data[ai + _inverse_mass_offset]
                            local inverse_mass_b = data[bi + _inverse_mass_offset]

                            local lambda_before = data[ai + _distance_lambda_offset]

                            local target_distance = data[ai + _distance_target_offset]
                                * contraction

                            local correction_ax, correction_ay,
                            correction_bx, correction_by,
                            lambda_new = _enforce_exact_distance(
                                ax, ay, bx, by,
                                inverse_mass_a, inverse_mass_b,
                                target_distance,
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
                    distance_n_iterations_done = distance_n_iterations_done + 1
                end

                _enforce_center_of_mass(
                    data, n_particles,
                    anchor_target_x, anchor_target_y
                )

                -- collision has to come before non-rotation: near a segment's end only some of
                -- the particles are pushed out, which is a net torque. Non-rotation conserves
                -- angular momentum, so it cancels that torque, unless it ran first and the
                -- spin injected here would be kept as the next sub-step's target
                if enforce_collision then
                    if collision_n_iterations_done < collision_n_constraint_iterations then
                        _enforce_segment_collision(
                            data,
                            start_i, end_i, i_step,
                            n_particles,
                            segments, n_segments,
                            segment_lambdas,
                            collision_alpha,
                            collision_scratch,
                            collision_cancel_tread
                        )
                    end
                    collision_n_iterations_done = collision_n_iterations_done + 1
                end

                if enforce_non_rotation then
                    if non_rotation_n_iterations_done < non_rotation_n_constraint_iterations then
                        self._angular_momentum_lambda = _enforce_angular_momentum(
                            data,
                            start_i, end_i, i_step,
                            target_angular_momentum,
                            angular_momentum_pivot_x, angular_momentum_pivot_y,
                            angular_momentum_pivot_velocity_x, angular_momentum_pivot_velocity_y,
                            sub_delta,
                            non_rotation_alpha,
                            self._angular_momentum_lambda or 0
                        )
                    end
                    non_rotation_n_iterations_done = non_rotation_n_iterations_done + 1
                end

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
            end -- n_constraint_iterations
        end -- n_sub_steps

        local min_x, min_y, max_x, max_y = math.huge, math.huge, -math.huge, -math.huge
        for particle_i = 1, n_particles do
            local i = _particle_i_to_data_offset(particle_i)
            local x, y = data[i + _x_offset], data[i + _y_offset]
            min_x = math.min(min_x, x)
            min_y = math.min(min_y, y)
            max_x = math.max(max_x, x)
            max_y = math.max(max_y, y)
        end
        self._bounds:reformat(min_x, min_y, max_x - min_x, max_y - min_y)

        self._reverse_iteration = reverse_iteration
        self._mesh_update_needed = true

        return self
    end

    rt.SoftBody._pre_solve = _pre_solve
    rt.SoftBody._enforce_exact_distance = _enforce_exact_distance
    rt.SoftBody._enforce_maximum_distance = _enforce_maximum_distance
    rt.SoftBody._enforce_segment_collision = _enforce_segment_collision
    rt.SoftBody._post_solve = _post_solve
end -- update