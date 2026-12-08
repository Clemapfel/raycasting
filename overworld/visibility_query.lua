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

--- @brief
---
--- input format: {
---     contour : Table<Number>
---     is_dynamic : Boolean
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

    local create_raw = function(entry, contour_segment_i, ax, ay, bx, by)
        meta.typecheck(
            entry, mt.Table,
            contour_segment_i, mt.Integer,
            ax, mt.Number, ay, mt.Number, bx, mt.Number, by, mt.Number
        )
        return {
            segment = { ax, ay, bx, by },
            splits = {}, -- list of t values where this segment must be cut
            entry = entry,
            contour_segment_i = contour_segment_i
        }
    end

    -- collect segments from contours
    local raw_segments = {}
    for _, entry in ipairs(entries) do
        local contour = entry.contour
        for i = 1, #contour - 2, 2 do
            table.insert(raw_segments, create_raw(entry, math.floor((i + 1) / 2),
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
        for b_i = a_i + 1, #raw_segments do
            local a = raw_segments[a_i]
            local b = raw_segments[b_i]
            local t, u = _segment_intersection(a.segment, b.segment)

            if t ~= nil and u ~= nil then
                table.insert(a.splits, t)
                table.insert(b.splits, u)
            end
        end
    end

    -- dedupe points
    local t_eps = 1e-4
    for entry in values(raw_segments) do
        table.sort(entry.splits)
        entry.splits = _dedupe(entry.splits, t_eps)
    end

    local create_final = function(entry, contour_segment_i, t_start, t_end, ax, ay, bx, by)
        return {
            segment = { ax, ay, bx, by },
            entry = entry,
            contour_segment_i = contour_segment_i,
            t_start = t_start,
            t_end = t_end
        }
    end

    -- compute final split segments
    local final_segments = {}
    for raw in values(raw_segments) do
        if #raw.splits == 0 then
            table.insert(final_segments, create_final(
                raw.entry, raw.contour_segment_i, 0, 1, table.unpack(raw.segment)
            ))
        else
            local raw_x1, raw_y1, raw_x2, raw_y2 = table.unpack(raw.segment)
            local dx, dy = raw_x2 - raw_x1, raw_y2 - raw_y1

            local previous_x, previous_y = raw_x1, raw_y1
            local previous_t = 0

            for _, t in ipairs(raw.splits) do
                local px, py = raw_x1 + t * dx, raw_y1 + t * dy
                table.insert(final_segments, create_final(raw.entry,
                    raw.contour_segment_i, previous_t, t,
                    previous_x, previous_y, px, py
                ))

                previous_x, previous_y = px, py
                previous_t = t
            end

            if 1 - previous_t > t_eps then
                table.insert(final_segments, create_final(raw.entry,
                    raw.contour_segment_i, previous_t, 1,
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
        if final.entry.is_dynamic then
            body = entry_to_body[final.entry]
            if body == nil then
                body = love.physics.newBody(self._world, 0, 0, b2.BodyType.STATIC)
                entry_to_body[final.entry] = body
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
            contour_segment_i = final.contour_segment_i,
            t_start = final.t_start,
            t_end = final.t_end,
            set_offset = function(self, x, y)
                meta.typecheck(self, mt.Table, x, mt.Number, y, mt.Number)
                if body ~= nil then
                    body:setPosition(x, y)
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

--- @brief Get all line segments intersecting an axis-aligned bounding box.
--- Each result contains a world-space `segment` and a unit normal pointing
--- toward the query point (`px`, `py`). Connected polyline endpoints also expose
--- `start_normal_x/y` and `end_normal_x/y`; nil values indicate open endpoints.
function ow.VisibilityQuery:get_visible_segments(px, py, aabb)
    meta.typecheck(aabb, rt.AABB, px, mt.Number, py, mt.Number)

    local shapes = self._world:getShapesInArea(
        aabb.x,
        aabb.y,
        aabb.x + aabb.width,
        aabb.y + aabb.height
    )

    local result = {}
    local point_eps = 1e-4
    local parameter_eps = 1e-4

    local get_normal_towards_query = function(ax, ay, bx, by)
        local dx, dy = bx - ax, by - ay
        local length = math.magnitude(dx, dy)
        if length <= 1e-12 then return nil end

        local nx, ny = -dy / length, dx / length
        local midpoint_x = (ax + bx) * 0.5
        local midpoint_y = (ay + by) * 0.5
        if math.dot(nx, ny, px - midpoint_x, py - midpoint_y) < 0 then
            nx, ny = -nx, -ny
        end
        return nx, ny
    end

    local get_join_normal = function(vx, vy, first_nx, first_ny, second_nx, second_ny)
        local nx = first_nx + second_nx
        local ny = first_ny + second_ny
        local length = math.magnitude(nx, ny)
        if length > 1e-6 then
            return nx / length, ny / length
        end

        -- Opposing face normals have no stable bisector. Choose the face whose
        -- normal points more directly toward the query point, as in the
        -- connected-contour query below.
        local to_query_x = px - vx
        local to_query_y = py - vy
        local first_dot = first_nx * to_query_x + first_ny * to_query_y
        local second_dot = second_nx * to_query_x + second_ny * to_query_y
        if first_dot > second_dot then
            return first_nx, first_ny
        end
        return second_nx, second_ny
    end

    local get_source_segment_normal = function(entry, segment_i, offset_x, offset_y)
        local contour = entry.contour
        local i = 2 * segment_i - 1
        return get_normal_towards_query(
            contour[i] + offset_x, contour[i + 1] + offset_y,
            contour[i + 2] + offset_x, contour[i + 3] + offset_y
        )
    end

    for _, shape in ipairs(shapes) do
        local userdata = shape:getUserData()
        local ax, ay, bx, by = table.unpack(userdata.segment)
        local offset_x, offset_y = 0, 0

        if userdata.body ~= nil then
            offset_x, offset_y = userdata.body:getPosition()
            ax = ax + offset_x
            ay = ay + offset_y
            bx = bx + offset_x
            by = by + offset_y
        end

        local normal_x, normal_y = get_normal_towards_query(ax, ay, bx, by)
        if normal_x ~= nil then
            local entry = userdata.entry
            local contour = entry.contour
            local n_source_segments = (#contour - 2) / 2
            local is_closed = math.abs(contour[1] - contour[#contour - 1]) <= point_eps
                and math.abs(contour[2] - contour[#contour]) <= point_eps

            local start_normal_x, start_normal_y
            if userdata.t_start > parameter_eps then
                -- This endpoint was introduced by splitting a source edge.
                -- The preceding piece belongs to the same straight polyline run.
                start_normal_x, start_normal_y = normal_x, normal_y
            else
                local previous_segment_i = userdata.contour_segment_i - 1
                if previous_segment_i < 1 and is_closed then
                    previous_segment_i = n_source_segments
                end

                if previous_segment_i >= 1 then
                    local previous_nx, previous_ny = get_source_segment_normal(
                        entry, previous_segment_i, offset_x, offset_y
                    )
                    if previous_nx ~= nil then
                        start_normal_x, start_normal_y = get_join_normal(
                            ax, ay, previous_nx, previous_ny, normal_x, normal_y
                        )
                    end
                end
            end

            local end_normal_x, end_normal_y
            if userdata.t_end < 1 - parameter_eps then
                -- This endpoint was introduced by splitting a source edge.
                end_normal_x, end_normal_y = normal_x, normal_y
            else
                local next_segment_i = userdata.contour_segment_i + 1
                if next_segment_i > n_source_segments and is_closed then
                    next_segment_i = 1
                end

                if next_segment_i <= n_source_segments then
                    local next_nx, next_ny = get_source_segment_normal(
                        entry, next_segment_i, offset_x, offset_y
                    )
                    if next_nx ~= nil then
                        end_normal_x, end_normal_y = get_join_normal(
                            bx, by, normal_x, normal_y, next_nx, next_ny
                        )
                    end
                end
            end

            table.insert(result, {
                segment = { ax, ay, bx, by },
                normal_x = normal_x,
                normal_y = normal_y,
                start_normal_x = start_normal_x,
                start_normal_y = start_normal_y,
                end_normal_x = end_normal_x,
                end_normal_y = end_normal_y
            })
        end
    end

    return result
end

--- @brief Get connected contour portions intersecting an axis-aligned bounding box.
--- Each result is one connected polyline (disconnected portions of the same
--- source contour are returned as separate items). `vertices` and `normals` are
--- flat x/y arrays with one unit normal per vertex. Open endpoints use the
--- adjacent segment normal; closed contours share a smoothed seam normal.
function ow.VisibilityQuery:get_visible_contours(px, py, aabb)
    meta.typecheck(aabb, rt.AABB, px, mt.Number, py, mt.Number)

    local shapes = self._world:getShapesInArea(
        aabb.x,
        aabb.y,
        aabb.x + aabb.width,
        aabb.y + aabb.height
    )

    local entry_to_segments = {}
    local entry_order = {}
    for _, shape in ipairs(shapes) do
        local userdata = shape:getUserData()
        local ax, ay, bx, by = table.unpack(userdata.segment)

        if userdata.body ~= nil then
            local offset_x, offset_y = userdata.body:getPosition()
            ax = ax + offset_x
            ay = ay + offset_y
            bx = bx + offset_x
            by = by + offset_y
        end

        local dx, dy = bx - ax, by - ay
        local length = math.magnitude(dx, dy)
        if length > 1e-12 then
            local normal_x, normal_y = -dy / length, dx / length
            local midpoint_x = (ax + bx) * 0.5
            local midpoint_y = (ay + by) * 0.5
            if dx * (py - midpoint_y) - dy * (px - midpoint_x) < 0 then
                normal_x = -normal_x
                normal_y = -normal_y
            end

            local entry = userdata.entry
            local segments = entry_to_segments[entry]
            if segments == nil then
                segments = {}
                entry_to_segments[entry] = segments
                table.insert(entry_order, entry)
            end

            table.insert(segments, {
                ax = ax, ay = ay,
                bx = bx, by = by,
                normal_x = normal_x,
                normal_y = normal_y,
                contour_segment_i = userdata.contour_segment_i,
                t_start = userdata.t_start,
                t_end = userdata.t_end
            })
        end
    end

    local result = {}
    local point_eps = 1e-4
    local parameter_eps = 1e-4

    local points_match = function(ax, ay, bx, by)
        return math.abs(ax - bx) <= point_eps and math.abs(ay - by) <= point_eps
    end

    local is_contiguous = function(a, b)
        if not points_match(a.bx, a.by, b.ax, b.ay) then
            return false
        end

        if a.contour_segment_i == b.contour_segment_i then
            return math.abs(a.t_end - b.t_start) <= parameter_eps
        end

        return b.contour_segment_i == a.contour_segment_i + 1
            and a.t_end >= 1 - parameter_eps
            and b.t_start <= parameter_eps
    end

    local append_segments = function(target, source)
        for i = 1, #source do
            table.insert(target, source[i])
        end
    end

    for _, entry in ipairs(entry_order) do
        local segments = entry_to_segments[entry]
        table.sort(segments, function(a, b)
            if a.contour_segment_i == b.contour_segment_i then
                return a.t_start < b.t_start
            end
            return a.contour_segment_i < b.contour_segment_i
        end)

        local chains = {}
        local current = nil
        local previous = nil
        for _, segment in ipairs(segments) do
            if previous == nil or not is_contiguous(previous, segment) then
                current = {}
                table.insert(chains, current)
            end

            table.insert(current, segment)
            previous = segment
        end

        -- A closed source contour can have its visible run split by the
        -- arbitrary start index of the contour. Join the two runs at the seam.
        if #chains > 1 then
            local first = chains[1]
            local last = chains[#chains]
            local first_segment = first[1]
            local last_segment = last[#last]
            local n_source_segments = (#entry.contour - 2) / 2
            if first_segment.contour_segment_i == 1
                and first_segment.t_start <= parameter_eps
                and last_segment.contour_segment_i == n_source_segments
                and last_segment.t_end >= 1 - parameter_eps
                and points_match(last_segment.bx, last_segment.by, first_segment.ax, first_segment.ay)
            then
                local merged = {}
                append_segments(merged, last)
                append_segments(merged, first)
                chains[#chains] = nil
                chains[1] = merged
            end
        end

        for _, chain in ipairs(chains) do
            if #chain > 0 then
                local vertices = { chain[1].ax, chain[1].ay }
                local segment_normals = {}
                for _, segment in ipairs(chain) do
                    table.insert(vertices, segment.bx)
                    table.insert(vertices, segment.by)
                    table.insert(segment_normals, { segment.normal_x, segment.normal_y })
                end

                local n_vertices = #vertices / 2
                local is_closed = points_match(
                    vertices[1], vertices[2],
                    vertices[#vertices - 1], vertices[#vertices]
                )
                local normals = {}

                for vertex_i = 1, n_vertices do
                    local previous_normal
                    local next_normal

                    if vertex_i == 1 then
                        next_normal = segment_normals[1]
                        if is_closed then
                            previous_normal = segment_normals[#segment_normals]
                        end
                    elseif vertex_i == n_vertices then
                        previous_normal = segment_normals[#segment_normals]
                        if is_closed then
                            next_normal = segment_normals[1]
                        end
                    else
                        previous_normal = segment_normals[vertex_i - 1]
                        next_normal = segment_normals[vertex_i]
                    end

                    local nx, ny
                    if previous_normal == nil then
                        nx, ny = next_normal[1], next_normal[2]
                    elseif next_normal == nil then
                        nx, ny = previous_normal[1], previous_normal[2]
                    else
                        nx = previous_normal[1] + next_normal[1]
                        ny = previous_normal[2] + next_normal[2]
                        local length = math.magnitude(nx, ny)

                        if length > 1e-6 then
                            nx, ny = nx / length, ny / length
                        else
                            -- Opposing face normals do not define a stable
                            -- bisector. Keep the normal from the nearer face.
                            local vx = vertices[2 * vertex_i - 1]
                            local vy = vertices[2 * vertex_i]
                            local to_query_x = px - vx
                            local to_query_y = py - vy
                            local previous_dot = previous_normal[1] * to_query_x
                                + previous_normal[2] * to_query_y
                            local next_dot = next_normal[1] * to_query_x
                                + next_normal[2] * to_query_y
                            if previous_dot > next_dot then
                                nx, ny = previous_normal[1], previous_normal[2]
                            else
                                nx, ny = next_normal[1], next_normal[2]
                            end
                        end
                    end

                    table.insert(normals, nx)
                    table.insert(normals, ny)
                end

                table.insert(result, {
                    vertices = vertices,
                    normals = normals,
                    is_closed = is_closed,
                    entry = entry
                })
            end
        end
    end

    return result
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
    --- Each returned item contains `normal`, a unit vector pointing toward the query origin.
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

        -- Return a unit normal for the segment, choosing the side that contains
        -- the query origin. If the origin lies on the line, use the left normal.
        local function get_normal_towards_origin(ax, ay, bx, by, length)
            local dx, dy = bx - ax, by - ay
            if length <= 1e-12 then
                return 0, 0
            end

            local nx, ny = -dy / length, dx / length
            local midpoint_x = (ax + bx) * 0.5
            local midpoint_y = (ay + by) * 0.5

            -- The sign of this cross product selects the side of the line
            -- containing the origin without another normalization or sqrt.
            if dx * (y - midpoint_y) - dy * (x - midpoint_x) < 0 then
                nx, ny = -nx, -ny
            end

            return nx, ny
        end

        local function push_current()
            if current_edge ~= nil
                and (not compute_polygon or edge_to_is_bound[current_edge] ~= true)
                and current_start_x ~= nil
            then
                local dx = current_end_x - current_start_x
                local dy = current_end_y - current_start_y
                local length = math.magnitude(dx, dy)
                if length > 1 then
                    local segment = { current_start_x, current_start_y, current_end_x, current_end_y }
                    local normal_x, normal_y = get_normal_towards_origin(
                        current_start_x, current_start_y,
                        current_end_x, current_end_y,
                        length
                    )

                    table.insert(subsegments, {
                        edge = current_edge,
                        subsegment = segment,
                        normal_x = normal_x,
                        normal_y = normal_y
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

            -- The wrapped segment changed endpoints, so refresh its normal.
            local ax, ay = last.subsegment[1], last.subsegment[2]
            local bx, by = last.subsegment[3], last.subsegment[4]
            local dx, dy = bx - ax, by - ay
            last.normal_x, last.normal_y = get_normal_towards_origin(ax, ay, bx, by, math.magnitude(dx, dy))
        end

        self._cache = {
            subsegments = subsegments,
            tris = tris
        }
        self._cache_hash = hash

        return subsegments, tris
    end
end