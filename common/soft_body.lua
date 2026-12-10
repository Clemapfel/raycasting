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

        non_rotation_compliance = 1e-7,
        enforce_non_rotation = false,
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
    --love.graphics.line(self._mesh_draw_contour:get_vertices())
    love.graphics.setLineJoin("none")

    for i = 1, self._mesh_draw_contour:get_n_vertices() do
        local x, y = self._mesh_draw_contour:get_vertex(i)
        local x2, y2 = self._mesh_draw_contour:get_vertex(math.wrap(i + 1, self._mesh_draw_contour:get_n_vertices()))

        rt.LCHA(0.8, 1, i / self._mesh_draw_contour:get_n_vertices()):bind()
        --love.graphics.circle("line", x, y, math.is_even(i) and 4 or 8)
        love.graphics.line(x, y, x2, y2)
    end

    love.graphics.pop()
end

--- @brief
function rt.SoftBody:draw()
    self:draw_base()
    self:draw_outline()
end

--- @brief
function rt.SoftBody:set_contour_query(query)
    meta.typecheck(query, ow.VisibilityQuery)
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
    self._mesh_draw_contour = rt.Spline(draw_points):discretize()
end

do -- update
    local sqrt = math.sqrt
    local max = math.max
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

    local _sweep_circle_against_segment = function(
        previous_x, previous_y,
        position_x, position_y,
        radius,
        ax, ay, bx, by,
        normal_x, normal_y
    )
        local edge_x, edge_y = bx - ax, by - ay
        local edge_length_sq = edge_x * edge_x + edge_y * edge_y

        local start_contact_x, start_contact_y
        if edge_length_sq < eps * eps then
            start_contact_x, start_contact_y = ax, ay
        else
            local start_t = clamp(
                dot(previous_x - ax, previous_y - ay, edge_x, edge_y) / edge_length_sq,
                0, 1
            )
            start_contact_x = ax + start_t * edge_x
            start_contact_y = ay + start_t * edge_y
        end

        local start_dx = previous_x - start_contact_x
        local start_dy = previous_y - start_contact_y
        local start_distance = magnitude(start_dx, start_dy)

        -- If the previous position was already embedded (for example, because
        -- the segment just became visible), choose its current side and use
        -- that side's capsule surface as the start of the sweep. This prevents
        -- an embedded particle from escaping through the opposite side.
        local sweep_start_x, sweep_start_y = previous_x, previous_y
        local was_embedded = start_distance < radius - eps
        if was_embedded then
            local start_nx, start_ny
            if start_distance > eps then
                start_nx, start_ny = start_dx / start_distance, start_dy / start_distance
            else
                local normal_length = magnitude(normal_x, normal_y)
                if normal_length > eps then
                    start_nx, start_ny = normal_x / normal_length, normal_y / normal_length
                elseif edge_length_sq >= eps * eps then
                    local inverse_edge_length = 1 / sqrt(edge_length_sq)
                    start_nx = -edge_y * inverse_edge_length
                    start_ny = edge_x * inverse_edge_length
                else
                    start_nx, start_ny = 1, 0
                end
            end

            sweep_start_x = start_contact_x + radius * start_nx
            sweep_start_y = start_contact_y + radius * start_ny
        end

        local move_x = position_x - sweep_start_x
        local move_y = position_y - sweep_start_y
        local move_length_sq = move_x * move_x + move_y * move_y

        if move_length_sq < eps * eps then
            if was_embedded then
                return sweep_start_x - position_x, sweep_start_y - position_y
            end
            return nil
        end

        local first_t = huge
        local hit_nx, hit_ny = nil, nil

        -- Test the two flat sides of the segment capsule.
        if edge_length_sq >= eps * eps then
            local edge_length = sqrt(edge_length_sq)
            local tangent_x = edge_x / edge_length
            local tangent_y = edge_y / edge_length
            local base_nx = -tangent_y
            local base_ny = tangent_x

            local start_signed_distance = dot(
                sweep_start_x - ax, sweep_start_y - ay,
                base_nx, base_ny
            )
            local end_signed_distance = dot(
                position_x - ax, position_y - ay,
                base_nx, base_ny
            )

            for side = -1, 1, 2 do
                local start_side_distance = side * start_signed_distance
                local end_side_distance = side * end_signed_distance

                if start_side_distance >= radius - eps
                    and end_side_distance <= radius + eps
                    and end_side_distance < start_side_distance - eps
                then
                    local t = (start_side_distance - radius)
                        / (start_side_distance - end_side_distance)

                    if t >= -eps and t <= 1 + eps then
                        t = clamp(t, 0, 1)
                        local hit_x = sweep_start_x + t * move_x
                        local hit_y = sweep_start_y + t * move_y
                        local along_edge = dot(
                            hit_x - ax, hit_y - ay,
                            tangent_x, tangent_y
                        )

                        if along_edge >= -eps and along_edge <= edge_length + eps
                            and t < first_t
                        then
                            first_t = t
                            hit_nx = side * base_nx
                            hit_ny = side * base_ny
                        end
                    end
                end
            end
        end

        -- Test the circular caps at both segment endpoints. This also handles
        -- degenerate (zero-length) segments.
        for endpoint_i = 1, 2 do
            local center_x, center_y = ax, ay
            if endpoint_i == 2 then
                center_x, center_y = bx, by
            end

            local offset_x = sweep_start_x - center_x
            local offset_y = sweep_start_y - center_y
            local c = offset_x * offset_x + offset_y * offset_y - radius * radius
            local b = 2 * (offset_x * move_x + offset_y * move_y)
            local discriminant = b * b - 4 * move_length_sq * c

            if discriminant >= -eps then
                discriminant = max(discriminant, 0)
                local t = (-b - sqrt(discriminant)) / (2 * move_length_sq)

                if t >= -eps and t <= 1 + eps then
                    t = clamp(t, 0, 1)
                    local hit_x = sweep_start_x + t * move_x
                    local hit_y = sweep_start_y + t * move_y
                    local nx = hit_x - center_x
                    local ny = hit_y - center_y
                    local normal_length = magnitude(nx, ny)

                    if normal_length > eps then
                        nx, ny = nx / normal_length, ny / normal_length
                        local inward_speed = move_x * nx + move_y * ny

                        if inward_speed < -eps and t < first_t then
                            first_t = t
                            hit_nx, hit_ny = nx, ny
                        end
                    end
                end
            end
        end

        if hit_nx == nil then
            return nil
        end

        -- Stop the inward component of the remaining movement, retaining
        -- tangential motion so particles can slide along the segment.
        local hit_x = sweep_start_x + first_t * move_x
        local hit_y = sweep_start_y + first_t * move_y
        local remaining_x = position_x - hit_x
        local remaining_y = position_y - hit_y
        local inward = remaining_x * hit_nx + remaining_y * hit_ny

        if inward < 0 then
            remaining_x = remaining_x - inward * hit_nx
            remaining_y = remaining_y - inward * hit_ny
        end

        local corrected_x = hit_x + remaining_x
        local corrected_y = hit_y + remaining_y

        -- Curved endpoint contacts can move slightly into the cap when
        -- projected tangentially. Re-project the result onto the capsule.
        local contact_x, contact_y
        if edge_length_sq < eps * eps then
            contact_x, contact_y = ax, ay
        else
            local t = clamp(
                dot(corrected_x - ax, corrected_y - ay, edge_x, edge_y) / edge_length_sq,
                0, 1
            )
            contact_x = ax + t * edge_x
            contact_y = ay + t * edge_y
        end

        local dx = corrected_x - contact_x
        local dy = corrected_y - contact_y
        local distance = magnitude(dx, dy)
        if distance < radius then
            if distance > eps then
                dx, dy = dx / distance, dy / distance
            else
                dx, dy = hit_nx, hit_ny
            end
            corrected_x = contact_x + radius * dx
            corrected_y = contact_y + radius * dy
        end

        return corrected_x - position_x, corrected_y - position_y
    end

    local _enforce_line_segment_collision = function(
        position_x, position_y, inverse_mass,
        radius,
        ax, ay, bx, by,
        normal_x, normal_y,
        alpha,
        lambda_before,
        previous_x, previous_y
    )
        lambda_before = lambda_before or 0

        if inverse_mass <= 0 then
            return 0, 0, lambda_before
        end

        -- The final position may already be beyond the segment, in which
        -- case a positional overlap test alone cannot detect the crossing.
        if previous_x ~= nil and previous_y ~= nil then
            local correction_x, correction_y = _sweep_circle_against_segment(
                previous_x, previous_y,
                position_x, position_y,
                radius,
                ax, ay, bx, by,
                normal_x, normal_y
            )

            if correction_x ~= nil then
                return correction_x, correction_y, 0
            end
        end

        local edge_x, edge_y = bx - ax, by - ay
        local edge_length_sq = edge_x * edge_x + edge_y * edge_y

        -- Find the closest point on the finite segment.
        local contact_x, contact_y

        if edge_length_sq < eps * eps then
            -- Degenerate segment: treat as a point.
            contact_x, contact_y = ax, ay
        else
            local rel_x = position_x - ax
            local rel_y = position_y - ay

            local t = dot(
                rel_x, rel_y,
                edge_x, edge_y
            ) / edge_length_sq

            t = clamp(t, 0, 1)

            contact_x = ax + t * edge_x
            contact_y = ay + t * edge_y
        end

        -- Vector from closest point to particle.
        local dx = position_x - contact_x
        local dy = position_y - contact_y

        local distance = magnitude(dx, dy)

        -- Calculate the contact normal.
        local contact_nx, contact_ny

        if distance > eps then
            contact_nx = dx / distance
            contact_ny = dy / distance
        else
            -- Particle is exactly on the segment.
            local normal_length = magnitude(normal_x, normal_y)

            if normal_length > eps then
                contact_nx = normal_x / normal_length
                contact_ny = normal_y / normal_length
            elseif edge_length_sq > eps * eps then
                local inverse_edge_length = 1 / sqrt(edge_length_sq)

                contact_nx = -edge_y * inverse_edge_length
                contact_ny = edge_x * inverse_edge_length
            else
                contact_nx, contact_ny = 1, 0
            end
        end

        -- Capsule collision constraint: C >= 0.
        local constraint = distance - radius

        -- XPBD inequality constraint.
        local denominator = inverse_mass + alpha

        if denominator < eps then
            return 0, 0, lambda_before
        end

        local delta_lambda =
        -(constraint + alpha * lambda_before) / denominator

        -- Unilateral constraint: lambda >= 0.
        local lambda_new = max(lambda_before + delta_lambda, 0)

        delta_lambda = lambda_new - lambda_before

        -- Position correction.
        local correction_x = inverse_mass * delta_lambda * contact_nx
        local correction_y = inverse_mass * delta_lambda * contact_ny

        local normal_length = magnitude(normal_x, normal_y)

        if normal_length > eps then
            local nx = normal_x / normal_length
            local ny = normal_y / normal_length

            -- Tangential direction (left/right).
            local tx, ty = -ny, nx

            -- Decompose correction.
            local normal_amount = dot(correction_x, correction_y, nx, ny)
            local tangent_amount = dot(correction_x, correction_y, tx, ty)

            -- Absolutely prohibit movement against the normal.
            normal_amount = max(0, normal_amount)

            -- Reconstruct correction.
            correction_x = tangent_amount * tx + normal_amount * nx
            correction_y = tangent_amount * ty + normal_amount * ny
        end

        -- Limit correction to radius.
        local correction_length = magnitude(correction_x, correction_y)

        if correction_length > radius then
            local scale = radius / correction_length
            correction_x = correction_x * scale
            correction_y = correction_y * scale
        end

        return correction_x, correction_y, lambda_new
    end

    local _enforce_line_segment_collision = function(
        position_x, position_y, inverse_mass,
        radius,
        ax, ay, bx, by,
        normal_x, normal_y,
        alpha,
        lambda_before
    )
        if inverse_mass <= 0 then
            return 0, 0, lambda_before
        end

        local edge_x, edge_y = bx - ax, by - ay
        local edge_length_sq = edge_x * edge_x + edge_y * edge_y

        if edge_length_sq < eps * eps then
            return 0, 0, lambda_before
        end

        local edge_length = sqrt(edge_length_sq)

        -- Segment tangent
        local tangent_x = edge_x / edge_length
        local tangent_y = edge_y / edge_length

        -- Normalize and orthogonalize the contact normal.
        -- This prevents accidental tangential components.
        local normal_length = magnitude(normal_x, normal_y)

        if normal_length < eps then
            return 0, 0, lambda_before
        end

        normal_x = normal_x / normal_length
        normal_y = normal_y / normal_length

        local normal_tangent = dot(normal_x, normal_y, tangent_x, tangent_y)

        normal_x = normal_x - normal_tangent * tangent_x
        normal_y = normal_y - normal_tangent * tangent_y

        normal_length = magnitude(normal_x, normal_y)

        if normal_length < eps then
            return 0, 0, lambda_before
        end

        normal_x = normal_x / normal_length
        normal_y = normal_y / normal_length

        -- Position relative to segment start
        local rel_x = position_x - ax
        local rel_y = position_y - ay

        -- Projection along the segment, in world units
        local along = dot(rel_x, rel_y, tangent_x, tangent_y)

        -- Find the contact point.
        -- Endpoints have a limited influence region of radius.
        local contact_x, contact_y

        if along < 0 then
            -- Before the first endpoint
            if along < -radius then
                return 0, 0, lambda_before
            end

            contact_x, contact_y = ax, ay

        elseif along > edge_length then
            -- Beyond the second endpoint
            if along - edge_length > radius then
                return 0, 0, lambda_before
            end

            contact_x, contact_y = bx, by

        else
            -- Segment interior
            contact_x = ax + along * tangent_x
            contact_y = ay + along * tangent_y
        end

        -- Always use the segment normal.
        -- Never derive the contact normal from the endpoint-to-particle vector.
        local contact_dx = position_x - contact_x
        local contact_dy = position_y - contact_y

        local constraint =
        dot(contact_dx, contact_dy, normal_x, normal_y) - radius

        -- Inequality constraint: C >= 0
        if constraint >= 0 then
            return 0, 0, lambda_before
        end

        local denominator = inverse_mass + alpha

        if denominator < eps then
            return 0, 0, lambda_before
        end

        -- XPBD inequality constraint
        local delta_lambda =
        -(constraint + alpha * lambda_before) / denominator

        local lambda_new = math.max(lambda_before + delta_lambda, 0)

        delta_lambda = lambda_new - lambda_before

        -- Correction strictly along the contact normal
        return
        inverse_mass * delta_lambda * normal_x,
        inverse_mass * delta_lambda * normal_y,
        lambda_new
    end

    local _enforce_circle_collision = function(
        position_x, position_y,
        inverse_mass,
        radius,
        circle_x, circle_y, circle_radius,
        alpha,
        lambda_before
    )
        if inverse_mass <= 0 then
            return 0, 0, lambda_before, 0, 0
        end

        local dx = position_x - circle_x
        local dy = position_y - circle_y
        local distance = magnitude(dx, dy)

        -- contact normal points from the circle center toward the particle
        local contact_nx, contact_ny
        if distance > eps then
            contact_nx, contact_ny = dx / distance, dy / distance
        else
            -- particle exactly at center: pick an arbitrary but stable direction
            contact_nx, contact_ny = 1, 0
        end

        -- C(x) = |x - c| - (r_particle + r_circle) >= 0
        local constraint = distance - (radius + circle_radius)
        if constraint >= 0 then
            return 0, 0, lambda_before, 0, 0
        end

        local denominator = inverse_mass + alpha
        if denominator < eps then
            return 0, 0, lambda_before, 0, 0
        end

        local delta_lambda = -(constraint + alpha * lambda_before) / denominator
        local lambda_new = math.max(lambda_before + delta_lambda, 0)
        delta_lambda = lambda_new - lambda_before

        local correction_x = inverse_mass * delta_lambda * contact_nx
        local correction_y = inverse_mass * delta_lambda * contact_ny

        return correction_x, correction_y, lambda_new, contact_nx, contact_ny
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

            for segment_data in values(self._query:get_visible_segments(
                self._bounds.x + 0.5 * self._bounds.width,
                self._bounds.y + 0.5 * self._bounds.height,
                self._bounds
            )) do
                local ax, ay, bx, by = segment_data.ax, segment_data.ay, segment_data.bx, segment_data.by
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
                if enforce_collision then
                    -- collision first, shape should have priority
                    if collision_n_iterations_done < collision_n_constraint_iterations then
                        for segment_i = 1, n_segments do
                            local si = _segment_i_to_data_offset(segment_i)

                            local ax, ay, bx, by, nx, ny =
                            segments[si + _segment_ax_offset],
                            segments[si + _segment_ay_offset],
                            segments[si + _segment_bx_offset],
                            segments[si + _segment_by_offset],
                            segments[si + _segment_nx_offset],
                            segments[si + _segment_ny_offset]

                            for particle_i = 1, n_particles do
                                local i = _particle_i_to_data_offset(particle_i)

                                local x, y = data[i + _x_offset], data[i + _y_offset]
                                local radius = data[i + _radius_offset]

                                local lambda_i = _get_segment_lambda_i(
                                    particle_i, segment_i, n_particles
                                )

                                local lambda = segment_lambdas[lambda_i] or 0
                                local correction_x, correction_y, new_lambda =
                                _enforce_line_segment_collision(
                                    x, y,
                                    data[i + _inverse_mass_offset],
                                    radius,
                                    ax, ay, bx, by,
                                    nx, ny,
                                    collision_alpha,
                                    lambda,
                                    data[i + _previous_x_offset],
                                    data[i + _previous_y_offset]
                                )

                                data[i + _x_offset] = x + correction_x
                                data[i + _y_offset] = y + correction_y

                                segment_lambdas[lambda_i] = new_lambda
                            end
                        end
                    end
                    collision_n_iterations_done = collision_n_iterations_done + 1
                end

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
    rt.SoftBody._enforce_line_segment_collision = _enforce_line_segment_collision
    rt.SoftBody._enforce_circle_collision = _enforce_circle_collision
    rt.SoftBody._post_solve = _post_solve
end -- update