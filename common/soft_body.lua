
require "common.polyline"
require "common.spline"

rt.settings.soft_body = {
    default = {
        damping = 0.95,
        n_sub_steps = 2,

        distance_compliance = 2e-8,
        anchor_compliance = 0,
        bending_compliance = 1e-6,
        collision_compliance = 1e-4,
        collision_end_cap_radius = 0,
        non_rotation_compliance = 1e-8,
        volume_compliance = 1e-8,
        self_collision_compliance = 1e-8,
        self_collision_radius_scale = 1,

        enforce_distance = true,
        distance_n_constraint_iterations = 1,
        anchor_n_constraint_iterations = 1,

        enforce_bending = false,
        bending_n_constraint_iterations = 1,

        enforce_collision = true,
        collision_n_constraint_iterations = 1,

        enforce_non_rotation = true,
        non_rotation_n_constraint_iterations = 1,

        enforce_volume = true,
        volume_n_constraint_iterations = 1,

        enforce_self_collision = true,
        self_collision_n_constraint_iterations = 1,

        gravity = 1
    }
}

--- @class rt.SoftBody
rt.SoftBody = meta.class("SoftBody")

local ConfigSchema = meta.schema {
    damping = mt.Optional(mt.Number),
    gravity = mt.Optional(mt.Number),
    n_sub_steps = mt.Optional(mt.Integer),
    n_constraint_iterations = mt.Optional(mt.Integer),

    distance_compliance = mt.Optional(mt.Number),
    distance_n_constraint_iterations = mt.Optional(mt.Integer),
    enforce_distance = mt.Optional(mt.Boolean),

    anchor_compliance = mt.Optional(mt.Number),
    anchor_n_constraint_iterations = mt.Optional(mt.Integer),

    bending_compliance = mt.Optional(mt.Number),
    bending_n_constraint_iterations = mt.Optional(mt.Integer),
    enforce_bending = mt.Optional(mt.Boolean),

    collision_compliance = mt.Optional(mt.Number),
    collision_n_constraint_iterations = mt.Optional(mt.Integer),
    collision_end_cap_radius = mt.Optional(mt.Number),

    collision_weight_function = mt.Optional(mt.Function),
    enforce_collision = mt.Optional(mt.Boolean),

    non_rotation_compliance = mt.Optional(mt.Number),
    non_rotation_n_constraint_iterations = mt.Optional(mt.Integer),
    enforce_non_rotation = mt.Optional(mt.Boolean),

    volume_compliance = mt.Optional(mt.Number),
    volume_n_constraint_iterations = mt.Optional(mt.Integer),
    enforce_volume = mt.Optional(mt.Boolean),

    self_collision_compliance = mt.Optional(mt.Number),
    self_collision_radius_scale = mt.Optional(mt.Number),
    self_collision_n_constraint_iterations = mt.Optional(mt.Integer),
    enforce_self_collision = mt.Optional(mt.Boolean)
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
local _particle_data_stride = _non_rotation_lambda_y_offset + 1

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
local _segment_length_offset = 6
local _segment_tangent_x_offset = 7
local _segment_tangent_y_offset = 8
local _segment_stride = 9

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
    self._self_collision_lambdas = {}

    self._volume_lambda = 0
    self._volume_gradient = table.new(2 * n, 0)

    -- data
    self._particles = {}
    self._n_particles = n

    local data = self._particles

    local radius
    do
        local mean_distance = 0
        for i = 1, n do mean_distance = mean_distance + rest_distance[i] end
        radius = 0.5 * mean_distance / n
    end

    self._max_particle_radius = 0

    for particle_i = 1, n do
        local base = _particle_i_to_data_offset(particle_i)

        local previous_i = math.wrap(particle_i - 1, n)
        local next_i = math.wrap(particle_i + 1, n)

        local x = positions[2 * particle_i - 1]
        local y = positions[2 * particle_i]

        local mass = 1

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

        self._max_particle_radius = math.max(self._max_particle_radius, radius)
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
    self._anchor_offset = 0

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

    --[[
    for i = 1, self._mesh_draw_contour:get_n_vertices() do
        local x, y = self._mesh_draw_contour:get_vertex(i)
        rt.LCHA(0.8, 1, i / self._mesh_draw_contour:get_n_vertices()):bind()
        love.graphics.circle("line", x, y, math.is_even(i) and 1 or 2)
    end
    ]]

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
function rt.SoftBody:set_anchor_offset(distance)
    meta.typecheck(self, rt.SoftBody, distance, mt.Number)
    self._anchor_offset = math.max(distance, 0)
    return self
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
    end

    self._volume_lambda = 0

    for i = 1, #self._collision_lambdas do
        self._collision_lambdas[i] = 0
    end
    table.clear(self._self_collision_lambdas)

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

    self:_update_mesh()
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
            vertex[1] = points[2 * particle_i - 1]
            vertex[2] = points[2 * particle_i]
        end
    end

    if self._mesh == nil then
        self._mesh = rt.Mesh(
            self._mesh_data,
            rt.MeshDrawMode.TRIANGLES,
            nil, -- default vertex format
            rt.GraphicsBufferUsage.STREAM
        )

        self._triangulator = rt.DelaunayTriangulation()
        self._triangulator:triangulate(points, points)
        self._mesh:set_vertex_map(self._triangulator:get_triangle_vertex_map())
    else
        self._mesh:replace_data(self._mesh_data)
    end

    local draw_points = table.deepcopy(points)
    table.insert(draw_points, draw_points[1])
    table.insert(draw_points, draw_points[2])
    self._mesh_draw_contour = rt.Spline(draw_points):discretize()
end

do -- update
    local sqrt = math.sqrt
    local abs = math.abs
    local max = math.max
    local min = math.min
    local huge = math.huge
    local eps = math.eps
    local dot = math.dot
    local cross = math.cross
    local magnitude = math.magnitude
    local normalize = math.normalize
    local clamp = math.clamp
    local floor = math.floor

    local _pre_solve, _post_solve,
    _compute_angular_momentum, _enforce_bending,
    _enforce_exact_distance, _enforce_maximum_distance,
    _enforce_volume, _enforce_center_of_mass,
    _enforce_segment_line_collision, _enforce_angular_momentum,
    _enforce_self_collision

    rt.SoftBody._pre_solve = function(
        position_x, position_y,
        velocity_x, velocity_y,
        inverse_mass,
        acceleration_x, acceleration_y,
        delta
    )
        local previous_x, previous_y = position_x, position_y

        if inverse_mass > 0 then
            velocity_x = velocity_x + acceleration_x * delta
            velocity_y = velocity_y + acceleration_y * delta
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

    rt.SoftBody._post_solve = function(
        position_x, position_y,
        previous_x, previous_y,
        damping_factor,
        delta
    )
        if delta <= 0 then
            return 0, 0
        end

        return
        damping_factor * (position_x - previous_x) / delta,
        damping_factor * (position_y - previous_y) / delta
    end

    rt.SoftBody._enforce_exact_distance = function(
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

    rt.SoftBody._enforce_maximum_distance = function(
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

    rt.SoftBody._enforce_bending = function(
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

    rt.SoftBody._enforce_self_collision = function(
        ax, ay, inverse_mass_a0, radius_a0,
        bx, by, inverse_mass_a1, radius_a1,
        cx, cy, inverse_mass_b0, radius_b0,
        dx, dy, inverse_mass_b1, radius_b1,
        radius_scale, alpha, lambda_before
    )
        if inverse_mass_a0 <= 0 and inverse_mass_a1 <= 0
            and inverse_mass_b0 <= 0 and inverse_mass_b1 <= 0 then
            return 0, 0, 0, 0, 0, 0, 0, 0, lambda_before
        end

        local ux, uy = bx - ax, by - ay
        local vx, vy = dx - cx, dy - cy
        local wx, wy = ax - cx, ay - cy
        local a = dot(ux, uy, ux, uy)
        local e = dot(vx, vy, vx, vy)

        if a <= eps * eps and e <= eps * eps then
            return 0, 0, 0, 0, 0, 0, 0, 0, lambda_before
        end

        local s, t
        if a <= eps * eps then
            s = 0
            t = clamp(dot(vx, vy, wx, wy) / e, 0, 1)
        else
            local c = dot(ux, uy, wx, wy)
            if e <= eps * eps then
                t = 0
                s = clamp(-c / a, 0, 1)
            else
                local b = dot(ux, uy, vx, vy)
                local f = dot(vx, vy, wx, wy)
                local denominator = a * e - b * b

                if abs(denominator) > eps * a * e then
                    s = clamp((b * f - c * e) / denominator, 0, 1)
                else
                    s = 0
                end

                t = (b * s + f) / e
                if t < 0 then
                    t = 0
                    s = clamp(-c / a, 0, 1)
                elseif t > 1 then
                    t = 1
                    s = clamp((b - c) / a, 0, 1)
                end
            end
        end

        local closest_ax = ax + s * ux
        local closest_ay = ay + s * uy
        local closest_bx = cx + t * vx
        local closest_by = cy + t * vy
        local delta_x = closest_ax - closest_bx
        local delta_y = closest_ay - closest_by
        local distance = magnitude(delta_x, delta_y)

        local normal_x, normal_y
        if distance > eps then
            normal_x, normal_y = delta_x / distance, delta_y / distance
        else
            if a > eps * eps then
                local inverse_length = 1 / sqrt(a)
                normal_x = -uy * inverse_length
                normal_y = ux * inverse_length
            else
                local inverse_length = 1 / sqrt(e)
                normal_x = -vy * inverse_length
                normal_y = vx * inverse_length
            end

            local midpoint_delta_x = 0.5 * (ax + bx - cx - dx)
            local midpoint_delta_y = 0.5 * (ay + by - cy - dy)
            local side = dot(normal_x, normal_y, midpoint_delta_x, midpoint_delta_y)
            if abs(side) > eps then
                if side < 0 then
                    normal_x, normal_y = -normal_x, -normal_y
                end
            elseif cross(ux, uy, vx, vy) < 0 then
                normal_x, normal_y = -normal_x, -normal_y
            end
        end

        local radius_a = radius_a0 + s * (radius_a1 - radius_a0)
        local radius_b = radius_b0 + t * (radius_b1 - radius_b0)
        local constraint = distance - radius_scale * (radius_a + radius_b)

        local weight_a0 = 1 - s
        local weight_a1 = s
        local weight_b0 = 1 - t
        local weight_b1 = t
        local denominator =
        inverse_mass_a0 * weight_a0 * weight_a0
            + inverse_mass_a1 * weight_a1 * weight_a1
            + inverse_mass_b0 * weight_b0 * weight_b0
            + inverse_mass_b1 * weight_b1 * weight_b1
            + alpha

        if denominator <= eps then
            return 0, 0, 0, 0, 0, 0, 0, 0, lambda_before
        end

        local delta_lambda = -(constraint + alpha * lambda_before) / denominator
        local lambda_new = max(lambda_before + delta_lambda, 0)
        delta_lambda = lambda_new - lambda_before

        local scale_a0 = inverse_mass_a0 * weight_a0 * delta_lambda
        local scale_a1 = inverse_mass_a1 * weight_a1 * delta_lambda
        local scale_b0 = inverse_mass_b0 * weight_b0 * delta_lambda
        local scale_b1 = inverse_mass_b1 * weight_b1 * delta_lambda

        return
        scale_a0 * normal_x, scale_a0 * normal_y,
        scale_a1 * normal_x, scale_a1 * normal_y,
        -scale_b0 * normal_x, -scale_b0 * normal_y,
        -scale_b1 * normal_x, -scale_b1 * normal_y,
        lambda_new
    end

    rt.SoftBody._enforce_volume = function(data, n_particles, target_area, gradient, alpha, lambda_before)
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

    rt.SoftBody._enforce_segment_line_collision = function(
        ax, ay, inverse_mass_a, radius_a,
        bx, by, inverse_mass_b, radius_b,
        line_ax, line_ay, line_bx, line_by,
        line_normal_x, line_normal_y,
        end_cap_radius, alpha, lambda_before,
        precomputed_line_length,
        precomputed_tangent_x, precomputed_tangent_y,
        precomputed_normal_x, precomputed_normal_y
    )
        if inverse_mass_a <= 0 and inverse_mass_b <= 0 then
            return 0, 0, 0, 0, lambda_before
        end

        local edge_x, edge_y = bx - ax, by - ay
        local edge_length_sq = dot(edge_x, edge_y, edge_x, edge_y)
        if edge_length_sq < eps * eps then
            return 0, 0, 0, 0, 0
        end

        local line_length, tangent_x, tangent_y
        if precomputed_line_length ~= nil then
            line_length = precomputed_line_length
            tangent_x, tangent_y = precomputed_tangent_x, precomputed_tangent_y
            line_normal_x, line_normal_y = precomputed_normal_x, precomputed_normal_y
        else
            local line_x, line_y = line_bx - line_ax, line_by - line_ay
            local line_length_sq = dot(line_x, line_y, line_x, line_y)
            if line_length_sq < eps * eps then
                return 0, 0, 0, 0, 0
            end

            line_length = sqrt(line_length_sq)
            tangent_x, tangent_y = line_x / line_length, line_y / line_length

            -- make the supplied normal perpendicular to the one-sided line.
            local normal_length = magnitude(line_normal_x, line_normal_y)
            if normal_length > eps then
                line_normal_x = line_normal_x / normal_length
                line_normal_y = line_normal_y / normal_length
                local normal_tangent = dot(line_normal_x, line_normal_y, tangent_x, tangent_y)
                line_normal_x = line_normal_x - normal_tangent * tangent_x
                line_normal_y = line_normal_y - normal_tangent * tangent_y
                normal_length = magnitude(line_normal_x, line_normal_y)
            end

            if normal_length < eps then
                line_normal_x, line_normal_y = -tangent_y, tangent_x
            else
                line_normal_x = line_normal_x / normal_length
                line_normal_y = line_normal_y / normal_length
            end
        end

        local best_constraint = 0
        local best_along, best_normal_x, best_normal_y = nil, nil, nil

        -- find the part of the contour edge whose projection overlaps the line.
        -- the most penetrating point is used for a slanted edge; a parallel edge
        -- uses the overlap midpoint so both contour endpoints share the correction.
        local projection_a = dot(ax - line_ax, ay - line_ay, tangent_x, tangent_y)
        local projection_b = dot(bx - line_ax, by - line_ay, tangent_x, tangent_y)
        local projection_delta = projection_b - projection_a
        local overlap_start = max(min(projection_a, projection_b), 0)
        local overlap_end = min(max(projection_a, projection_b), line_length)

        if overlap_start <= overlap_end then
            local along_start, along_end
            if abs(projection_delta) > eps then
                along_start = clamp((overlap_start - projection_a) / projection_delta, 0, 1)
                along_end = clamp((overlap_end - projection_a) / projection_delta, 0, 1)
            else
                along_start, along_end = 0, 1
            end

            local start_x = ax + along_start * edge_x
            local start_y = ay + along_start * edge_y
            local start_projection = projection_a + along_start * projection_delta
            local start_line_x = line_ax + start_projection * tangent_x
            local start_line_y = line_ay + start_projection * tangent_y
            local start_distance = dot(
                start_x - start_line_x, start_y - start_line_y,
                line_normal_x, line_normal_y
            )

            local end_x = ax + along_end * edge_x
            local end_y = ay + along_end * edge_y
            local end_projection = projection_a + along_end * projection_delta
            local end_line_x = line_ax + end_projection * tangent_x
            local end_line_y = line_ay + end_projection * tangent_y
            local end_distance = dot(
                end_x - end_line_x, end_y - end_line_y,
                line_normal_x, line_normal_y
            )

            local contour_along
            if abs(start_distance - end_distance) <= eps then
                contour_along = 0.5 * (along_start + along_end)
            elseif start_distance < end_distance then
                contour_along = along_start
            else
                contour_along = along_end
            end

            local contour_x = ax + contour_along * edge_x
            local contour_y = ay + contour_along * edge_y
            local contact_projection = projection_a + contour_along * projection_delta
            local line_contact_x = line_ax + contact_projection * tangent_x
            local line_contact_y = line_ay + contact_projection * tangent_y
            local line_along = contact_projection / line_length

            -- the line body is one-sided. endpoint contacts are left to the caps.
            if line_along > eps and line_along < 1 - eps then
                local particle_radius = radius_a + contour_along * (radius_b - radius_a)
                local separation_x = contour_x - line_contact_x
                local separation_y = contour_y - line_contact_y
                local constraint =
                dot(separation_x, separation_y, line_normal_x, line_normal_y) - particle_radius

                if constraint < best_constraint then
                    best_constraint = constraint
                    best_along = contour_along
                    best_normal_x, best_normal_y = line_normal_x, line_normal_y
                end
            end
        end

        local endpoint_offset_x = line_ax - ax
        local endpoint_offset_y = line_ay - ay
        local along = clamp(
            dot(endpoint_offset_x, endpoint_offset_y, edge_x, edge_y) / edge_length_sq,
            0, 1
        )

        local contact_x = ax + along * edge_x
        local contact_y = ay + along * edge_y
        local delta_x = contact_x - line_ax
        local delta_y = contact_y - line_ay
        local distance = magnitude(delta_x, delta_y)

        local normal_x, normal_y
        if distance > eps then
            normal_x, normal_y = delta_x / distance, delta_y / distance
        else
            normal_x, normal_y = line_normal_x, line_normal_y
        end

        local particle_radius = radius_a + along * (radius_b - radius_a)
        local constraint = distance - (end_cap_radius + particle_radius)
        if constraint < best_constraint then
            best_constraint = constraint
            best_along = along
            best_normal_x, best_normal_y = normal_x, normal_y
        end

        endpoint_offset_x = line_bx - ax
        endpoint_offset_y = line_by - ay
        along = clamp(
            dot(endpoint_offset_x, endpoint_offset_y, edge_x, edge_y) / edge_length_sq,
            0, 1
        )

        contact_x = ax + along * edge_x
        contact_y = ay + along * edge_y
        delta_x = contact_x - line_bx
        delta_y = contact_y - line_by
        distance = magnitude(delta_x, delta_y)

        if distance > eps then
            normal_x, normal_y = delta_x / distance, delta_y / distance
        else
            normal_x, normal_y = line_normal_x, line_normal_y
        end

        particle_radius = radius_a + along * (radius_b - radius_a)
        constraint = distance - (end_cap_radius + particle_radius)
        if constraint < best_constraint then
            best_constraint = constraint
            best_along = along
            best_normal_x, best_normal_y = normal_x, normal_y
        end

        if best_along == nil then
            return 0, 0, 0, 0, 0
        end

        local weight_a = 1 - best_along
        local weight_b = best_along
        local denominator =
        inverse_mass_a * weight_a * weight_a
            + inverse_mass_b * weight_b * weight_b
            + alpha

        if denominator < eps then
            return 0, 0, 0, 0, lambda_before
        end

        -- xpbd unilateral contact shared by the line body and its two end caps.
        local delta_lambda = -(best_constraint + alpha * lambda_before) / denominator
        local lambda_new = max(lambda_before + delta_lambda, 0)
        delta_lambda = lambda_new - lambda_before

        local correction_scale_a = inverse_mass_a * weight_a * delta_lambda
        local correction_scale_b = inverse_mass_b * weight_b * delta_lambda

        return
        correction_scale_a * best_normal_x,
        correction_scale_a * best_normal_y,
        correction_scale_b * best_normal_x,
        correction_scale_b * best_normal_y,
        lambda_new
    end

    rt.SoftBody._enforce_center_of_mass = function(
        data, n_particles,
        target_x, target_y,
        alpha,
        lambda_x_before, lambda_y_before,
        maximum_distance
    )
        lambda_x_before = lambda_x_before or 0
        lambda_y_before = lambda_y_before or 0

        if target_x == nil and target_y == nil then
            return lambda_x_before, lambda_y_before
        end

        local total_mass = 0
        local center_x, center_y = 0, 0

        for particle_i = 1, n_particles do
            local i = _particle_i_to_data_offset(particle_i)
            local mass = data[i + _mass_offset]

            total_mass = total_mass + mass
            center_x = center_x + mass * data[i + _x_offset]
            center_y = center_y + mass * data[i + _y_offset]
        end

        if total_mass <= eps then
            return lambda_x_before, lambda_y_before
        end

        center_x = center_x / total_mass
        center_y = center_y / total_mass

        if maximum_distance ~= nil and target_x ~= nil and target_y ~= nil then
            local correction_x, correction_y = _enforce_maximum_distance(
                center_x, center_y,
                target_x, target_y,
                1, 0,
                maximum_distance,
                0, 0
            )

            if maximum_distance > 0 and correction_x == 0 and correction_y == 0 then
                return 0, 0
            end

            target_x = center_x + correction_x
            target_y = center_y + correction_y
        end

        local weight_sum = 0
        for particle_i = 1, n_particles do
            local i = _particle_i_to_data_offset(particle_i)
            local inverse_mass = data[i + _inverse_mass_offset]
            if inverse_mass > 0 then
                local gradient = data[i + _mass_offset] / total_mass
                weight_sum = weight_sum + inverse_mass * gradient * gradient
            end
        end

        local denominator = weight_sum + alpha
        if denominator <= eps then
            return lambda_x_before, lambda_y_before
        end

        local delta_lambda_x, delta_lambda_y = 0, 0
        local lambda_x, lambda_y = lambda_x_before, lambda_y_before

        if target_x ~= nil then
            delta_lambda_x = -((center_x - target_x) + alpha * lambda_x_before) / denominator
            lambda_x = lambda_x_before + delta_lambda_x
        end

        if target_y ~= nil then
            delta_lambda_y = -((center_y - target_y) + alpha * lambda_y_before) / denominator
            lambda_y = lambda_y_before + delta_lambda_y
        end

        for particle_i = 1, n_particles do
            local i = _particle_i_to_data_offset(particle_i)
            local inverse_mass = data[i + _inverse_mass_offset]

            if inverse_mass > 0 then
                local correction_scale = inverse_mass * data[i + _mass_offset] / total_mass
                data[i + _x_offset] = data[i + _x_offset] + correction_scale * delta_lambda_x
                data[i + _y_offset] = data[i + _y_offset] + correction_scale * delta_lambda_y
            end
        end

        return lambda_x, lambda_y
    end

    rt.SoftBody._compute_angular_momentum = function(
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

    rt.SoftBody._enforce_angular_momentum = function(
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

    local _radix_sort;
    local _radix_bits = 8
    local _radix_size = 2^_radix_bits   -- 256 buckets
    local _radix_mask = _radix_size - 1

    do
        local _band, _rshift = bit.band, bit.rshift


        _radix_sort = function(keys, n, indices, indices_swap, counts)
            local max_key = 0
            for i = 1, n do
                indices[i] = i
                local key = keys[i]
                if key > max_key then max_key = key end
            end

            local src, dst = indices, indices_swap
            local shift = 0

            while shift < 32 and (shift == 0 or _rshift(max_key, shift) > 0) do
                for b = 0, _radix_mask do counts[b] = 0 end
                for i = 1, n do
                    local digit = _band(_rshift(keys[i], shift), _radix_mask)
                    counts[digit] = counts[digit] + 1
                end

                local sum = 0
                for b = 0, _radix_mask do
                    local c = counts[b]
                    counts[b] = sum
                    sum = sum + c
                end

                for i = 1, n do
                    local index = src[i]
                    local digit = _band(_rshift(keys[index], shift), _radix_mask)
                    local position = counts[digit] + 1
                    counts[digit] = position
                    dst[position] = index
                end

                src, dst = dst, src
                shift = shift + _radix_bits
            end

            return src
        end
    end

    _pre_solve, _post_solve,
    _compute_angular_momentum, _enforce_bending,
    _enforce_exact_distance, _enforce_maximum_distance,
    _enforce_volume, _enforce_center_of_mass,
    _enforce_segment_line_collision, _enforce_angular_momentum,
    _enforce_self_collision =
    rt.SoftBody._pre_solve,
    rt.SoftBody._post_solve,
    rt.SoftBody._compute_angular_momentum,
    rt.SoftBody._enforce_bending,
    rt.SoftBody._enforce_exact_distance,
    rt.SoftBody._enforce_maximum_distance,
    rt.SoftBody._enforce_volume,
    rt.SoftBody._enforce_center_of_mass,
    rt.SoftBody._enforce_segment_line_collision,
    rt.SoftBody._enforce_angular_momentum,
    rt.SoftBody._enforce_self_collision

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
        local anchor_alpha = get_setting("anchor_compliance") / sub_delta_sq
        local bending_alpha = get_setting("bending_compliance") / sub_delta_sq
        local collision_alpha = get_setting("collision_compliance") / sub_delta_sq
        local collision_end_cap_radius = max(get_setting("collision_end_cap_radius") or 0, 0)
        local volume_alpha = get_setting("volume_compliance") / sub_delta_sq
        local non_rotation_alpha = get_setting("non_rotation_compliance") / sub_delta_sq
        local self_collision_alpha = get_setting("self_collision_compliance") / sub_delta_sq
        local self_collision_radius_scale = max(get_setting("self_collision_radius_scale") or 1, 0) * self._contraction

        local distance_n_constraint_iterations = get_setting("distance_n_constraint_iterations") or default_n_constraint_iterations
        local anchor_n_constraint_iterations = get_setting("anchor_n_constraint_iterations") or default_n_constraint_iterations
        local bending_n_constraint_iterations = get_setting("bending_n_constraint_iterations") or default_n_constraint_iterations
        local collision_n_constraint_iterations = get_setting("collision_n_constraint_iterations") or default_n_constraint_iterations
        local volume_n_constraint_iterations = get_setting("volume_n_constraint_iterations") or default_n_constraint_iterations
        local non_rotation_n_constraint_iterations = get_setting("non_rotation_n_constraint_iterations") or default_n_constraint_iterations
        local self_collision_n_constraint_iterations = get_setting("self_collision_n_constraint_iterations") or default_n_constraint_iterations

        local stretch = self._stretch or 1
        local contraction = self._contraction
        local rest_volume = self._rest_area

        local enforce_distance = get_setting("enforce_distance")
        local enforce_bending = get_setting("enforce_bending")
            or abs(stretch - 1) > eps
        local enforce_collision = get_setting("enforce_collision") and self._use_collision
        local enforce_volume = get_setting("enforce_volume")
        local enforce_non_rotation = get_setting("enforce_non_rotation")
        local enforce_self_collision = get_setting("enforce_self_collision")

        local data = self._particles
        local n_particles = self._n_particles
        local particle_stride = _particle_data_stride

        local damping = get_setting("damping")
        local gravity = get_setting("gravity")

        local anchor_target_x, anchor_target_y = self._anchor_x, self._anchor_y
        local anchor_offset = self._anchor_offset

        local gravity_x, gravity_y = gravity * self._gravity_x, gravity * self._gravity_y
        local reverse_iteration = self._reverse_iteration

        local segments = self._collision_segments
        local collision_lambdas = self._collision_lambdas
        local n_segments = 0

        table.clear(self._collision_segments)
        table.clear(self._collision_lambdas)

        -- persistent linked-cell scratch buffers
        local cell_head = self._self_collision_cell_head
        if cell_head == nil then
            cell_head = {}
            self._self_collision_cell_head = cell_head
        end

        local edge_cell = self._self_collision_edge_cell
        if edge_cell == nil then
            edge_cell = table.new(n_particles, 0)
            self._self_collision_edge_cell = edge_cell
        end

        local edge_next = self._self_collision_edge_next
        if edge_next == nil then
            edge_next = table.new(n_particles, 0)
            self._self_collision_edge_next = edge_next
        end

        local hash_origin_x, hash_origin_y = 0, 0
        local hash_cell_size = eps
        local hash_n_rows, hash_n_columns = 1, 1
        local maximum_collision_distance =
        2 * self._max_particle_radius * self_collision_radius_scale


        if self._query ~= nil then
            local min_x, min_y, max_x, max_y = huge, huge, -huge, -huge

            for particle_i = 1, n_particles do
                local i = ((particle_i) - 1) * particle_stride + 1
                local x, y = data[i + _x_offset], data[i + _y_offset]
                local radius = data[i + _radius_offset]

                if x - radius < min_x then min_x = x - radius end
                if y - radius < min_y then min_y = y - radius end
                if x + radius > max_x then max_x = x + radius end
                if y + radius > max_y then max_y = y + radius end
            end

            self._bounds:reformat(min_x, min_y, max_x - min_x, max_y - min_y)

            n_segments = self._query:get_colliding_segments_into(
                self._bounds.x + 0.5 * self._bounds.width,
                self._bounds.y + 0.5 * self._bounds.height,
                self._bounds,
                segments
            )
        end

        for sub_step_i = 1, n_sub_steps do
            local i = 1
            for particle_i = 1, n_particles do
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
                i = i + particle_stride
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
            local anchor_lambda_x, anchor_lambda_y = 0, 0
            table.clear(self._self_collision_lambdas)

            for i = 1, n_particles * n_segments do
                collision_lambdas[i] = 0
            end

            -- switch gauss-seidel direction, prevents rotation artifacts
            reverse_iteration = not reverse_iteration
            local start_i, end_i, i_step
            if reverse_iteration then
                start_i, end_i, i_step = n_particles, 1, -1
            else
                start_i, end_i, i_step = 1, n_particles, 1
            end

            -- 1. bending
            if enforce_bending then
                for _ = 1, bending_n_constraint_iterations do
                    for particle_i = start_i, end_i, i_step do
                        local bi = ((particle_i) - 1) * particle_stride + 1 -- current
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
            end

            -- 3. distance
            if enforce_distance then
                for _ = 1, distance_n_constraint_iterations do
                    for particle_i = start_i, end_i, i_step do
                        local ai = ((particle_i) - 1) * particle_stride + 1
                        local bi = data[ai + _distance_previous_data_i_offset]

                        local ax, ay = data[ai + _x_offset], data[ai + _y_offset]
                        local bx, by = data[bi + _x_offset], data[bi + _y_offset]

                        local inverse_mass_a = data[ai + _inverse_mass_offset]
                        local inverse_mass_b = data[bi + _inverse_mass_offset]

                        local lambda_before = data[ai + _distance_lambda_offset]

                        local target_distance = data[ai + _distance_target_offset]
                            * contraction
                            * stretch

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
            end

            if enforce_volume then
                for _ = 1, volume_n_constraint_iterations do
                    self._volume_lambda = _enforce_volume(
                        data, n_particles,
                        rest_volume * contraction * contraction * stretch * stretch,
                        self._volume_gradient,
                        volume_alpha,
                        self._volume_lambda
                    )
                end
            end

            for _ = 1, anchor_n_constraint_iterations do
                anchor_lambda_x, anchor_lambda_y = _enforce_center_of_mass(
                    data, n_particles,
                    anchor_target_x, anchor_target_y,
                    anchor_alpha,
                    anchor_lambda_x, anchor_lambda_y,
                    anchor_offset
                )
            end

            if enforce_collision then
                local reach = collision_end_cap_radius + self._max_particle_radius

                for _ = 1, collision_n_constraint_iterations do
                    for segment_i = 1, n_segments do
                        local si = (segment_i - 1) * _segment_stride + 1
                        local line_ax, line_ay = segments[si + _segment_ax_offset], segments[si + _segment_ay_offset]
                        local line_bx, line_by = segments[si + _segment_bx_offset], segments[si + _segment_by_offset]
                        local nx, ny = segments[si + _segment_nx_offset], segments[si + _segment_ny_offset]
                        local length = segments[si + _segment_length_offset]
                        local tx = segments[si + _segment_tangent_x_offset]
                        local ty = segments[si + _segment_tangent_y_offset]

                        if length >= eps then
                            local px, py = nx, ny

                            for edge_i = 1, n_particles do
                                local next_i = (edge_i == n_particles) and 1 or edge_i + 1
                                local ai = ((edge_i) - 1) * particle_stride + 1
                                local bi = ((next_i) - 1) * particle_stride + 1
                                local ax, ay = data[ai + _x_offset], data[ai + _y_offset]
                                local bx, by = data[bi + _x_offset], data[bi + _y_offset]

                                -- u: along the segment, v: along its normal
                                local rax, ray = ax - line_ax, ay - line_ay
                                local rbx, rby = bx - line_ax, by - line_ay
                                local ua, ub = rax * tx + ray * ty, rbx * tx + rby * ty
                                local va, vb = rax * px + ray * py, rbx * px + rby * py
                                local lambda_i = (segment_i - 1) * n_particles + edge_i

                                if (va > reach and vb > reach)
                                    or (ua < -reach and ub < -reach)
                                    or (ua > length + reach and ub > length + reach)
                                then
                                    collision_lambdas[lambda_i] = 0
                                else
                                    local cax, cay, cbx, cby, lambda_new =
                                    _enforce_segment_line_collision(
                                        ax, ay, data[ai + _inverse_mass_offset], data[ai + _radius_offset],
                                        bx, by, data[bi + _inverse_mass_offset], data[bi + _radius_offset],
                                        line_ax, line_ay, line_bx, line_by,
                                        nx, ny,
                                        collision_end_cap_radius, collision_alpha,
                                        collision_lambdas[lambda_i] or 0,
                                        length, tx, ty, px, py
                                    )
                                    data[ai + _x_offset], data[ai + _y_offset] = ax + cax, ay + cay
                                    data[bi + _x_offset], data[bi + _y_offset] = bx + cbx, by + cby
                                    collision_lambdas[lambda_i] = lambda_new
                                end
                            end
                        end
                    end
                end
            end

            if enforce_non_rotation then
                for _ = 1, non_rotation_n_constraint_iterations do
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
            end

            if enforce_self_collision then
                local self_collision_lambdas = self._self_collision_lambdas
                local min_x, min_y = huge, huge
                local max_x, max_y = -huge, -huge
                local max_edge_length_sq = 0

                -- hash edge midpoints. this permits a tighter cell width than hashing
                -- edge start vertices while retaining a complete 3x3 neighborhood.
                for edge_i = 1, n_particles do
                    local next_i = (edge_i == n_particles) and 1 or edge_i + 1
                    local ai = ((edge_i) - 1) * particle_stride + 1
                    local bi = ((next_i) - 1) * particle_stride + 1

                    local ax, ay = data[ai + _x_offset], data[ai + _y_offset]
                    local bx, by = data[bi + _x_offset], data[bi + _y_offset]
                    local midpoint_x = 0.5 * (ax + bx)
                    local midpoint_y = 0.5 * (ay + by)

                    min_x = min(min_x, midpoint_x)
                    min_y = min(min_y, midpoint_y)
                    max_x = max(max_x, midpoint_x)
                    max_y = max(max_y, midpoint_y)

                    local dx, dy = bx - ax, by - ay
                    max_edge_length_sq = max(max_edge_length_sq, dx * dx + dy * dy)
                end

                local max_edge_length = sqrt(max_edge_length_sq)
                hash_cell_size = max(max_edge_length + maximum_collision_distance, eps)

                hash_origin_x, hash_origin_y = min_x, min_y
                hash_n_columns = max(1, floor((max_x - min_x) / hash_cell_size) + 1)
                hash_n_rows = max(1, floor((max_y - min_y) / hash_cell_size) + 1)

                table.clear(cell_head)

                for edge_i = 1, n_particles do
                    local next_i = (edge_i == n_particles) and 1 or edge_i + 1
                    local ai = ((edge_i) - 1) * particle_stride + 1
                    local bi = ((next_i) - 1) * particle_stride + 1

                    local midpoint_x = 0.5 * (data[ai + _x_offset] + data[bi + _x_offset])
                    local midpoint_y = 0.5 * (data[ai + _y_offset] + data[bi + _y_offset])

                    local column = floor((midpoint_x - hash_origin_x) / hash_cell_size)
                    local row = floor((midpoint_y - hash_origin_y) / hash_cell_size)

                    if column < 0 then
                        column = 0
                    elseif column >= hash_n_columns then
                        column = hash_n_columns - 1
                    end

                    if row < 0 then
                        row = 0
                    elseif row >= hash_n_rows then
                        row = hash_n_rows - 1
                    end

                    local cell_i = row * hash_n_columns + column + 1
                    edge_cell[edge_i] = cell_i

                    -- prepend the edge to its cell's linked list
                    edge_next[edge_i] = cell_head[cell_i] or 0
                    cell_head[cell_i] = edge_i
                end

                for _ = 1, self_collision_n_constraint_iterations do
                    for edge_a_i = 1, n_particles do
                        local edge_a_next_i = (edge_a_i == n_particles) and 1 or edge_a_i + 1
                        local ai = ((edge_a_i) - 1) * particle_stride + 1
                        local bi = ((edge_a_next_i) - 1) * particle_stride + 1

                        local center_cell_i = edge_cell[edge_a_i]
                        local center_row = floor((center_cell_i - 1) / hash_n_columns)
                        local center_column = (center_cell_i - 1) % hash_n_columns

                        for row_offset = -1, 1 do
                            local row = center_row + row_offset

                            if row >= 0 and row < hash_n_rows then
                                for column_offset = -1, 1 do
                                    local column = center_column + column_offset

                                    if column >= 0 and column < hash_n_columns then
                                        local neighbor_cell_i = row * hash_n_columns + column + 1
                                        local edge_b_i = cell_head[neighbor_cell_i] or 0

                                        while edge_b_i ~= 0 do
                                            local next_edge_b_i = edge_next[edge_b_i]

                                            -- retain the original adjacency exclusions
                                            if edge_b_i > edge_a_i + 1
                                                and not (edge_a_i == 1 and edge_b_i == n_particles) then

                                                local edge_b_next_i =
                                                (edge_b_i == n_particles) and 1 or edge_b_i + 1

                                                local ci = ((edge_b_i) - 1) * particle_stride + 1
                                                local di = ((edge_b_next_i) - 1) * particle_stride + 1

                                                -- read current positions here: earlier pair corrections
                                                -- in this iteration may already have moved either edge.
                                                local ax, ay = data[ai + _x_offset], data[ai + _y_offset]
                                                local bx, by = data[bi + _x_offset], data[bi + _y_offset]
                                                local cx, cy = data[ci + _x_offset], data[ci + _y_offset]
                                                local dx, dy = data[di + _x_offset], data[di + _y_offset]

                                                local a_min_x = min(ax, bx)
                                                local a_max_x = max(ax, bx)
                                                local a_min_y = min(ay, by)
                                                local a_max_y = max(ay, by)

                                                local b_min_x = min(cx, dx)
                                                local b_max_x = max(cx, dx)
                                                local b_min_y = min(cy, dy)
                                                local b_max_y = max(cy, dy)

                                                -- reject pairs whose segment AABBs are farther apart
                                                -- than the largest possible particle-radius sum.
                                                local separated =
                                                a_max_x < b_min_x - maximum_collision_distance
                                                    or b_max_x < a_min_x - maximum_collision_distance
                                                    or a_max_y < b_min_y - maximum_collision_distance
                                                    or b_max_y < a_min_y - maximum_collision_distance

                                                if not separated then
                                                    local lambda_i = (edge_a_i - 1) * n_particles + edge_b_i

                                                    local correction_ax, correction_ay,
                                                    correction_bx, correction_by,
                                                    correction_cx, correction_cy,
                                                    correction_dx, correction_dy,
                                                    lambda_new = _enforce_self_collision(
                                                        ax, ay,
                                                        data[ai + _inverse_mass_offset], data[ai + _radius_offset],
                                                        bx, by,
                                                        data[bi + _inverse_mass_offset], data[bi + _radius_offset],
                                                        cx, cy,
                                                        data[ci + _inverse_mass_offset], data[ci + _radius_offset],
                                                        dx, dy,
                                                        data[di + _inverse_mass_offset], data[di + _radius_offset],
                                                        self_collision_radius_scale,
                                                        self_collision_alpha,
                                                        self_collision_lambdas[lambda_i] or 0
                                                    )

                                                    data[ai + _x_offset] = data[ai + _x_offset] + correction_ax
                                                    data[ai + _y_offset] = data[ai + _y_offset] + correction_ay
                                                    data[bi + _x_offset] = data[bi + _x_offset] + correction_bx
                                                    data[bi + _y_offset] = data[bi + _y_offset] + correction_by
                                                    data[ci + _x_offset] = data[ci + _x_offset] + correction_cx
                                                    data[ci + _y_offset] = data[ci + _y_offset] + correction_cy
                                                    data[di + _x_offset] = data[di + _x_offset] + correction_dx
                                                    data[di + _y_offset] = data[di + _y_offset] + correction_dy

                                                    self_collision_lambdas[lambda_i] = lambda_new
                                                end
                                            end

                                            edge_b_i = next_edge_b_i
                                        end
                                    end
                                end
                            end
                        end
                    end
                end
            end

            -- post-solve: velocities now include the collision response
            local i = 1
            for particle_i = 1, n_particles do
                local velocity_x, velocity_y = _post_solve(
                    data[i + _x_offset],
                    data[i + _y_offset],
                    data[i + _previous_x_offset],
                    data[i + _previous_y_offset],
                    damping,
                    sub_delta
                )

                data[i + _velocity_x_offset] = velocity_x
                data[i + _velocity_y_offset] = velocity_y
                i = i + particle_stride
            end
        end -- n_sub_steps

        local min_x, min_y, max_x, max_y = huge, huge, -huge, -huge
        for particle_i = 1, n_particles do
            local i = ((particle_i) - 1) * particle_stride + 1
            local x, y = data[i + _x_offset], data[i + _y_offset]
            min_x = min(min_x, x)
            min_y = min(min_y, y)
            max_x = max(max_x, x)
            max_y = max(max_y, y)
        end

        self._bounds:reformat(min_x, min_y, max_x - min_x, max_y - min_y)

        self._reverse_iteration = reverse_iteration
        self._mesh_update_needed = true

        return self
    end
end -- update
