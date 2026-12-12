require "common.random"
require "overworld.visibility_query"
require "overworld.contour_manager"

function benchmark_spatial_query()
    local n_tiles_per_axis = 5
    local tile_size = 256
    local n_vertices_per_tile = 256
    local n_warmup = 1000
    local n_measurements = 1e5
    local world_size = n_tiles_per_axis * tile_size

    local was_recording = rt.Profiler:get_is_recording()
    if was_recording then
        rt.Profiler:set_is_recording(false)
    end

    local objects = {}
    local visibility_entries = {}
    for tile_y = 0, n_tiles_per_axis - 1 do
        for tile_x = 0, n_tiles_per_axis - 1 do
            rt.log("tile: ", tile_x, " ", tile_y)

            local center_x = (tile_x + 0.5) * tile_size
            local center_y = (tile_y + 0.5) * tile_size
            local radius = tile_size * 0.4
            local vertices = table.new(2 * n_vertices_per_tile, 0)
            local visibility_vertices = table.new(2 * n_vertices_per_tile + 2, 0)

            for vertex_i = 1, n_vertices_per_tile do
                local angle = (vertex_i - 1) / n_vertices_per_tile * math.tau
                local x = center_x + math.cos(angle) * radius
                local y = center_y + math.sin(angle) * radius
                local index = 2 * vertex_i - 1
                vertices[index + 0] = x
                vertices[index + 1] = y
                visibility_vertices[index + 0] = x
                visibility_vertices[index + 1] = y
            end

            visibility_vertices[2 * n_vertices_per_tile + 1] = vertices[1]
            visibility_vertices[2 * n_vertices_per_tile + 2] = vertices[2]

            local contour = rt.Polyline(vertices)
            table.insert(objects, {
                contour = contour,
                get_contour = function(self)
                    return self.contour
                end
            })

            table.insert(visibility_entries, {
                contour = visibility_vertices,
                is_dynamic = false
            })
        end
    end

    rt.log("initializing contour manager...")
    local now = love.timer.getTime()
    local contour_manager = ow.ContourManager:initialize(objects)
    rt.log("done (", (love.timer.getTime() - now) / (1 / 60), ")")

    rt.log("initializing visibility query...")
    now = love.timer.getTime()
    local visibility_query = ow.VisibilityQuery()
    visibility_query:initialize(visibility_entries)
    rt.log("done (", (love.timer.getTime() - now) / (1 / 60), ")")

    local query_cases = {
        {
            name = "combined density",
            aabb = rt.AABB(0, 0, world_size, world_size),
            contour_region = "ContourManager:get_segments_in_aabb",
            visibility_region = "VisibilityQuery:get_segments_in_aabb"
        }
    }

    for _, query in ipairs(query_cases) do
        local aabb = query.aabb
        local contour_result = contour_manager:get_segments_in_aabb(
            aabb.x, aabb.y, aabb.width, aabb.height
        )
        local visibility_result = visibility_query:get_segments_in_area(
            aabb
        )

        query.contour_count = #contour_result
        query.visibility_count = #visibility_result

        local status = "match"
        if query.contour_count ~= query.visibility_count then
            status = "mismatch"
        end

        rt.log(
            "benchmark_spatial_query: ", query.name,
            " results: ContourManager=", query.contour_count,
            ", VisibilityQuery=", query.visibility_count,
            " (", status, ")"
        )
    end

    for iteration = 1, n_warmup do
        for _, query in ipairs(query_cases) do
            local aabb = query.aabb
            contour_manager:get_segments_in_aabb(
                aabb.x, aabb.y, aabb.width, aabb.height
            )
            visibility_query:get_segments_in_area(
                aabb
            )
        end
    end

    for _, query in ipairs(query_cases) do
        rt.Profiler._data[query.contour_region] = nil
        rt.Profiler._data[query.visibility_region] = nil
        rt.Profiler._frame_data[query.contour_region] = nil
        rt.Profiler._frame_data[query.visibility_region] = nil
    end

    rt.Profiler:set_is_recording(true)
    for iteration = 1, n_measurements do
        println("\r", iteration, " / ", n_measurements)
        for _, query in ipairs(query_cases) do
            local x, y = rt.random.vec2(0, world_size)
            local w, h = rt.random.vec2(10, world_size)
            local aabb = rt.AABB(x, y, w, h)

            rt.Profiler:start_region("box2d")
            visibility_query:get_segments_in_area(
                aabb
            )
            rt.Profiler:end_region("box2d")

            rt.Profiler:start_region("rt.BVH")
            contour_manager:get_segments_in_aabb(
                x, y, w, h
            )
            rt.Profiler:end_region("rt.BVH")
        end
    end
    rt.Profiler:set_is_recording(was_recording)

    println("benchmark_spatial_query: measurements per query: ", n_measurements)
    println(rt.Profiler:report())
end

love.load = function(args)
    benchmark_spatial_query()
    exit(0)
end

love.update = function(delta)
    if rt.SceneManager ~= nil then
        rt.SceneManager:update(delta)
    end
end

love.draw = function()
    if rt.SceneManager ~= nil then
        rt.SceneManager:draw()
    end
end

love.resize = function(width, height)
    if rt.SceneManager ~= nil then
        rt.SceneManager:resize()
    end
end
