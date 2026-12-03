--- @class ow.VisiblityQuery
ow.VisibilityQuery = meta.class("VisibilityQuery")

local function _dedupe(list, eps)
    local result = {}
    for i = 1, #list do
        local value = list[i]
        local last = result[#result]

        if last == nil or math.abs(value - last) > eps then
            table.insert(result, value)
        else
            result[#result] = (value + last) / 2
        end
    end

    return result
end

-- layout expected by rt.SoftBody._enforce_polygon_collision
local _edge_x1_offset = 0
local _edge_y1_offset = 1
local _edge_dx_offset = 2
local _edge_dy_offset = 3
local _edge_inverse_length_squared_offset = 4
local _edge_normal_x_offset = 5
local _edge_normal_y_offset = 6
local _edge_inverse_dy_offset = 7
local _edge_stride = 8

local _edge_i_to_data_offset = function(edge_i)
    return (edge_i - 1) * _edge_stride + 1
end

local _contour_cell_size = 256
local _max_contour_cells = 64
local _max_query_cells = 256

local function _create_collision_contour(entry)
    local contour = entry.contour
    local n_points = #contour / 2
    if n_points < 3 then return nil end

    local first_x, first_y = contour[1], contour[2]
    local last_x, last_y = contour[#contour - 1], contour[#contour]
    local is_closed = first_x == last_x and first_y == last_y
    local n_points_without_duplicate = is_closed and (n_points - 1) or n_points
    local n_edges = n_points_without_duplicate
    if n_edges < 3 then return nil end

    local min_x, min_y = math.huge, math.huge
    local max_x, max_y = -math.huge, -math.huge
    local signed_area_twice = 0

    for point_i = 1, n_points_without_duplicate do
        local i = (point_i - 1) * 2 + 1
        local next_i = (point_i % n_points_without_duplicate) * 2 + 1
        local x1, y1 = contour[i], contour[i + 1]
        local x2, y2 = contour[next_i], contour[next_i + 1]

        min_x, min_y = math.min(min_x, x1), math.min(min_y, y1)
        max_x, max_y = math.max(max_x, x1), math.max(max_y, y1)
        signed_area_twice = signed_area_twice + x1 * y2 - x2 * y1
    end

    local edges = table.new(n_edges * _edge_stride, 0)
    local edge_count = 0
    local is_counter_clockwise = signed_area_twice >= 0

    for edge_i = 1, n_edges do
        local i = (edge_i - 1) * 2 + 1
        local next_i = (edge_i % n_edges) * 2 + 1
        local x1, y1 = contour[i], contour[i + 1]
        local x2, y2 = contour[next_i], contour[next_i + 1]
        local dx, dy = x2 - x1, y2 - y1
        local length_squared = dx * dx + dy * dy

        if length_squared > 1e-12 then
            edge_count = edge_count + 1
            local data_i = _edge_i_to_data_offset(edge_count)
            local inverse_length = 1 / math.sqrt(length_squared)
            local normal_x, normal_y
            if is_counter_clockwise then
                normal_x, normal_y = dy * inverse_length, -dx * inverse_length
            else
                normal_x, normal_y = -dy * inverse_length, dx * inverse_length
            end

            edges[data_i + _edge_x1_offset] = x1
            edges[data_i + _edge_y1_offset] = y1
            edges[data_i + _edge_dx_offset] = dx
            edges[data_i + _edge_dy_offset] = dy
            edges[data_i + _edge_inverse_length_squared_offset] = 1 / length_squared
            edges[data_i + _edge_normal_x_offset] = normal_x
            edges[data_i + _edge_normal_y_offset] = normal_y
            edges[data_i + _edge_inverse_dy_offset] = dy ~= 0 and (1 / dy) or 0
        end
    end

    if edge_count < 3 then return nil end

    local keep_outside = entry.keep_outside
    if keep_outside == nil then keep_outside = true end
    rt.assert(meta.is_boolean(keep_outside),
        "In ow.VisibilityQuery: contour `keep_outside` must be a boolean")

    return {
        index = 0,
        entry = entry,
        edges = edges,
        n_edges = edge_count,
        is_dynamic = entry.is_dynamic,
        keep_outside = keep_outside,
        offset_x = 0,
        offset_y = 0,
        local_min_x = min_x,
        local_min_y = min_y,
        local_max_x = max_x,
        local_max_y = max_y,
        min_x = min_x,
        min_y = min_y,
        max_x = max_x,
        max_y = max_y
    }
end

--- @brief
---
--- input format: {
---     contour : Table<Number>
---     is_dynamic : Boolean
---     keep_outside : Boolean, optional, defaults to true for polygon collision
--- }
---
--- output format: {
---     segment : Table<Number>
---     entry : Table, ref to input entry
---     is_dynamic : Boolean
---     set_offset : Function
--- }
function ow.VisibilityQuery:initialize(entries)
    meta.typecheck(entries, mt.Table)

    -- verify entry integrity
    for i, entry in ipairs(entries) do
        rt.assert(meta.is_table(entry),
            "In ow.VisibilityQuery: entry at position `", i, "` is not a table"
        )

        if meta.isa(entry.contour, rt.Polyline)then
            entry.contour = entry.contour:get_vertices()
        end

        rt.assert(meta.is_table(entry.contour) and (#entry.contour % 2 == 0) and meta.is_number(entry.contour[1]),
            "In ow.VisibilityQuery: contour at position `", i, "` does not have `contour` set to a valid table of 2d positions"
        )

        if entry.is_dynamic == nil then entry.is_dynamic = false end
        rt.assert(meta.is_boolean(entry.is_dynamic),
            "In ow.VisibilityQuery: contour at position `", i, "` does not have `is_dynamic` set to a boolean"
        )
    end

    self._world = love.physics.newWorld(0, 0, false)
    self._shapes = {}

    self._cache_hash = nil
    self._cache = nil

    -- prepare full polygon data separately from the visibility segments
    self._collision_contours = {}
    local entry_to_collision_contour = {}
    for _, entry in ipairs(entries) do
        local collision_contour = _create_collision_contour(entry)
        if collision_contour ~= nil then
            collision_contour.index = #self._collision_contours + 1
            table.insert(self._collision_contours, collision_contour)
            entry_to_collision_contour[entry] = collision_contour
        end
    end

    -- Uniform-grid broadphase for contour AABBs. Large contours are kept in
    -- a separate list so they do not occupy an excessive number of cells.
    self._contour_grid = {}
    self._large_collision_contours = {}
    self._contour_query_stamp = 0

    local remove_collision_contour_from_grid = function(collision_contour)
        if collision_contour._is_large then
            local index = collision_contour._large_index
            local last_index = #self._large_collision_contours
            local last = self._large_collision_contours[last_index]
            self._large_collision_contours[index] = last
            self._large_collision_contours[last_index] = nil
            if last ~= collision_contour then
                last._large_index = index
            end
            collision_contour._large_index = nil
            collision_contour._is_large = nil
        elseif collision_contour._grid_positions ~= nil then
            for key, index in pairs(collision_contour._grid_positions) do
                local cell = self._contour_grid[key]
                local last_index = #cell
                local last = cell[last_index]
                cell[index] = last
                cell[last_index] = nil
                if last ~= collision_contour then
                    last._grid_positions[key] = index
                end
                if #cell == 0 then self._contour_grid[key] = nil end
            end
            collision_contour._grid_positions = nil
        end
    end

    local insert_collision_contour_into_grid = function(collision_contour)
        local min_cell_x = math.floor(collision_contour.min_x / _contour_cell_size)
        local min_cell_y = math.floor(collision_contour.min_y / _contour_cell_size)
        local max_cell_x = math.floor(collision_contour.max_x / _contour_cell_size)
        local max_cell_y = math.floor(collision_contour.max_y / _contour_cell_size)
        local n_cells = (max_cell_x - min_cell_x + 1) * (max_cell_y - min_cell_y + 1)

        if n_cells > _max_contour_cells then
            local index = #self._large_collision_contours + 1
            self._large_collision_contours[index] = collision_contour
            collision_contour._is_large = true
            collision_contour._large_index = index
            return
        end

        local positions = {}
        collision_contour._grid_positions = positions
        for cell_y = min_cell_y, max_cell_y do
            for cell_x = min_cell_x, max_cell_x do
                local key = cell_x .. "_" .. cell_y
                local cell = self._contour_grid[key]
                if cell == nil then
                    cell = {}
                    self._contour_grid[key] = cell
                end

                local index = #cell + 1
                cell[index] = collision_contour
                positions[key] = index
            end
        end
    end

    local update_collision_contour_index = function(collision_contour)
        remove_collision_contour_from_grid(collision_contour)
        collision_contour.min_x = collision_contour.local_min_x + collision_contour.offset_x
        collision_contour.min_y = collision_contour.local_min_y + collision_contour.offset_y
        collision_contour.max_x = collision_contour.local_max_x + collision_contour.offset_x
        collision_contour.max_y = collision_contour.local_max_y + collision_contour.offset_y
        insert_collision_contour_into_grid(collision_contour)
    end

    for _, collision_contour in ipairs(self._collision_contours) do
        insert_collision_contour_into_grid(collision_contour)
    end

    local create_raw = function(entry, ax, ay, bx, by)
        meta.typecheck(entry, mt.Table, ax, mt.Number, ay, mt.Number, bx, mt.Number, by, mt.Number)
        return {
            segment = { ax, ay, bx, by },
            splits = {}, -- list of t values where this segment must be cut
            entry = entry
        }
    end

    -- collect segments from contours
    local raw_segments = {}
    for _, entry in ipairs(entries) do
        local contour = entry.contour
        for i = 1, #contour - 2, 2 do
            table.insert(raw_segments, create_raw(entry,
                contour[i+0], contour[i+1], contour[i+2], contour[i+3]
            ))
        end
    end

    local function _segment_intersection(a, b)
        local ax1, ay1, ax2, ay2 = table.unpack(a)
        local bx1, by1, bx2, by2 = table.unpack(b)
        local d1x, d1y = ax2 - ax1, ay2 - ay1
        local d2x, d2y = bx2 - bx1, by2 - by1

        local denom = d1x * d2y - d1y * d2x
        if math.abs(denom) < 1e-12 then
            return nil
        end

        local dx, dy = bx1 - ax1, by1 - ay1
        local t = (dx * d2y - dy * d2x) / denom
        local u = (dx * d1y - dy * d1x) / denom

        local margin = 1 -- px
        local t_eps = margin / math.magnitude(d1x, d1y)
        local u_eps = margin / math.magnitude(d2x, d2y)

        if t_eps > 1 then t_eps = 0 end
        if u_eps > 1 then u_eps = 0 end

        if t > t_eps and t < 1 - t_eps and u > u_eps and u < 1 - u_eps then
            return t, u, ax1 + t * d1x, ay1 + t * d1y
        end

        return nil
    end

    -- check pairwise intersection
    for a_i = 1, #raw_segments do
        for b_i = 1, #raw_segments do
            if a_i ~= b_i then
                local a = raw_segments[a_i]
                local b = raw_segments[b_i]
                local t, u = _segment_intersection(a.segment, b.segment)

                if t ~= nil and u ~= nil then
                    table.insert(a.splits, t)
                    table.insert(b.splits, u)
                end
            end
        end
    end

    -- dedupe points
    local t_eps = 1e-4
    for entry in values(raw_segments) do
        table.sort(entry.splits)
        entry.splits = _dedupe(entry.splits, t_eps)
    end

    local create_final = function(entry, ax, ay, bx, by)
        return {
            segment = { ax, ay, bx, by },
            entry = entry
        }
    end

    -- compute final split segments
    local final_segments = {}
    for raw in values(raw_segments) do
        if #raw.splits == 0 then
            table.insert(final_segments, create_final(raw.entry, table.unpack(raw.segment)))
        else
            local raw_x1, raw_y1, raw_x2, raw_y2 = table.unpack(raw.segment)
            local dx, dy = raw_x2 - raw_x1, raw_y2 - raw_y1

            local previous_x, previous_y = raw_x1, raw_y1
            local last_t = nil

            for _, t in ipairs(raw.splits) do
                local px, py = raw_x1 + t * dx, raw_y1 + t * dy
                table.insert(final_segments, create_final(raw.entry,
                    previous_x, previous_y, px, py
                ))

                previous_x, previous_y = px, py
                last_t = t
            end

            if 1 - last_t > t_eps then
                table.insert(final_segments, create_final(raw.entry,
                    previous_x, previous_y, raw_x2, raw_y2
                ))
            end
        end
    end

    self._body = love.physics.newBody(self._world, 0, 0, b2.BodyType.STATIC)

    local entry_to_body = {}

    -- export as physics shapes
    local userdatas = {}
    local variable_userdatas = {}
    for _, final in ipairs(final_segments) do
        local body, shape = nil, nil
        local collision_contour = entry_to_collision_contour[final.entry]
        if final.entry.is_dynamic then
            body = entry_to_body[final.entry]
            if body == nil then
                body = love.physics.newBody(self._world, 0, 0, b2.BodyType.STATIC)
                entry_to_body[final.entry] = body
                if collision_contour ~= nil then
                    collision_contour.body = body
                end
            end

            -- if dynamic, use per-entry body
            shape = love.physics.newEdgeShape(body, table.unpack(final.segment))
        else
            -- otherwise use global body, this allows for faster queries
            body = nil
            shape = love.physics.newEdgeShape(self._body, table.unpack(final.segment))
        end

        local userdata = {
            is_dynamic = final.entry.is_dynamic,
            body = body,
            shape = shape,
            segment = final.segment,
            entry = final.entry,
            set_offset = function(self, x, y)
                meta.typecheck(self, mt.Table, x, mt.Number, y, mt.Number)
                if body ~= nil then
                    body:setPosition(x, y)
                    if collision_contour ~= nil then
                        collision_contour.offset_x = x
                        collision_contour.offset_y = y
                        update_collision_contour_index(collision_contour)
                    end
                else
                    rt.error("In ow.VisibilityQuery: trying to call userdata `set_offset`, but the segments for this userdata where declared as non-dynamic")
                end
            end
        }

        shape:setUserData(userdata)
        table.insert(self._shapes, shape)
        table.insert(userdatas, userdata)
    end

    return userdatas
end

--- @brief
function ow.VisibilityQuery:get_segments()
    local result = {}
    for _, shape in ipairs(self._shapes) do
        table.insert(result, shape:getUserData())
    end

    return result
end

--- @brief
function ow.VisibilityQuery:get_segments_in_area(aabb)
    meta.typecheck(aabb, rt.AABB)

    local shapes = self._world:getShapesInArea(
        aabb.x,
        aabb.y,
        aabb.x + aabb.width,
        aabb.y + aabb.height
    )

    local result = {}
    for _, shape in ipairs(shapes) do
        table.insert(result, shape:getUserData())
    end

    return result
end

--- @brief return full polygon contours whose bounds overlap an area
--- @param aabb_or_x rt.AABB | Number
--- @param y Number? area y when numeric arguments are used
--- @param width Number? area width when numeric arguments are used
--- @param height Number? area height when numeric arguments are used
--- @param result Table? optional reusable result table
function ow.VisibilityQuery:get_contours_in_area(aabb_or_x, y, width, height, result)
    local min_x, min_y, max_x, max_y
    if not meta.is_number(aabb_or_x) then
        meta.typecheck(aabb_or_x, rt.AABB)
        local aabb = aabb_or_x
        min_x, min_y = aabb.x, aabb.y
        max_x, max_y = aabb.x + aabb.width, aabb.y + aabb.height
        result = y
    else
        meta.typecheck(
            aabb_or_x, mt.Number,
            y, mt.Number,
            width, mt.Number,
            height, mt.Number
        )
        min_x, min_y = aabb_or_x, y
        max_x, max_y = min_x + width, min_y + height
    end

    if result == nil then
        result = {}
    else
        meta.typecheck(result, mt.Table)
        for i = #result, 1, -1 do
            result[i] = nil
        end
    end

    if min_x > max_x then min_x, max_x = max_x, min_x end
    if min_y > max_y then min_y, max_y = max_y, min_y end

    self._contour_query_stamp = self._contour_query_stamp + 1
    local query_stamp = self._contour_query_stamp

    local add_if_overlapping = function(collision_contour)
        if collision_contour._query_stamp ~= query_stamp
            and collision_contour.min_x <= max_x
            and collision_contour.max_x >= min_x
            and collision_contour.min_y <= max_y
            and collision_contour.max_y >= min_y
        then
            collision_contour._query_stamp = query_stamp
            table.insert(result, collision_contour)
        end
    end

    local min_cell_x = math.floor(min_x / _contour_cell_size)
    local min_cell_y = math.floor(min_y / _contour_cell_size)
    local max_cell_x = math.floor(max_x / _contour_cell_size)
    local max_cell_y = math.floor(max_y / _contour_cell_size)
    local n_cells = (max_cell_x - min_cell_x + 1) * (max_cell_y - min_cell_y + 1)

    if n_cells > _max_query_cells then
        for _, collision_contour in ipairs(self._collision_contours) do
            add_if_overlapping(collision_contour)
        end
    else
        for cell_y = min_cell_y, max_cell_y do
            for cell_x = min_cell_x, max_cell_x do
                local key = cell_x .. "_" .. cell_y
                local cell = self._contour_grid[key]
                if cell ~= nil then
                    for i = 1, #cell do
                        add_if_overlapping(cell[i])
                    end
                end
            end
        end

        for _, collision_contour in ipairs(self._large_collision_contours) do
            add_if_overlapping(collision_contour)
        end
    end

    table.sort(result, function(a, b) return a.index < b.index end)
    return result
end

--- @brief get all prepared polygon collision contours
function ow.VisibilityQuery:get_collision_contours()
    return self._collision_contours
end

do
    local function _ray_line_intersect(clamp_to_segment, x, y, dir_x, dir_y, ax, ay, bx, by)
        local dx = bx - ax
        local dy = by - ay
        local det = dir_x * dy - dir_y * dx

        local eps = 1e-5

        -- ray is parallel to the segment
        if math.abs(det) < eps then
            if clamp_to_segment then
                -- line segment: no intersection
                return nil
            else
                -- infinite line: fallback to nearest end point
                local dist_a = (ax - x)^2 + (ay - y)^2
                local dist_b = (bx - x)^2 + (by - y)^2
                if dist_a < dist_b then
                    return ax, ay
                else
                    return bx, by
                end
            end
        end

        local oax = ax - x
        local oay = ay - y
        local distance = (oax * dy - oay * dx) / det
        local hit_x = x + dir_x * distance
        local hit_y = y + dir_y * distance

        if not clamp_to_segment then
            return hit_x, hit_y
        end

        if distance < 0 then
            -- ray starts behind line segment
            return nil
        end

        local u = (dir_y * oax - dir_x * oay) / det
        if u < 0 - eps or u > 1 + eps then
            -- intersection outside of segment
            return nil
        end

        return distance, hit_x, hit_y
    end

    local function _angle_in_range(a, mn, mx)
        if mn <= mx then
            return a >= mn and a <= mx
        else
            return a >= mn or a <= mx
        end
    end

    local _HALF_PI = math.pi / 2
    local _TAU = math.tau
    local empty = {}

    --- @brief get all subsegments that are visible from a point
    function ow.VisibilityQuery:get_visible_subsegments(x, y, bounds, compute_polygon)
        if compute_polygon == nil then compute_polygon = false end
        meta.typecheck(x, mt.Number, y, mt.Number, bounds, rt.AABB, compute_polygon, mt.Boolean)

        local edges = {}
        local allow_hash = true
        for i, shape in ipairs(self._world:getShapesInArea(
            bounds.x, bounds.y,
            bounds.x + bounds.width,
            bounds.y + bounds.height
        )) do
            local userdata = shape:getUserData()
            if userdata.is_dynamic == true then
                allow_hash = false
            end

            table.insert(edges, userdata)
        end

        -- caching
        local to_hash = {}
        for h in range(
            rt.SceneManager:get_frame_index(),
            x, y,
            bounds.x, bounds.y,
            bounds.width, bounds.height,
            ternary(compute_polygon, 0, 1)
        ) do
            table.insert(to_hash, math.floor(h))
        end

        local hash = table.concat(to_hash, "_")

        if allow_hash then
            if self._cache_hash == hash then
                return self._cache.subsegments, self._cache.tris
            end
        end

        -- insert dummy edges for visibility polygon tris
        local edge_to_is_bound = {}
        if compute_polygon then
            do
                local bx, by, bw, bh = bounds.x, bounds.y, bounds.width, bounds.height
                local top = { segment = { bx, by, bx + bw, by } }
                local right = { segment = { bx + bw, by, bx + bw, by + bh } }
                local bottom = { segment = { bx + bw, by + bh, bx, by + bh } }
                local left = { segment = { bx, by + bh, bx, by } }

                for edge in range(top, right, bottom, left) do
                    edge_to_is_bound[edge] = true
                end

                table.insert(edges, top)
                table.insert(edges, right)
                table.insert(edges, bottom)
                table.insert(edges, left)
            end
        end

        local get_segment = function(data)
            local ax, ay, bx, by = table.unpack(data.segment)
            if data.body ~= nil then -- nil for dummy bounds segments
                local offset_x, offset_y = data.body:getPosition()
                ax = ax + offset_x
                ay = ay + offset_y
                bx = bx + offset_x
                by = by + offset_y
            end

            return ax, ay, bx, by
        end

        local angles = table.new(#edges * 2, 0)
        local edge_angle_ranges = table.new(#edges * 2, 0)

        local angle_eps = -math.huge
        local angle_set = {}

        for edge_i, data in ipairs(edges) do
            local ax, ay, bx, by = get_segment(data)

            local dxa, dya = math.subtract(ax, ay, x, y)
            local dxb, dyb = math.subtract(bx, by, x, y)
            local a_angle = math.normalize_angle(math.angle(dxa, dya))
            local b_angle = math.normalize_angle(math.angle(dxb, dyb))

            angle_set[a_angle] = true
            angle_set[b_angle] = true

            local min_angle, max_angle
            if a_angle < b_angle then
                min_angle, max_angle = a_angle, b_angle
            else
                min_angle, max_angle = b_angle, a_angle
            end

            if max_angle - min_angle > math.pi then
                min_angle, max_angle = max_angle, min_angle
            end

            local idx = 2 * edge_i - 1
            edge_angle_ranges[idx] = min_angle
            edge_angle_ranges[idx + 1] = max_angle

            angle_eps = math.max(
                angle_eps,
                math.magnitude(dxa, dya),
                math.magnitude(dxb, dyb)
            )
        end

        for angle in keys(angle_set) do
            table.insert(angles, angle)
        end

        table.sort(angles)

        angle_eps = 0.25 / angle_eps
        for i = 1, #angles do
            angles[i] = math.floor(angles[i] / angle_eps + 0.5) * angle_eps
        end

        -- dedupe angles
        do
            local i = #angles
            while i > 1 do
                local a, b = angles[i], angles[i - 1]
                if math.abs(a - b) < angle_eps then
                    table.remove(angles, i)
                end
                i = i - 1
            end
        end

        local subsegments = {}
        local tris = {}

        local current_edge = nil
        local current_start_x, current_start_y = nil, nil
        local current_end_x, current_end_y = nil, nil

        local function push_current()
            if current_edge ~= nil
                and (not compute_polygon or edge_to_is_bound[current_edge] ~= true)
                and current_start_x ~= nil
            then
                if math.distance(current_start_x, current_start_y, current_end_x, current_end_y) > 1 then
                    table.insert(subsegments, {
                        edge = current_edge,
                        subsegment = { current_start_x, current_start_y, current_end_x, current_end_y }
                    })
                end
            end
            current_edge = nil
        end

        local trig_cache = table.new(0, 6 * #angles)
        local cos = function(angle)
            local value = trig_cache[angle]
            if value == nil then
                value = math.cos(angle)
                trig_cache[angle] = value
            end
            return value
        end

        local sin = function(angle)
            return cos((angle - _HALF_PI) % _TAU)
        end

        if #angles > 0 then
            -- precompute sector midpoints in sweep order
            local sector_mid_angles = table.new(#angles, 0)
            for i = 1, #angles do
                local angle1 = angles[i]
                local angle2 = angles[i % #angles + 1]

                local diff = angle2 - angle1
                if diff <= 0 then
                    diff = diff + _TAU
                end

                sector_mid_angles[i] = angle1 + (diff / 2)
            end

            -- The quantized angles should describe one ordered revolution.
            -- Fall back to the original scan if extreme quantization breaks
            -- that ordering.
            local sector_mid_angles_sorted = true
            for i = 2, #sector_mid_angles do
                if sector_mid_angles[i] < sector_mid_angles[i - 1] then
                    sector_mid_angles_sorted = false
                    break
                end
            end

            local function _lower_bound(list, value)
                local low, high = 1, #list + 1
                while low < high do
                    local mid = math.floor((low + high) / 2)
                    if list[mid] < value then
                        low = mid + 1
                    else
                        high = mid
                    end
                end
                return low
            end

            local function _upper_bound(list, value)
                local low, high = 1, #list + 1
                while low < high do
                    local mid = math.floor((low + high) / 2)
                    if list[mid] <= value then
                        low = mid + 1
                    else
                        high = mid
                    end
                end
                return low
            end

            -- Build start/end events for the sectors in which each edge
            -- can intersect a ray. Midpoints are unwrapped in sweep order,
            -- so intervals crossing the sweep boundary are represented by
            -- two clipped intervals when necessary.
            local edge_start_events = {}
            local edge_end_events = {}
            local sweep_start = sector_mid_angles[1]
            local sweep_end = sector_mid_angles[#angles]

            local function add_edge_interval(edge_i, start_angle, end_angle)
                local first_sector = _lower_bound(sector_mid_angles, start_angle)
                local last_sector = _upper_bound(sector_mid_angles, end_angle) - 1

                if first_sector <= last_sector
                    and first_sector <= #angles
                    and last_sector >= 1
                then
                    local start_event = edge_start_events[first_sector]
                    if start_event == nil then
                        start_event = {}
                        edge_start_events[first_sector] = start_event
                    end
                    table.insert(start_event, edge_i)

                    local end_event = edge_end_events[last_sector]
                    if end_event == nil then
                        end_event = {}
                        edge_end_events[last_sector] = end_event
                    end
                    table.insert(end_event, edge_i)
                end
            end

            if sector_mid_angles_sorted then
                for edge_i = 1, #edges do
                    local idx = 2 * edge_i - 1
                    local interval_start = edge_angle_ranges[idx + 0]
                    local interval_end = edge_angle_ranges[idx + 1]
                    if interval_end < interval_start then
                        interval_end = interval_end + _TAU
                    end

                    -- Intersect the periodic copies of the angular interval
                    -- with the range covered by this sweep's sector midpoints.
                    local first_offset = math.ceil((sweep_start - interval_end) / _TAU)
                    local last_offset = math.floor((sweep_end - interval_start) / _TAU)
                    for offset = first_offset, last_offset do
                        local start_angle = interval_start + offset * _TAU
                        local end_angle = interval_end + offset * _TAU

                        if start_angle < sweep_start then
                            start_angle = sweep_start
                        end
                        if end_angle > sweep_end then
                            end_angle = sweep_end
                        end

                        add_edge_interval(edge_i, start_angle, end_angle)
                    end
                end
            end

            local active_edges = {}
            local active_positions = {}

            local function add_active_edge(edge_i)
                if active_positions[edge_i] == nil then
                    local index = #active_edges + 1
                    active_edges[index] = edge_i
                    active_positions[edge_i] = index
                end
            end

            local function remove_active_edge(edge_i)
                local index = active_positions[edge_i]
                if index ~= nil then
                    local last_index = #active_edges
                    local last_edge_i = active_edges[last_index]

                    active_edges[index] = last_edge_i
                    active_positions[last_edge_i] = index
                    active_edges[last_index] = nil
                    active_positions[edge_i] = nil
                end
            end

            for i = 1, #angles do
                local angle1 = angles[i]
                local angle2 = angles[i % #angles + 1]
                local mid_angle = math.normalize_angle(sector_mid_angles[i])

                if sector_mid_angles_sorted then
                    local start_event = edge_start_events[i]
                    if start_event ~= nil then
                        for j = 1, #start_event do
                            add_active_edge(start_event[j])
                        end
                    end
                end

                -- Only test edges whose angular intervals cover this sector.
                local min_distance = math.huge
                local min_edge = nil
                local min_edge_i = math.huge
                local candidate_count = #active_edges
                if not sector_mid_angles_sorted then
                    candidate_count = #edges
                end

                for candidate_i = 1, candidate_count do
                    local edge_i = candidate_i
                    if sector_mid_angles_sorted then
                        edge_i = active_edges[candidate_i]
                    end

                    local idx = 2 * edge_i - 1
                    if sector_mid_angles_sorted
                        or _angle_in_range(mid_angle, edge_angle_ranges[idx + 0], edge_angle_ranges[idx + 1])
                    then
                        local edge = edges[edge_i]
                        local distance = _ray_line_intersect(
                            true,
                            x, y,
                            cos(mid_angle), sin(mid_angle),
                            get_segment(edge)
                        )

                        -- Preserve the original edge-order tie break.
                        if distance ~= nil
                            and (distance < min_distance or (distance == min_distance and edge_i < min_edge_i))
                        then
                            min_distance = distance
                            min_edge = edge
                            min_edge_i = edge_i
                        end
                    end
                end

                if min_edge ~= nil then
                    local hit1_x, hit1_y = _ray_line_intersect(
                        false, x, y,
                        cos(angle1), sin(angle1),
                        get_segment(min_edge)
                    )

                    local hit2_x, hit2_y = _ray_line_intersect(
                        false,
                        x, y,
                        cos(angle2), sin(angle2),
                        get_segment(min_edge)
                    )

                    if hit1_x and hit2_x then
                        if compute_polygon then
                            table.insert(tris, { x, y, hit1_x, hit1_y, hit2_x, hit2_y })
                        end

                        if min_edge ~= current_edge then
                            -- segment changed: push subsegment, start new
                            push_current()
                            current_edge = min_edge
                            current_start_x, current_start_y = hit1_x, hit1_y
                            current_end_x, current_end_y = hit2_x, hit2_y
                        else
                            -- extend subsegment
                            current_end_x, current_end_y = hit2_x, hit2_y
                        end
                    end
                else
                    -- end of regular segment, push subsegment
                    push_current()
                end

                if sector_mid_angles_sorted then
                    local end_event = edge_end_events[i]
                    if end_event ~= nil then
                        for j = 1, #end_event do
                            remove_active_edge(end_event[j])
                        end
                    end
                end
            end

            -- push final unfinished segment
            push_current()
        end

        -- merge subsegment going across sweep start / end
        if #subsegments > 1 and subsegments[1].edge == subsegments[#subsegments].edge then
            local first = table.remove(subsegments, 1)
            local last = subsegments[#subsegments]
            last.subsegment[3] = first.subsegment[3]
            last.subsegment[4] = first.subsegment[4]
        end

        self._cache = {
            subsegments = subsegments,
            tris = tris
        }
        self._cache_hash = hash

        return subsegments, tris
    end
end