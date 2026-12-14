--- @class rt.Polyline
rt.Polyline = meta.class("Polyline")

--- @enum rt.PolylineWinding
rt.PolylineWinding = {
    CLOCKWISE = true,
    COUNTERCLOCKWISE = false
}

-- distance below which first and last vertex count as the same point
local _closure_tolerance = 1

local function _remove_duplicate_vertices(vertices)
    local out = {}
    for i = 1, #vertices, 2 do
        local x, y = vertices[i], vertices[i + 1]
        local n = #out

        if n == 0 or math.distance(out[n - 1], out[n], x, y) > math.eps then
            out[#out + 1] = x
            out[#out + 1] = y
        end
    end

    if #out >= 4 and math.distance(out[1], out[2], out[#out - 1], out[#out]) <= math.eps then
        out[#out] = nil
        out[#out] = nil
    end

    return out
end

local function _get_unique_vertices(vertices)
    local n = #vertices / 2
    local is_closed = n > 1
        and math.distance(vertices[1], vertices[2], vertices[#vertices - 1], vertices[#vertices]) <= _closure_tolerance

    if is_closed then
        n = n - 1 -- omit the repeated closing vertex
    end

    local out = {}
    for i = 1, n do
        local j = (i - 1) * 2 + 1
        out[#out + 1] = vertices[j]
        out[#out + 1] = vertices[j + 1]
    end

    return _remove_duplicate_vertices(out), is_closed
end

--- @brief
function rt.Polyline:instantiate(first, ...)
    local vertices
    if meta.is_table(first) then
        meta.typecheck(first, mt.Table, select(1, ...), mt.Nil)
        if meta.isa(first, rt.Polyline) then
            vertices = first:get_vertices()
        else
            vertices = first
        end
    else
        vertices = { first, ... }
        local n = select("#", ...)
        for i = 1, n do
            meta.typecheck_arg_i(select(i, ...), mt.Number, i + 1)
        end
    end

    rt.assert(#vertices % 2 == 0, "In rt.Polyline: number of vertices is not a multiple of 2")
    self.vertices = vertices
end

function rt.Polyline:clone()
    return rt.Polyline(table.deepcopy(self.vertices))
end

do
    local _radius_to_n_vertices = function(rx, ry)
        -- cf. https://github.com/love2d/love/blob/5670df13b6980afd025cd7e7d442a24499bf86a7/src/modules/graphics/Graphics.cpp#L2419C1-L2423C2
        if ry == nil then ry = rx end
        return math.max(8, math.floor(math.sqrt(((rx + ry) / 2) * 20.0)))
    end

    --- @brief
    function rt.PolylineCircle(x, y, x_radius, n_vertices)
        meta.typecheck(x, mt.Number, y, mt.Number, x_radius, mt.Number, n_vertices, mt.Number)
        return rt.PolylineEllipse(x, y, x_radius, x_radius, n_vertices)
    end

    --- @brief
    function rt.PolylineEllipse(x, y, x_radius, y_radius, n_vertices)
        meta.typecheck(x, mt.Number, y, mt.Number, x_radius, mt.Number, y_radius, mt.Number, n_vertices, mt.Number)
        if n_vertices == nil then n_vertices = _radius_to_n_vertices(x_radius, y_radius) end

        local data = {}
        for i = 1, n_vertices do
            local angle = (i - 1) / n_vertices * math.tau
            table.insert(data, x + math.cos(angle) * x_radius)
            table.insert(data, y + math.sin(angle) * y_radius)
        end
        return rt.Polyline(data)
    end

    --- @brief
    --- @param x Number top left x
    --- @param y Number top left y
    --- @param width Number
    --- @param height Number
    function rt.PolylineRectangle(x, y, width, height)
        meta.typecheck(x, mt.Number, y, mt.Number, width, mt.Number, height, mt.Number)
        return rt.Polyline({
            x,         y,
            x + width, y,
            x + width, y + height,
            x,         y + height
        })
    end

    --- @brief
    --- @param x Number center x
    --- @param y Number center y
    --- @param radius Number distance from center to each vertex
    --- @param n Number number of vertices (>= 3)
    function rt.PolylinePolygon(x, y, radius, n)
        meta.typecheck(x, mt.Number, y, mt.Number, radius, mt.Number, n, mt.Number)
        assert(n >= 3, "In rt.PolylinePolygon: n must be at least 3")

        local data = {}
        local offset = -0.5 * math.pi -- first vertex directly above center
        for i = 1, n do
            local angle = offset + (i - 1) / n * math.tau
            table.insert(data, x + math.cos(angle) * radius)
            table.insert(data, y + math.sin(angle) * radius)
        end
        return rt.Polyline(data)
    end
end

--- @brief
function rt.Polyline:get_vertices()
    return self.vertices
end

--- @brief
function rt.Polyline:draw()
    love.graphics.line(self.vertices)
end

do
    local function collect(vertices, i, n, index, ...)
        local j = index * 2
        assert(
            type(index) == "number" and index >= 1 and j <= #vertices,
            "In rt.Polyline.at: index `" .. tostring(index) .. "` out of bounds for polyline with `" .. tostring(#vertices / 2) .. "` vertices"
        )

        if i == n then
            return vertices[j - 1], vertices[j]
        end
        return vertices[j - 1], vertices[j], collect(vertices, i + 1, n, ...)
    end

    --- @brief get node position component at index
    function rt.Polyline:get_vertex(...)
        local n = select("#", ...)
        if n == 0 then return end
        return collect(self.vertices, 1, n, ...)
    end
end

--- @brief
function rt.Polyline:set_vertices(first, ...)
    if meta.is_table(first) then
        meta.typecheck(first, mt.Table, select(1, ...), mt.Nil)
        self.vertices = first
    else
        meta.typecheck_arg_i(first, mt.Number, 1)
        for i = 1, select("#", ...) do
            meta.typecheck_arg_i(select(i, ...), mt.Number, i + 1)
        end
        self.vertices = { first, ... }
    end
    return self
end

--- @brief
function rt.Polyline:get_is_closed()
    local data = self.vertices
    local n = #data
    if n < 4 then return false end
    return math.distance(data[1], data[2], data[n - 1], data[n]) <= _closure_tolerance
end

--- @brief
function rt.Polyline:close()
    local data = self.vertices
    local n = #data
    if n < 4 then return self end

    local first_x, first_y = data[1], data[2]
    local last_x, last_y = data[n - 1], data[n]
    if math.distance(last_x, last_y, first_x, first_y) > _closure_tolerance then
        table.insert(data, first_x)
        table.insert(data, first_y)
    end
    return self
end

--- @brief
function rt.Polyline:get_n_vertices()
    local n = #self.vertices / 2
    if self:get_is_closed() then
        n = n - 1
    end
    return n
end

--- @brief
function rt.Polyline:get_vertex(index)
    meta.typecheck(index, mt.Number)

    local n = self:get_n_vertices()
    rt.assert(index >= 1 and index <= n, "In rt.Polyline.get_vertex: index out of range")

    local i = (index - 1) * 2 + 1
    local data = self.vertices
    return data[i + 0], data[i + 1]
end

--- @brief
function rt.Polyline:get_edge(index)
    meta.typecheck(index, mt.Number)

    local n = self:get_n_vertices()
    rt.assert(index >= 1 and index <= n, "In rt.Polyline.get_edge: index out of range")

    local next_index = index % n + 1 -- closed contour
    local ai = (index - 1) * 2 + 1
    local bi = (next_index - 1) * 2 + 1
    local data = self.vertices

    return data[ai + 0], data[ai + 1], data[bi + 0], data[bi + 1]
end

function rt.Polyline:get_n_edges()
    local n = self:get_n_vertices()
    if self:get_is_closed() then
        return n
    end
    return math.max(0, n - 1)
end

--- @brief
function rt.Polyline:translate(x, y)
    meta.typecheck(x, mt.Number, y, mt.Number)
    local data = self.vertices
    for i = 1, #data, 2 do
        data[i + 0] = data[i + 0] + x
        data[i + 1] = data[i + 1] + y
    end
    return self
end

--- @brief
function rt.Polyline:draw()
    local data = self.vertices
    local n = #data
    if n < 4 then return self end

    for i = 1, n - 2, 2 do
        love.graphics.line(data[i + 0], data[i + 1], data[i + 2], data[i + 3])
    end
    love.graphics.line(data[n - 1], data[n - 0], data[1], data[2])

    return self
end

local _hash = function(segment)
    local x1, y1, x2, y2 = math.floor(segment[1]), math.floor(segment[2]), math.floor(segment[3]), math.floor(segment[4])
    if x1 < x2 or (x1 == x2 and y1 < y2) then -- swap so point order does not matter
        x1, y1, x2, y2 = x2, y2, x1, y1
    end
    return tostring(x1) .. "," .. tostring(y1) .. "," .. tostring(x2) .. "," .. tostring(y2)
end

--- @brief
function rt.Polyline:create_from_tris(tris, close_loop)
    if close_loop == nil then close_loop = true end
    local segments = {}
    for tri in values(tris) do
        for segment in range(
            {tri[1], tri[2], tri[3], tri[4]},
            {tri[3], tri[4], tri[5], tri[6]},
            {tri[1], tri[2], tri[5], tri[6]}
        ) do
            table.insert(segments, segment)
        end
    end

    -- filter so only outer segments remain
    local hash_to_points = {}
    local tuples = {}
    for segment in values(segments) do
        local hash = _hash(segment)
        hash_to_points[hash] = segment
        tuples[hash] = (tuples[hash] or 0) + 1
    end

    local outline = {}
    for hash, count in pairs(tuples) do
        if count == 1 then
            table.insert(outline, hash_to_points[hash])
        end
    end

    if #outline == 0 then
        self.vertices = {}
        return self
    end

    -- link segments so they are ordered
    local function points_equal(x1, y1, x2, y2)
        return math.abs(x1 - x2) < 1e-6 and math.abs(y1 - y2) < 1e-6
    end

    local ordered = { outline[1] }
    table.remove(outline, 1)

    while #outline > 0 do
        local last = ordered[#ordered]
        local x2, y2 = last[3], last[4]
        local found = false

        for i, segment in ipairs(outline) do
            local sx1, sy1, sx2, sy2 = segment[1], segment[2], segment[3], segment[4]
            if points_equal(x2, y2, sx1, sy1) then
                table.insert(ordered, segment)
                table.remove(outline, i)
                found = true
                break
            elseif points_equal(x2, y2, sx2, sy2) then
                -- reverse the segment
                table.insert(ordered, { sx2, sy2, sx1, sy1 })
                table.remove(outline, i)
                found = true
                break
            end
        end

        if not found then -- degenerate contour with duplicate segments
            rt.warning("In rt.Polyline.create_from_tris: contour has duplicate edges")
            break
        end
    end

    local vertices = {}
    for segment in values(ordered) do
        table.insert(vertices, segment[1])
        table.insert(vertices, segment[2])
    end

    self.vertices = vertices
    return self
end

--- @brief
--- @param segment_length Number
function rt.Polyline:subdivide(segment_length)
    meta.typecheck(segment_length, mt.Number)
    rt.assert(segment_length > math.eps, "In rt.Polyline.subdivide: segment length must be positive")

    local contour, is_closed = _get_unique_vertices(self.vertices)
    local n = #contour / 2
    local out = {}
    local remainder = 0

    if n == 0 then
        self.vertices = out
        return self
    end

    for i = 1, n do
        local j = (i - 1) * 2 + 1
        local next_j = (i % n) * 2 + 1
        local x1, y1 = contour[j], contour[j + 1]
        local x2, y2 = contour[next_j], contour[next_j + 1]

        out[#out + 1] = x1
        out[#out + 1] = y1

        local dx, dy = x2 - x1, y2 - y1
        local edge_length = math.magnitude(dx, dy)
        local distance = segment_length - remainder

        while distance < edge_length - math.eps do
            out[#out + 1] = x1 + (distance / edge_length) * dx
            out[#out + 1] = y1 + (distance / edge_length) * dy
            distance = distance + segment_length
        end

        -- keep the remainder below segment_length to avoid duplicating the next vertex
        remainder = (remainder + edge_length) % segment_length
        if remainder < math.eps or segment_length - remainder < math.eps then
            remainder = 0
        end
    end

    out = _remove_duplicate_vertices(out)
    if is_closed and #out >= 4 then
        out[#out + 1] = out[1]
        out[#out + 1] = out[2]
    end

    self.vertices = out
    return self
end

--- @brief
--- @param n_iterations Number
function rt.Polyline:smooth(n_iterations)
    n_iterations = n_iterations or 1
    local points, is_closed = _get_unique_vertices(self.vertices)

    for _ = 1, n_iterations do
        local n = #points / 2
        if n == 0 then break end

        local smoothed = {}
        for i = 1, n do
            local previous_j = ((i - 2 + n) % n) * 2 + 1
            local current_j = (i - 1) * 2 + 1
            local next_j = (i % n) * 2 + 1

            smoothed[#smoothed + 1] = (points[previous_j] + points[current_j] + points[next_j]) / 3
            smoothed[#smoothed + 1] = (points[previous_j + 1] + points[current_j + 1] + points[next_j + 1]) / 3
        end
        points = _remove_duplicate_vertices(smoothed)
    end

    if is_closed and #points >= 4 then
        points[#points + 1] = points[1]
        points[#points + 1] = points[2]
    end

    self.vertices = points
    return self
end

--- @brief
function rt.Polyline:round(radius, samples_per_corner)
    local points = self.vertices
    local n = math.floor(#points / 2)
    if n < 2 then return self end

    radius = radius or 10

    -- interpret options
    local opts = {}
    if type(samples_per_corner) == "table" then
        opts = samples_per_corner
    elseif type(samples_per_corner) == "number" then
        -- larger samples_per_corner -> smaller error, clamped to avoid pathological values
        local q = math.max(1, samples_per_corner)
        opts.max_error = math.max(0.25, math.min(radius / (4 * q * q), radius * 0.25))
    end

    local max_error = opts.max_error or math.max(0.75, radius * 0.02)
    local min_segments = math.max(1, opts.min_segments or 1)
    local max_segments = math.max(min_segments, opts.max_segments or 64)
    local max_depth = opts.max_depth
    if not max_depth then
        -- 2^depth ~= max_segments
        max_depth = math.ceil(math.log(max_segments) / math.log(2))
    end
    local flatness2 = max_error * max_error

    local new_points = {}

    for i = 1, n do
        local previous_idx = ((i - 2 + n) % n) + 1
        local current_idx = i
        local next_idx = (i % n) + 1

        local previous_x, previous_y = points[2 * previous_idx - 1], points[2 * previous_idx]
        local current_x, current_y   = points[2 * current_idx - 1], points[2 * current_idx]
        local next_x, next_y         = points[2 * next_idx - 1], points[2 * next_idx]

        local v1x, v1y = current_x - previous_x, current_y - previous_y
        local v2x, v2y = next_x - current_x, next_y - current_y

        -- shorten current segments by corner radius
        local v1nx, v1ny = math.normalize(v1x, v1y)
        local v2nx, v2ny = math.normalize(v2x, v2y)
        local len1 = math.min(radius, math.magnitude(v1x, v1y) / 2)
        local len2 = math.min(radius, math.magnitude(v2x, v2y) / 2)

        local p1x = current_x - v1nx * len1
        local p1y = current_y - v1ny * len1
        local p2x = current_x + v2nx * len2
        local p2y = current_y + v2ny * len2

        -- adaptive sampling of the quadratic Bezier curve (p1 -> current as control -> p2)
        local before_len = #new_points

        -- stack-based iterative traversal to avoid recursion
        local stack = { { p1x, p1y, current_x, current_y, p2x, p2y, 0 } }

        while #stack > 0 do
            local entry = table.remove(stack)
            local ax, ay, cx, cy, bx, by, depth = entry[1], entry[2], entry[3], entry[4], entry[5], entry[6], entry[7]

            if depth >= max_depth then -- prevent runaway subdivision
                new_points[#new_points + 1] = bx
                new_points[#new_points + 1] = by
            else
                -- squared distance from control point C to infinite line AB
                local abx, aby = bx - ax, by - ay
                local acx, acy = cx - ax, cy - ay
                local ab2 = math.dot(abx, aby, abx, aby)

                local is_flat
                if ab2 < math.eps then
                    is_flat = true -- degenerate chord
                else
                    local cross = math.cross(acx, acy, abx, aby)
                    is_flat = (cross * cross) / ab2 <= flatness2
                end

                if is_flat then
                    new_points[#new_points + 1] = bx
                    new_points[#new_points + 1] = by
                else
                    -- De Casteljau split at t=0.5
                    local q0x, q0y = 0.5 * (ax + cx), 0.5 * (ay + cy)
                    local q1x, q1y = 0.5 * (cx + bx), 0.5 * (cy + by)
                    local rx, ry   = 0.5 * (q0x + q1x), 0.5 * (q0y + q1y)

                    -- push right curve first (processed last)
                    stack[#stack + 1] = { rx, ry, q1x, q1y, bx, by, depth + 1 }
                    -- push left curve (processed first)
                    stack[#stack + 1] = { ax, ay, q0x, q0y, rx, ry, depth + 1 }
                end
            end
        end

        local added_points = math.floor((#new_points - before_len) / 2)

        -- guarantee a minimum number of segments if requested
        if min_segments > 1 and added_points < min_segments then
            local to_add = min_segments - added_points
            for k = 1, to_add do
                local t = k / min_segments
                local it = 1 - t
                new_points[#new_points + 1] = it * it * p1x + 2 * it * t * current_x + t * t * p2x
                new_points[#new_points + 1] = it * it * p1y + 2 * it * t * current_y + t * t * p2y
            end
        end
    end

    self.vertices = new_points
    return self
end

--- @brief
--- @return Table<Number>
function rt.Polyline:get_normals()
    local contour = self.vertices
    local normals = {}

    local turn_func = (self:get_signed_area() < 0) and math.turn_right or math.turn_left
    for i = 1, #contour, 2 do
        local x1, y1 = contour[i], contour[i + 1]

        local prev_i = (i - 2 < 1) and (#contour - 1) or (i - 2)
        local x0, y0 = contour[prev_i], contour[prev_i + 1]

        local next_i = (i + 2 > #contour) and 1 or (i + 2)
        local x2, y2 = contour[next_i], contour[next_i + 1]

        -- tangent is the average of incoming and outgoing directions
        local tx, ty = math.normalize((x1 - x0) + (x2 - x1), (y1 - y0) + (y2 - y1))

        -- rotate tangent by 90 degrees
        local nx, ny = turn_func(tx, ty)

        table.insert(normals, nx)
        table.insert(normals, ny)
    end

    return normals
end

--- @brief
function rt.Polyline:get_centroid()
    local data = self.vertices
    local x, y, n = 0, 0, 0
    for i = 1, #data, 2 do
        x = x + data[i + 0]
        y = y + data[i + 1]
        n = n + 1
    end

    return x / n, y / n
end

--- @brief
function rt.Polyline:get_circumcircle()
    local vertices = self.vertices
    local cx, cy = self:get_centroid()

    local max_distance = -math.huge
    for i = 1, #vertices, 2 do
        max_distance = math.max(max_distance, math.distance(cx, cy, vertices[i + 0], vertices[i + 1]))
    end

    return cx, cy, max_distance
end

--- @brief
function rt.Polyline:get_center_of_mass()
    local vertices = self.vertices
    local n = self:get_n_vertices()

    local rx, ry = vertices[1], vertices[2]
    local cross_sum = 0
    local cx, cy = 0, 0
    local far_magnitude, far_x, far_y = 0, 0, 0

    for i = 1, n do
        local j = i % n + 1
        local ai = (i - 1) * 2 + 1
        local bi = (j - 1) * 2 + 1
        local ax, ay = vertices[ai + 0] - rx, vertices[ai + 1] - ry
        local bx, by = vertices[bi + 0] - rx, vertices[bi + 1] - ry

        local cross = math.cross(ax, ay, bx, by)
        cross_sum = cross_sum + cross
        cx = cx + (ax + bx) * cross
        cy = cy + (ay + by) * cross

        local dist = math.dot(ax, ay, ax, ay)
        if dist > far_magnitude then
            far_magnitude, far_x, far_y = dist, ax, ay
        end
    end

    if far_magnitude < math.eps * math.eps then
        return rx, ry
    end

    if math.abs(cross_sum) <= math.eps * far_magnitude then
        -- degenerate (collinear) polygon, use midpoint of extent along its axis
        local dir_x, dir_y = math.normalize(far_x, far_y)

        local min_t, max_t = math.huge, -math.huge
        for i = 1, n do
            local vi = (i - 1) * 2 + 1
            local t = math.dot(vertices[vi + 0] - rx, vertices[vi + 1] - ry, dir_x, dir_y)
            if t < min_t then min_t = t end
            if t > max_t then max_t = t end
        end

        local mid = (min_t + max_t) * 0.5
        return rx + dir_x * mid, ry + dir_y * mid
    end

    local factor = 1 / (3 * cross_sum)
    return rx + cx * factor, ry + cy * factor
end

--- @brief
function rt.Polyline:get_signed_area()
    local vertices = self.vertices
    local n = self:get_n_vertices()

    local area = 0
    for i = 1, n do
        local next_i = i % n + 1
        local ai = (i - 1) * 2 + 1
        local bi = (next_i - 1) * 2 + 1
        area = area + 0.5 * math.cross(vertices[ai + 0], vertices[ai + 1], vertices[bi + 0], vertices[bi + 1])
    end

    return area
end

--- @brief
function rt.Polyline:get_winding()
    if self:get_signed_area() >= 0 then
        return rt.PolylineWinding.CLOCKWISE
    else
        return rt.PolylineWinding.COUNTERCLOCKWISE
    end
end

--- @brief make sure the polyline has the given winding, reversing if needed
--- @param winding rt.PolylineWinding
function rt.Polyline:set_winding(winding)
    local area = self:get_signed_area()
    if area == 0 then return self end -- degenerate, no meaningful winding

    if self:get_winding() ~= winding then
        self:reverse()
    end
    return self
end

--- @brief reverse vertex order in place, flips the winding
function rt.Polyline:reverse()
    local data = self.vertices
    local n = #data / 2
    for i = 1, math.floor(n / 2) do
        local a = (i - 1) * 2 + 1
        local b = (n - i) * 2 + 1
        data[a + 0], data[b + 0] = data[b + 0], data[a + 0]
        data[a + 1], data[b + 1] = data[b + 1], data[a + 1]
    end
    return self
end

--- @brief
function rt.Polyline:get_aabb()
    local vertices = self.vertices
    local n = #vertices
    if n < 4 then return rt.AABB(0, 0, 0, 0) end

    local min_x, min_y, max_x, max_y = math.huge, math.huge, -math.huge, -math.huge

    for i = 1, n, 2 do
        local x, y = vertices[i], vertices[i + 1]
        if x < min_x then min_x = x end
        if y < min_y then min_y = y end
        if x > max_x then max_x = x end
        if y > max_y then max_y = y end
    end

    return rt.AABB(min_x, min_y, max_x - min_x, max_y - min_y)
end

--- @brief
function rt.Polyline:is_convex()
    local vertices = self.vertices
    local n = #vertices / 2
    if n < 3 then
        return false
    end

    local sign = nil

    for i = 0, n - 1 do
        local curr_idx = i * 2 + 1
        local next_idx = ((i + 1) % n) * 2 + 1
        local prev_idx = ((i - 1 + n) % n) * 2 + 1

        local curr_x, curr_y = vertices[curr_idx], vertices[curr_idx + 1]
        local next_x, next_y = vertices[next_idx], vertices[next_idx + 1]
        local prev_x, prev_y = vertices[prev_idx], vertices[prev_idx + 1]

        local cross_product = math.cross(
            curr_x - prev_x, curr_y - prev_y,
            next_x - curr_x, next_y - curr_y
        )

        if math.abs(cross_product) > math.eps then
            local current_sign = cross_product > 0 and 1 or -1

            if sign == nil then
                sign = current_sign
            elseif sign ~= current_sign then
                return false
            end
        end
    end

    return true
end

--- @brief
function rt.Polyline:contains(point_x, point_y)
    meta.typecheck(point_x, mt.Number, point_y, mt.Number)
    local contour = self.vertices
    local crossings = 0
    local count = #contour

    for i = 1, count, 2 do
        local ax, ay = contour[i], contour[i + 1]
        local bx, by = contour[(i + 1) % count + 1], contour[(i + 2) % count + 1]

        if (ay <= point_y and by > point_y) or (by <= point_y and ay > point_y) then
            if point_x < ax + (point_y - ay) / (by - ay) * (bx - ax) then
                crossings = crossings + 1
            end
        end
    end

    return math.is_odd(crossings)
end

--- @brief
function rt.Polyline:test_point(px, py)
    meta.typecheck(px, mt.Number, py, mt.Number)

    local data = self.vertices
    local n = self:get_n_vertices()

    local last = (n - 1) * 2 + 1
    local ax, ay = data[last + 0], data[last + 1]
    local winding = 0

    for i = 1, n * 2, 2 do
        local bx, by = data[i + 0], data[i + 1]
        local side = math.cross(bx - ax, by - ay, px - ax, py - ay)

        if ay <= py then
            if by > py and side > 0 then -- upward crossing
                winding = winding + 1
            end
        elseif by <= py and side < 0 then -- downward crossing
            winding = winding - 1
        end

        ax, ay = bx, by
    end

    return winding ~= 0
end

--- @brief
function rt.Polyline:test_circle(px, py, pr)
    meta.typecheck(px, mt.Number, py, mt.Number, pr, mt.Number)

    local vertices = self.vertices
    local n = self:get_n_vertices()
    local radius_sq = pr * pr
    local indices = {}
    local distances = {}

    for i = 1, n do
        local j = i % n + 1
        local ai = (i - 1) * 2 + 1
        local bi = (j - 1) * 2 + 1
        local ax, ay = vertices[ai + 0], vertices[ai + 1]
        local bx, by = vertices[bi + 0], vertices[bi + 1]
        local dx, dy = bx - ax, by - ay
        local length_sq = math.dot(dx, dy, dx, dy)

        local t = 0
        if length_sq > 0 then
            t = math.clamp(math.dot(px - ax, py - ay, dx, dy) / length_sq, 0, 1)
        end

        local ox, oy = px - (ax + dx * t), py - (ay + dy * t)
        local distance_sq = math.dot(ox, oy, ox, oy)
        if distance_sq <= radius_sq then
            table.insert(indices, i)
            distances[i] = distance_sq
        end
    end

    table.sort(indices, function(a, b)
        return distances[a] < distances[b]
    end)

    return indices
end

--- @brief
function rt.Polyline:test_segment(origin_x, origin_y, direction_x, direction_y)
    meta.typecheck(
        origin_x, mt.Number, origin_y, mt.Number,
        direction_x, mt.Number, direction_y, mt.Number
    )

    local vertices = self.vertices
    local n = self:get_n_vertices()
    local indices = {}
    local distances = {}

    local eps = math.eps
    local direction_length_sq = math.dot(direction_x, direction_y, direction_x, direction_y)
    local direction_length = math.magnitude(direction_x, direction_y)

    rt.assert(direction_length > eps, "In rt.Polyline.test_segment: segment has length 0")
    local parameter_eps = eps / direction_length

    for i = 1, n do
        local j = i % n + 1
        local ai = (i - 1) * 2 + 1
        local bi = (j - 1) * 2 + 1
        local ax, ay = vertices[ai], vertices[ai + 1]
        local bx, by = vertices[bi], vertices[bi + 1]
        local edge_x, edge_y = bx - ax, by - ay
        local edge_length_sq = math.dot(edge_x, edge_y, edge_x, edge_y)
        local offset_x, offset_y = ax - origin_x, ay - origin_y
        local t
        local overlaps = false

        if edge_length_sq >= eps * eps then -- disregard degenerate segments
            local edge_length = math.magnitude(edge_x, edge_y)
            local denominator = math.cross(direction_x, direction_y, edge_x, edge_y)

            if math.abs(denominator) > eps * direction_length * edge_length then
                -- non-parallel
                t = math.cross(offset_x, offset_y, edge_x, edge_y) / denominator
                local u = math.cross(offset_x, offset_y, direction_x, direction_y) / denominator
                local edge_parameter_eps = eps / edge_length
                overlaps = t >= -parameter_eps and t <= 1 + parameter_eps
                    and u >= -edge_parameter_eps and u <= 1 + edge_parameter_eps
            else
                -- parallel, only hits if collinear
                local collinear_cross = math.cross(offset_x, offset_y, direction_x, direction_y)
                if math.abs(collinear_cross) <= eps * direction_length then
                    local t0 = math.dot(offset_x, offset_y, direction_x, direction_y) / direction_length_sq
                    local t1 = math.dot(bx - origin_x, by - origin_y, direction_x, direction_y) / direction_length_sq
                    local overlap_start = math.max(0, math.min(t0, t1))
                    local overlap_end = math.min(1, math.max(t0, t1))

                    if overlap_start <= overlap_end + parameter_eps then
                        t = math.clamp(overlap_start, 0, 1)
                        overlaps = true
                    end
                end
            end
        end

        if overlaps then
            table.insert(indices, i)
            distances[i] = math.clamp(t, 0, 1)
        end
    end

    table.sort(indices, function(a, b)
        if distances[a] == distances[b] then
            return a < b
        end
        return distances[a] < distances[b]
    end)

    return indices
end

--- @brief
function rt.Polyline:cast_ray(x, y, dx, dy)
    meta.typecheck(x, mt.Number, y, mt.Number, dx, mt.Number, dy, mt.Number)

    local vertices = self.vertices
    local n = self:get_n_vertices()

    local eps = math.eps
    local direction_length_sq = math.dot(dx, dy, dx, dy)
    local direction_length = math.magnitude(dx, dy)

    rt.assert(direction_length > eps, "In rt.Polyline.cast_ray: ray has length 0")
    local parameter_eps = eps / direction_length

    local min_t = math.huge

    for i = 1, n do
        local j = i % n + 1
        local ai = (i - 1) * 2 + 1
        local bi = (j - 1) * 2 + 1
        local ax, ay = vertices[ai], vertices[ai + 1]
        local bx, by = vertices[bi], vertices[bi + 1]
        local edge_x, edge_y = bx - ax, by - ay
        local edge_length_sq = math.dot(edge_x, edge_y, edge_x, edge_y)
        local offset_x, offset_y = ax - x, ay - y

        if edge_length_sq >= eps * eps then
            local edge_length = math.magnitude(edge_x, edge_y)
            local denominator = math.cross(dx, dy, edge_x, edge_y)

            if math.abs(denominator) > eps * direction_length * edge_length then
                -- non-parallel
                local t = math.cross(offset_x, offset_y, edge_x, edge_y) / denominator
                local u = math.cross(offset_x, offset_y, dx, dy) / denominator
                local edge_parameter_eps = eps / edge_length

                if t >= -parameter_eps and t <= 1 + parameter_eps
                    and u >= -edge_parameter_eps and u <= 1 + edge_parameter_eps then
                    t = math.clamp(t, 0, 1)
                    if t < min_t then min_t = t end
                end
            else
                -- parallel, only hits if collinear
                local collinear_cross = math.cross(offset_x, offset_y, dx, dy)
                if math.abs(collinear_cross) <= eps * direction_length then
                    local t0 = math.dot(offset_x, offset_y, dx, dy) / direction_length_sq
                    local t1 = math.dot(bx - x, by - y, dx, dy) / direction_length_sq
                    local overlap_start = math.max(0, math.min(t0, t1))
                    local overlap_end = math.min(1, math.max(t0, t1))

                    if overlap_start <= overlap_end + parameter_eps then
                        local t = math.clamp(overlap_start, 0, 1)
                        if t < min_t then min_t = t end
                    end
                end
            end
        end
    end

    if min_t == math.huge then
        return nil, nil
    end

    return x + dx * min_t, y + dy * min_t
end

--- @brief
function rt.Polyline:get_perimeter()
    local vertices = self.vertices
    local n = self:get_n_vertices()
    if n < 2 then return 0 end

    local length = 0
    for i = 1, n do
        local j = i % n + 1
        local ai = (i - 1) * 2 + 1
        local bi = (j - 1) * 2 + 1
        length = length + math.distance(
            vertices[ai + 0], vertices[ai + 1],
            vertices[bi + 0], vertices[bi + 1]
        )
    end

    return length
end

local slick = require "dependencies.slick.slick"
require "common.delaunay_triangulation"

local _instance = rt.DelaunayTriangulation()
local _triangulate = function(points, use_speedup)
    if use_speedup == nil then use_speedup = true end
    local success, out = pcall(love.math.triangulate, points)
    if not success then
        if use_speedup then
            return _instance:triangulate(points, points):get_triangles()
        else
            success, out = pcall(slick.triangulate, { points })
            if not success then
                rt.error(out)
            end
        end
    end

    return out
end

function rt.Polyline:triangulate()
    return _triangulate(self.vertices)
end

--- @brief
function rt.Polyline:create_mesh()
    local tris = _triangulate(self.vertices)

    local aabb = self:get_aabb() -- x y width height
    local inv_w = aabb.width  > 0 and 1 / aabb.width  or 0
    local inv_h = aabb.height > 0 and 1 / aabb.height or 0

    local mesh_data = {}
    for _, tri in ipairs(tris) do
        for i = 1, #tri, 2 do
            local x, y = tri[i], tri[i+1]
            local u = (x - aabb.x) * inv_w
            local v = (y - aabb.y) * inv_h

            table.insert(mesh_data, {
                x, y, u, v, 1, 1, 1, 1
            })
        end
    end

    return rt.Mesh(mesh_data, rt.MeshDrawMode.TRIANGLES)
end

--- @brief
function rt.Polyline:compute_constraints()
    local vertices = self.vertices
    local n = #vertices / 2
    if n > 1 and math.distance(vertices[1], vertices[2], vertices[#vertices - 1], vertices[#vertices]) <= math.eps then
        n = n - 1
    end

    local positions = {}
    local lengths = {}
    local bending = {}
    local area = 0
    if n < 3 then return positions, lengths, bending, area end

    local origin_x, origin_y = vertices[1], vertices[2]

    for i = 1, n do
        local previous_node_i = (i - 2) % n + 1
        local next_node_i = i % n + 1

        local previous_i = (previous_node_i - 1) * 2 + 1
        local current_i = (i - 1) * 2 + 1
        local next_i = (next_node_i - 1) * 2 + 1

        local px, py = vertices[previous_i + 0], vertices[previous_i + 1]
        local cx, cy = vertices[current_i + 0], vertices[current_i + 1]
        local nx, ny = vertices[next_i + 0], vertices[next_i + 1]

        positions[current_i + 0] = cx
        positions[current_i + 1] = cy

        local out_x, out_y = nx - cx, ny - cy
        lengths[i] = math.magnitude(out_x, out_y)

        local chord_x, chord_y = nx - px, ny - py
        local chord_length = math.magnitude(chord_x, chord_y)
        if chord_length > math.eps then
            local normal_x = -chord_y / chord_length
            local normal_y = chord_x / chord_length
            bending[i] = math.dot(
                0.5 * (px + nx) - cx,
                0.5 * (py + ny) - cy,
                normal_x, normal_y
            )
        else
            bending[i] = 0
        end

        area = area + 0.5 * math.cross(
            cx - origin_x, cy - origin_y,
            nx - origin_x, ny - origin_y
        )
    end

    return positions, lengths, bending, area
end