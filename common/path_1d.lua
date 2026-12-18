--- @class rt.Path1D
--- @brief arc-length parameterized chain of line segments for scalar values, unlike spline, extremely fast to evaluate
rt.Path1D = meta.class("Path1D")

local _from = 1
local _to = 2
local _delta = 3
local _direction = 4
local _fraction = 5
local _fraction_length = 6
local _derivative = 7

--- @brief
function rt.Path1D:instantiate(points, ...)
    if points == nil then
        points = { 0, 0 }
    elseif meta.is_number(points) then
        points = { points, ... }
    end

    local out = meta.install(self, {
        _points = points,
        _entries = {},
        _n_points = #points,
        _n_entries = 0,
        _length = 0,
        _use_arclength = false
    })
    out:create_from(points)
    return out
end

--- @brief recompute internal segment entries from current points
function rt.Path1D:_update()
    local entries = {}
    local points = self._points
    local n_points = self._n_points
    local total_length = 0
    local n_entries = 0

    -- create entries for each line segment
    for i = 1, n_points - 1 do
        local from = points[i]
        local to = points[i + 1]
        local delta = to - from
        local distance = math.abs(delta)
        local direction = 0
        if delta > 0 then
            direction = 1
        elseif delta < 0 then
            direction = -1
        end

        n_entries = n_entries + 1
        entries[n_entries] = {
            [ _from ] = from,
            [ _to ] = to,
            [ _delta ] = delta,
            [ _direction ] = direction,
            [ _fraction ] = distance,
            [ _fraction_length ] = 0
        }
        total_length = total_length + distance
    end

    if n_entries == 1 then
        entries[1][_fraction] = 0
        entries[1][_fraction_length] = 1
    elseif n_entries > 1 then
        if self._use_arclength then
            if total_length > 0 then
                local cumulative_distance = 0
                for i = 1, n_entries do
                    local entry = entries[i]
                    local distance = entry[_fraction]
                    entry[_fraction] = cumulative_distance / total_length

                    if i < n_entries then
                        local next_cumulative_distance = cumulative_distance + distance
                        entry[_fraction_length] = (next_cumulative_distance - cumulative_distance) / total_length
                    else
                        entry[_fraction_length] = (total_length - cumulative_distance) / total_length
                    end

                    cumulative_distance = cumulative_distance + distance
                end
            else
                -- handle the degenerate case where every segment has zero length
                for i = 1, n_entries do
                    local entry = entries[i]
                    entry[_fraction] = i == 1 and 0 or 1
                    entry[_fraction_length] = 0
                end
            end
        else
            -- use equal parameter intervals for every segment
            local fraction_per_segment = 1 / n_entries
            for i = 1, n_entries do
                local entry = entries[i]
                entry[_fraction] = (i - 1) * fraction_per_segment
                entry[_fraction_length] = fraction_per_segment
            end
        end
    end

    self._entries = entries
    self._n_entries = n_entries
    self._length = total_length

    self:_update_derivatives()
end

--- @brief
function rt.Path1D:_update_derivatives()
    for i = 1, self._n_entries do
        local entry = self._entries[i]
        local fraction_length = entry[_fraction_length]

        if fraction_length < math.eps then
            -- degenerate segment: no parameter range, derivative is undefined
            entry[_derivative] = 0
        else
            entry[_derivative] = entry[_delta] / fraction_length
        end
    end
end

--- @brief binary search segment by global parameter t in [0, 1]
function rt.Path1D:_find_segment(t)
    local entries = self._entries
    local n_entries = self._n_entries

    if n_entries == 0 then
        return nil
    end

    if n_entries == 1 then
        return entries[1]
    end

    if t <= 0 then
        return entries[1]
    elseif t >= 1 then
        return entries[n_entries]
    end

    local low = 1
    local high = n_entries

    while low <= high do
        local mid = math.floor((low + high) / 2)
        local entry = entries[mid]
        local entry_end = entry[_fraction] + entry[_fraction_length]
        local is_last = mid == n_entries

        if t >= entry[_fraction] and (t < entry_end or (is_last and t <= entry_end)) then
            return entry
        elseif t < entry[_fraction] then
            high = mid - 1
        else
            low = mid + 1
        end
    end

    return entries[math.clamp(low, 1, n_entries)]
end

--- @brief get value at parameter t in [0, 1]
function rt.Path1D:at(t)
    t = math.clamp(t, 0, 1)

    local segment = self:_find_segment(t)
    if segment[_fraction_length] < math.eps then
        return segment[_from]
    end

    local local_t = (t - segment[_fraction]) / segment[_fraction_length]
    return segment[_from] + local_t * segment[_delta]
end

--- @brief get segment endpoints (from, to) at parameter t
function rt.Path1D:get_segment(t)
    local segment = self:_find_segment(math.clamp(t, 0, 1))
    return segment[_from], segment[_to]
end

--- @brief
function rt.Path1D:get_derivative_at(t)
    local segment = self:_find_segment(math.clamp(t, 0, 1))
    if segment == nil then return 0 end
    return segment[_derivative]
end

--- @brief
function rt.Path1D:get_unit_tangent_at(t)
    local segment = self:_find_segment(math.clamp(t, 0, 1))
    if segment == nil then return 0 end
    return segment[_direction]
end

--- @brief internal creator handling resampling and parameterization
function rt.Path1D:_create_from(reparameterize_as_uniform, use_arclength, points, ...)
    if meta.is_number(points) then
        points = { points, ... }
    end

    if points == nil or #points < 1 then
        points = { 0, 0 }
    elseif #points < 2 then
        points[2] = points[1]
    end

    local n_points = #points
    rt.assert(n_points >= 2, "In rt.Path1D: expected at least two values")

    -- resample at equal distances along the path when requested
    if reparameterize_as_uniform then
        local distances = { 0 }
        local total_length = 0

        for i = 1, n_points - 1 do
            total_length = total_length + math.abs(points[i + 1] - points[i])
            distances[i + 1] = total_length
        end

        if total_length > 0 then
            local uniform_points = {}
            local target_spacing = total_length / (n_points - 1)
            local num_segments = n_points - 1
            local segment_idx = 1

            uniform_points[1] = points[1]

            for i = 1, n_points - 2 do
                local target_distance = i * target_spacing

                -- advance through the cumulative distances in order
                while segment_idx < num_segments and target_distance > distances[segment_idx + 1] do
                    segment_idx = segment_idx + 1
                end

                local segment_start_distance = distances[segment_idx]
                local segment_end_distance = distances[segment_idx + 1]
                local segment_length = segment_end_distance - segment_start_distance
                local local_t = (target_distance - segment_start_distance) / segment_length
                local from = points[segment_idx]
                local delta = points[segment_idx + 1] - from

                uniform_points[i + 1] = from + local_t * delta
            end

            uniform_points[n_points] = points[n_points]
            points = uniform_points
            n_points = #points
        end
    end

    self._points = points
    self._n_points = n_points
    self._use_arclength = use_arclength
    self:_update()
    return self
end

--- @brief create from values, uniform parameterization
function rt.Path1D:create_from(...)
    return self:_create_from(
        false, -- do not resample
        false, -- use uniform parameterization
        ...
    )
end

--- @brief create from values, arc-length parameterization without resampling
function rt.Path1D:create_from_and_reparameterize(...)
    return self:_create_from(
        false,
        true,
        ...
    )
end

--- @brief create from values, resample to equal distances and use arc-length parameterization
function rt.Path1D:create_from_and_resample(...)
    return self:_create_from(
        true,
        true,
        ...
    )
end

--- @brief return the underlying scalar values
function rt.Path1D:get_points()
    return self._points
end

--- @brief get the number of scalar values in the path
function rt.Path1D:get_n_points()
    return self._n_points
end

--- @brief get total path length (total variation in 1D)
function rt.Path1D:get_length()
    return self._length
end

--- @brief override parameterization with custom per-segment fractions
--- @param ... Number of values equal to number of segments, must sum to 1
function rt.Path1D:override_parameterization(...)
    local n_args = select("#", ...)
    if n_args ~= self._n_entries then
        rt.error("In rt.Path1D.override_parameterization: expected `", self._n_entries, "` parameters, got `", n_args, "`")
        return
    end

    local total = 0
    local args = { ... }

    for i = 1, n_args do
        local arg = args[i]
        if type(arg) ~= "number" or arg < 0 then
            rt.error("In rt.Path1D.override_parameterization: parameter ", i, " must be a non-negative number")
            return
        end
        total = total + arg
    end

    if math.abs(total - 1) > 1e-10 then
        rt.error("In rt.Path1D.override_parameterization: total of override parameters is `", total, "`, but `1` was expected")
        return
    end

    local fraction = 0
    for i = 1, self._n_entries do
        local entry = self._entries[i]
        entry[_fraction] = fraction
        entry[_fraction_length] = args[i]
        fraction = fraction + args[i]
    end

    self:_update_derivatives()
end

--- @brief get the number of segments in the path
function rt.Path1D:get_segment_count()
    return self._n_entries
end

--- @brief get closest value on the path and its parameter t
function rt.Path1D:get_closest_value(v)
    local entries = self._entries
    local n_entries = self._n_entries

    if n_entries == 0 then
        return nil, nil
    end

    local closest_distance_sq = math.huge
    local closest_value = nil
    local closest_t = 0
    local eps = math.eps

    for i = 1, n_entries do
        local entry = entries[i]
        local from = entry[_from]
        local delta = entry[_delta]
        local local_t

        if delta * delta < 1e-10 then
            local_t = 0.5
        else
            local_t = math.clamp((v - from) / delta, 0, 1)
        end

        local candidate = from + local_t * delta
        local distance = candidate - v
        local distance_sq = distance * distance
        local segment_t = entry[_fraction] + entry[_fraction_length] * local_t

        if distance_sq < closest_distance_sq - eps then
            closest_distance_sq = distance_sq
            closest_value = candidate
            closest_t = segment_t
        elseif math.abs(distance_sq - closest_distance_sq) <= eps and segment_t > closest_t then
            closest_distance_sq = distance_sq
            closest_value = candidate
            closest_t = segment_t
        end
    end

    return closest_value, closest_t
end

--- @brief get parameter t in [0, 1] where path:at(t) is closest to v
function rt.Path1D:get_fraction(v)
    local entries = self._entries
    local n_entries = self._n_entries

    if n_entries == 0 then
        return 0
    end

    local closest_distance_sq = math.huge
    local best_fraction = 0

    for i = 1, n_entries do
        local entry = entries[i]
        local from = entry[_from]
        local delta = entry[_delta]
        local distance = math.abs(delta)
        local direction = entry[_direction]
        local local_t
        local closest_value

        if distance < math.eps then
            local_t = 0.5
            closest_value = from
        else
            local dot = (v - from) * direction
            if dot <= 0 then
                local_t = 0
                closest_value = from
            elseif dot >= distance then
                local_t = 1
                closest_value = entry[_to]
            else
                local_t = dot / distance
                closest_value = from + direction * dot
            end
        end

        local difference = closest_value - v
        local distance_sq = difference * difference

        if distance_sq < closest_distance_sq then
            closest_distance_sq = distance_sq
            best_fraction = entry[_fraction] + entry[_fraction_length] * local_t
        end
    end

    return best_fraction
end
