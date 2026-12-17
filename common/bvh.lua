require "common.polyline"
require "common.aabb"

--- @class rt.BVH
rt.BVH = meta.class("BVH")

--- @brief
function rt.BVH:instantiate()
    self._nodes = {} -- Table<Number> flat node data
    self._query_stack = {}

    self._root = 0
    self._free_head = 0 -- next free node index, cf. _next_free_index_offset

    self._hash_to_node = {} -- Table<Hash, NodeID>
    self._next_hash = 0
    self._leaf_count = 0
    self._node_slot_count = 0

    self._updates_paused = false
    self._pending_operations = {}
    self._pending_operation_order = {}
end

local Hash_t = mt.Number

--- @enum rt.BVHObjectType
rt.BVHObjectType = meta.enum("BVHObjectType", {
    UNKNOWN = 0,
    RECTANGLE = 1,
    LINE_SEGMENT = 2,
    CIRCLE = 3
})

local _type_unknown = rt.BVHObjectType.UNKNOWN
local _type_rectangle = rt.BVHObjectType.RECTANGLE
local _type_line_segment = rt.BVHObjectType.LINE_SEGMENT
local _type_circle = rt.BVHObjectType.CIRCLE

local _min_x_offset = 1 -- aabb
local _min_y_offset = 2
local _max_x_offset = 3
local _max_y_offset = 4
local _parent_index_offset = 5  -- parent node i
local _left_index_offset = 6    -- left node i
local _right_index_offset = 7   -- right node i
local _height_offset = 8        -- distance from node to deepest descendant leaf
local _hash_offset = 9          -- node hash
local _is_active_offset = 10    -- 0 or 1, filter from spatial queries
local _data_type_offset = 11  -- line / rectangle / circle
local _data_a_offset = 12 -- line: ax, rect: x, circle: x
local _data_b_offset = 13 -- line: ay, rect: y, circle: y
local _data_c_offset = 14 -- line: bx, rect: w, circle: radius
local _data_d_offset = 15 -- line: by, rect: h, circle: unused
local _next_free_index_offset = 16 -- next free index in linked list

local _stride = _next_free_index_offset

local math_min = math.min
local math_abs = math.abs
local math_max = math.max
local math_floor = math.floor
local math_huge = math.huge

function rt.BVH:add_rectangle(x, y, width, height)
    meta.typecheck(x, mt.Number, y, mt.Number, width, mt.Number, height, mt.Number)
    return self:add_object(
        x, y, width, height,
        _type_rectangle, x, y, width, height
    )
end

function rt.BVH:add_line_segment(ax, ay, bx, by)
    meta.typecheck(ax, mt.Number, ay, mt.Number, bx, mt.Number, by, mt.Number)

    local min_x = math_min(ax, bx)
    local min_y = math_min(ay, by)
    return self:add_object(
        min_x, min_y, math_abs(bx - ax), math_abs(by - ay),
        _type_line_segment, ax, ay, bx, by
    )
end

function rt.BVH:add_circle(x, y, radius)
    meta.typecheck(x, mt.Number, y, mt.Number, radius, mt.Number)

    radius = math_abs(radius)
    local diameter = radius + radius
    return self:add_object(
        x - radius, y - radius, diameter, diameter,
        _type_circle, x, y, radius, 0
    )
end

--- @brief Returns the object's normalized AABB as an rt.AABB.
--- @return rt.AABB | nil
function rt.BVH:object_get_aabb(object_hash)
    meta.typecheck(object_hash, Hash_t)

    local node = self._hash_to_node[object_hash]
    if node == nil or node == 0 then return nil end

    local base = (node - 1) * _stride
    local nodes = self._nodes
    local min_x, min_y, max_x, max_y = nodes[base + _min_x_offset],
    nodes[base + _min_y_offset],
    nodes[base + _max_x_offset],
    nodes[base + _max_y_offset]

    return rt.AABB(
        min_x, min_y, max_x - min_x, max_y - min_y
    )
end

--- @brief Returns the object's type and type-specific properties.
--- @return rt.BVHObjectType, Number, Number, Number, Number | nil
function rt.BVH:object_get_properties(object_hash)
    meta.typecheck(object_hash, Hash_t)

    local node = self._hash_to_node[object_hash]
    if node == nil or node == 0 then return nil end

    local base = (node - 1) * _stride
    local nodes = self._nodes
    return nodes[base + _data_type_offset],
    nodes[base + _data_a_offset],
    nodes[base + _data_b_offset],
    nodes[base + _data_c_offset],
    nodes[base + _data_d_offset]
end

--- @brief Returns a flat array of hashes for all stored objects.
--- @return Table<Hash>
function rt.BVH:get_objects()
    local nodes = self._nodes
    local results = {}
    local result_count = 0

    for node = 1, self._node_slot_count do
        local base = (node - 1) * _stride
        local object_hash = nodes[base + _hash_offset]
        if object_hash ~= 0 then
            result_count = result_count + 1
            results[result_count] = object_hash
        end
    end

    return results
end

--- @brief
function rt.BVH:clear()
    self._hash_to_node = {}
    self._nodes = {}
    self._root = 0
    self._free_head = 0
    self._leaf_count = 0
    self._node_slot_count = 0
    self._pending_operations = {}
    self._pending_operation_order = {}
end

--- @brief Defers add, update, and remove operations until unpause_updates is called.
function rt.BVH:pause_updates()
    self._updates_paused = true
end

--- @brief Applies all deferred add, update, and remove operations.
--- @return Number Number of deferred object operations applied.
function rt.BVH:unpause_updates()
    if not self._updates_paused then return 0 end
    self._updates_paused = false
    return self:_apply_pending_updates()
end

--- @brief
function rt.BVH:get_height()
    if self._root == 0 then return -1 end
    return self._nodes[(self._root - 1) * _stride + _height_offset]
end

--- @brief
function rt.BVH:get_n_nodes()
    local n = self._leaf_count
    if n == 0 then return 0 end
    return 2 * n - 1
end

--- @brief
function rt.BVH:get_n_node_slots()
    return self._node_slot_count
end

--- @brief
function rt.BVH:get_n_objects()
    return self._leaf_count
end

--- @brief
function rt.BVH:has_object(object_hash)
    meta.typecheck(object_hash, Hash_t)

    local pending = self._pending_operations[object_hash]
    if pending ~= nil then return pending[1] ~= 3 end

    local node = self._hash_to_node[object_hash]
    return node ~= nil and node ~= 0
end

--- @brief enable / disable filtering of object from queries
function rt.BVH:object_set_is_active(object_hash, b)
    meta.typecheck(object_hash, Hash_t, b, mt.Boolean)

    local leaf = self._hash_to_node[object_hash]
    if leaf == nil or leaf == 0 then return false end

    local base = (leaf - 1) * _stride
    self._nodes[base + _is_active_offset] = b and 1 or 0

    return true
end

do
    local function _normalize_aabb(x, y, width, height)
        local x2 = x + width
        local y2 = y + height
        return math_min(x, x2), math_min(y, y2), math_max(x, x2), math_max(y, y2)
    end

    local function _allocate_node(self)
        local nodes = self._nodes
        local node = self._free_head
        local base

        if node ~= 0 then
            base = (node - 1) * _stride
            self._free_head = nodes[base + _next_free_index_offset]
        else
            node = self._node_slot_count + 1
            self._node_slot_count = node
            base = (node - 1) * _stride
        end

        nodes[base + _min_x_offset] = 0
        nodes[base + _min_y_offset] = 0
        nodes[base + _max_x_offset] = 0
        nodes[base + _max_y_offset] = 0
        nodes[base + _parent_index_offset] = 0
        nodes[base + _left_index_offset] = 0
        nodes[base + _right_index_offset] = 0
        nodes[base + _height_offset] = 0
        nodes[base + _hash_offset] = 0
        nodes[base + _is_active_offset] = 0
        nodes[base + _data_type_offset] = _type_unknown
        nodes[base + _data_a_offset] = 0
        nodes[base + _data_b_offset] = 0
        nodes[base + _data_c_offset] = 0
        nodes[base + _data_d_offset] = 0
        nodes[base + _next_free_index_offset] = 0
        return node
    end

    local function _free_node(self, node)
        local nodes = self._nodes
        local base = (node - 1) * _stride
        nodes[base + _height_offset] = -1
        nodes[base + _hash_offset] = 0
        nodes[base + _is_active_offset] = 0
        nodes[base + _parent_index_offset] = 0
        nodes[base + _left_index_offset] = 0
        nodes[base + _right_index_offset] = 0
        nodes[base + _data_type_offset] = _type_unknown
        nodes[base + _data_a_offset] = 0
        nodes[base + _data_b_offset] = 0
        nodes[base + _data_c_offset] = 0
        nodes[base + _data_d_offset] = 0
        nodes[base + _next_free_index_offset] = self._free_head
        self._free_head = node
    end

    local function _perimeter(nodes, node)
        local base = (node - 1) * _stride
        return 2 * (nodes[base + _max_x_offset]
            - nodes[base + _min_x_offset]
            + nodes[base + _max_y_offset]
            - nodes[base + _min_y_offset]
        )
    end

    local function _union_perimeter(nodes, a, b)
        local ba = (a - 1) * _stride
        local bb = (b - 1) * _stride

        local min_x = nodes[ba + _min_x_offset]
        local value = nodes[bb + _min_x_offset]
        if value < min_x then min_x = value end

        local min_y = nodes[ba + _min_y_offset]
        value = nodes[bb + _min_y_offset]
        if value < min_y then min_y = value end

        local max_x = nodes[ba + _max_x_offset]
        value = nodes[bb + _max_x_offset]
        if value > max_x then max_x = value end

        local max_y = nodes[ba + _max_y_offset]
        value = nodes[bb + _max_y_offset]
        if value > max_y then max_y = value end

        return 2 * ((max_x - min_x) + (max_y - min_y))
    end

    local function _combine_into(nodes, target, a, b)
        local bt = (target - 1) * _stride
        local ba = (a - 1) * _stride
        local bb = (b - 1) * _stride

        local value = nodes[ba + _min_x_offset]
        local other = nodes[bb + _min_x_offset]
        if value < other then
            nodes[bt + _min_x_offset] = value
        else
            nodes[bt + _min_x_offset] = other
        end

        value = nodes[ba + _min_y_offset]
        other = nodes[bb + _min_y_offset]
        if value < other then
            nodes[bt + _min_y_offset] = value
        else
            nodes[bt + _min_y_offset] = other
        end

        value = nodes[ba + _max_x_offset]
        other = nodes[bb + _max_x_offset]
        if value > other then
            nodes[bt + _max_x_offset] = value
        else
            nodes[bt + _max_x_offset] = other
        end

        value = nodes[ba + _max_y_offset]
        other = nodes[bb + _max_y_offset]
        if value > other then
            nodes[bt + _max_y_offset] = value
        else
            nodes[bt + _max_y_offset] = other
        end
    end

    local function _update_node(nodes, node)
        local base = (node - 1) * _stride
        local left = nodes[base + _left_index_offset]
        local right = nodes[base + _right_index_offset]

        local bl = (left - 1) * _stride
        local br = (right - 1) * _stride

        local value = nodes[bl + _min_x_offset]
        local other = nodes[br + _min_x_offset]
        if value < other then
            nodes[base + _min_x_offset] = value
        else
            nodes[base + _min_x_offset] = other
        end

        value = nodes[bl + _min_y_offset]
        other = nodes[br + _min_y_offset]
        if value < other then
            nodes[base + _min_y_offset] = value
        else
            nodes[base + _min_y_offset] = other
        end

        value = nodes[bl + _max_x_offset]
        other = nodes[br + _max_x_offset]
        if value > other then
            nodes[base + _max_x_offset] = value
        else
            nodes[base + _max_x_offset] = other
        end

        value = nodes[bl + _max_y_offset]
        other = nodes[br + _max_y_offset]
        if value > other then
            nodes[base + _max_y_offset] = value
        else
            nodes[base + _max_y_offset] = other
        end

        local left_height = nodes[bl + _height_offset]
        local right_height = nodes[br + _height_offset]
        if left_height > right_height then
            nodes[base + _height_offset] = 1 + left_height
        else
            nodes[base + _height_offset] = 1 + right_height
        end
    end

    local function _replace_parent_child(self, parent, old_child, new_child)
        local nodes = self._nodes
        if parent == 0 then
            self._root = new_child
        else
            local base = (parent - 1) * _stride
            if nodes[base + _left_index_offset] == old_child then
                nodes[base + _left_index_offset] = new_child
            else
                nodes[base + _right_index_offset] = new_child
            end
        end
        nodes[(new_child - 1) * _stride + _parent_index_offset] = parent
    end


    local function _balance(self, node)
        local nodes = self._nodes

        -- AVL-style rotation
        local node_base = (node - 1) * _stride

        local left_child = nodes[node_base + _left_index_offset]
        if left_child == 0 then return node end

        local right_child = nodes[node_base + _right_index_offset]
        if right_child == 0 then return node end

        local left_base = (left_child - 1) * _stride
        local right_base = (right_child - 1) * _stride

        local left_height = nodes[left_base + _height_offset]
        local right_height = nodes[right_base + _height_offset]
        local balance = right_height - left_height

        if balance > 1 then -- right-heavy
            local child = right_child
            local base = right_base

            local inner_subtree = nodes[base + _left_index_offset]
            local outer_subtree = nodes[base + _right_index_offset]

            local inner_base = (inner_subtree - 1) * _stride
            local outer_base = (outer_subtree - 1) * _stride

            local parent_node = nodes[node_base + _parent_index_offset]
            _replace_parent_child(self, parent_node, node, child)

            nodes[base + _left_index_offset] = node
            nodes[node_base + _parent_index_offset] = child

            if nodes[inner_base + _height_offset] > nodes[outer_base + _height_offset] then
                nodes[base + _right_index_offset] = inner_subtree
                nodes[node_base + _right_index_offset] = outer_subtree
                nodes[outer_base + _parent_index_offset] = node
                nodes[inner_base + _parent_index_offset] = child
            else
                nodes[base + _right_index_offset] = outer_subtree
                nodes[node_base + _right_index_offset] = inner_subtree
                nodes[inner_base + _parent_index_offset] = node
                nodes[outer_base + _parent_index_offset] = child
            end

            _update_node(nodes, node)
            _update_node(nodes, child)
            return child
        end

        if balance < -1 then -- left-heavy
            local child = left_child
            local base = left_base

            local inner_subtree = nodes[base + _right_index_offset]
            local outer_subtree = nodes[base + _left_index_offset]

            local inner_base = (inner_subtree - 1) * _stride
            local outer_base = (outer_subtree - 1) * _stride

            local parent_node = nodes[node_base + _parent_index_offset]
            _replace_parent_child(self, parent_node, node, child)

            nodes[base + _right_index_offset] = node
            nodes[node_base + _parent_index_offset] = child

            if nodes[outer_base + _height_offset] > nodes[inner_base + _height_offset] then
                nodes[base + _left_index_offset] = outer_subtree
                nodes[node_base + _left_index_offset] = inner_subtree
                nodes[inner_base + _parent_index_offset] = node
                nodes[outer_base + _parent_index_offset] = child
            else
                nodes[base + _left_index_offset] = inner_subtree
                nodes[node_base + _left_index_offset] = outer_subtree
                nodes[outer_base + _parent_index_offset] = node
                nodes[inner_base + _parent_index_offset] = child
            end

            _update_node(nodes, node)
            _update_node(nodes, child)
            return child
        end

        return node
    end



    local function _insert_leaf(self, leaf)
        local nodes = self._nodes
        local root = self._root

        if root == 0 then
            self._root = leaf
            nodes[(leaf - 1) * _stride + _parent_index_offset] = 0
            return
        end

        local sibling = root
        while true do
            local sibling_base = (sibling - 1) * _stride
            local left_child = nodes[sibling_base + _left_index_offset]
            local right_child = nodes[sibling_base + _right_index_offset]

            if left_child == 0 then break end

            local current_perimeter = _perimeter(nodes, sibling)
            local combined_perimeter = _union_perimeter(nodes, sibling, leaf)
            local insertion_cost = 2 * combined_perimeter
            local inheritance_cost = 2 * (combined_perimeter - current_perimeter)

            local left_child_base = (left_child - 1) * _stride
            local left_combined_perimeter = _union_perimeter(nodes, left_child, leaf)
            local left_insertion_cost

            if nodes[left_child_base + _left_index_offset] == 0 then
                left_insertion_cost = left_combined_perimeter + inheritance_cost
            else
                left_insertion_cost = left_combined_perimeter - _perimeter(nodes, left_child) + inheritance_cost
            end

            local right_child_base = (right_child - 1) * _stride
            local right_combined_perimeter = _union_perimeter(nodes, right_child, leaf)
            local right_insertion_cost

            if nodes[right_child_base + _left_index_offset] == 0 then
                right_insertion_cost = right_combined_perimeter + inheritance_cost
            else
                right_insertion_cost = right_combined_perimeter - _perimeter(nodes, right_child) + inheritance_cost
            end

            if insertion_cost < left_insertion_cost and insertion_cost < right_insertion_cost then
                break
            end

            if left_insertion_cost < right_insertion_cost then
                sibling = left_child
            elseif right_insertion_cost < left_insertion_cost then
                sibling = right_child
            else
                if nodes[left_child_base + _height_offset] <= nodes[right_child_base + _height_offset] then
                    sibling = left_child
                else
                    sibling = right_child
                end
            end
        end

        local sibling_base = (sibling - 1) * _stride
        local old_parent = nodes[sibling_base + _parent_index_offset]

        local new_parent = _allocate_node(self)
        local new_parent_base = (new_parent - 1) * _stride

        nodes[new_parent_base + _parent_index_offset] = old_parent
        nodes[new_parent_base + _left_index_offset] = sibling
        nodes[new_parent_base + _right_index_offset] = leaf
        nodes[new_parent_base + _hash_offset] = 0
        nodes[new_parent_base + _height_offset] = 1

        _combine_into(nodes, new_parent, sibling, leaf)

        nodes[sibling_base + _parent_index_offset] = new_parent
        nodes[(leaf - 1) * _stride + _parent_index_offset] = new_parent

        _replace_parent_child(self, old_parent, sibling, new_parent)

        local current_node = new_parent
        while current_node ~= 0 do
            current_node = _balance(self, current_node)
            _update_node(nodes, current_node)
            current_node = nodes[(current_node - 1) * _stride + _parent_index_offset]
        end
    end

    local function _detach_leaf(self, leaf)
        local nodes = self._nodes
        local leaf_base = (leaf - 1) * _stride
        local parent = nodes[leaf_base + _parent_index_offset]

        if parent == 0 then
            self._root = 0
            return
        end

        local parent_base = (parent - 1) * _stride
        local grandparent = nodes[parent_base + _parent_index_offset]
        local sibling
        if nodes[parent_base + _left_index_offset] == leaf then
            sibling = nodes[parent_base + _right_index_offset]
        else
            sibling = nodes[parent_base + _left_index_offset]
        end

        nodes[leaf_base + _parent_index_offset] = 0
        if grandparent == 0 then
            self._root = sibling
            nodes[(sibling - 1) * _stride + _parent_index_offset] = 0
            _free_node(self, parent)
            return
        end

        _replace_parent_child(self, grandparent, parent, sibling)
        _free_node(self, parent)

        local index = grandparent
        while index ~= 0 do
            index = _balance(self, index)
            _update_node(nodes, index)
            index = nodes[(index - 1) * _stride + _parent_index_offset]
        end
    end


    local function _select_nth(nodes, leaf_nodes, first, last, nth, axis_min_offset, axis_max_offset)
        while first < last do
            local pivot_index = math_floor((first + last) * 0.5)
            local pivot_node = leaf_nodes[pivot_index]
            local pivot_base = (pivot_node - 1) * _stride
            local pivot = (nodes[pivot_base + axis_min_offset] + nodes[pivot_base + axis_max_offset]) * 0.5
            local i, j = first, last

            while i <= j do
                while i <= last do
                    local base = (leaf_nodes[i] - 1) * _stride
                    local center = (nodes[base + axis_min_offset] + nodes[base + axis_max_offset]) * 0.5
                    if center < pivot then
                        i = i + 1
                    else
                        break
                    end
                end

                while j >= first do
                    local base = (leaf_nodes[j] - 1) * _stride
                    local center = (nodes[base + axis_min_offset] + nodes[base + axis_max_offset]) * 0.5
                    if center > pivot then
                        j = j - 1
                    else
                        break
                    end
                end

                if i <= j then
                    leaf_nodes[i], leaf_nodes[j] = leaf_nodes[j], leaf_nodes[i]
                    i = i + 1
                    j = j - 1
                end
            end

            if nth <= j then
                last = j
            elseif nth >= i then
                first = i
            else
                return
            end
        end
    end

    local function _build_subtree(self, leaf_nodes, first, last)
        if first == last then return leaf_nodes[first] end

        local nodes = self._nodes
        local min_center_x, min_center_y = math_huge, math_huge
        local max_center_x, max_center_y = -math_huge, -math_huge

        for i = first, last do
            local base = (leaf_nodes[i] - 1) * _stride
            local center_x = (nodes[base + _min_x_offset] + nodes[base + _max_x_offset]) * 0.5
            local center_y = (nodes[base + _min_y_offset] + nodes[base + _max_y_offset]) * 0.5
            if center_x < min_center_x then min_center_x = center_x end
            if center_x > max_center_x then max_center_x = center_x end
            if center_y < min_center_y then min_center_y = center_y end
            if center_y > max_center_y then max_center_y = center_y end
        end

        local axis_min_offset, axis_max_offset
        if max_center_x - min_center_x >= max_center_y - min_center_y then
            axis_min_offset, axis_max_offset = _min_x_offset, _max_x_offset
        else
            axis_min_offset, axis_max_offset = _min_y_offset, _max_y_offset
        end

        local middle = math_floor((first + last) * 0.5)
        _select_nth(nodes, leaf_nodes, first, last, middle, axis_min_offset, axis_max_offset)

        local left = _build_subtree(self, leaf_nodes, first, middle)
        local right = _build_subtree(self, leaf_nodes, middle + 1, last)
        local parent = _allocate_node(self)
        local parent_base = (parent - 1) * _stride
        local left_base = (left - 1) * _stride
        local right_base = (right - 1) * _stride

        nodes[parent_base + _left_index_offset] = left
        nodes[parent_base + _right_index_offset] = right
        nodes[parent_base + _hash_offset] = 0
        nodes[parent_base + _is_active_offset] = 0
        nodes[parent_base + _data_type_offset] = _type_unknown
        nodes[parent_base + _parent_index_offset] = 0
        nodes[left_base + _parent_index_offset] = parent
        nodes[right_base + _parent_index_offset] = parent
        _combine_into(nodes, parent, left, right)

        local left_height = nodes[left_base + _height_offset]
        local right_height = nodes[right_base + _height_offset]
        if left_height > right_height then
            nodes[parent_base + _height_offset] = left_height + 1
        else
            nodes[parent_base + _height_offset] = right_height + 1
        end

        return parent
    end

    --- @brief Applies queued leaf changes and rebuilds the internal tree at most once.
    --- @return Number Number of deferred object operations applied.
    function rt.BVH:_apply_pending_updates()
        local pending_operations = self._pending_operations
        local pending_order = self._pending_operation_order
        local operation_count = #pending_order
        self._pending_operations = {}
        self._pending_operation_order = {}
        if operation_count == 0 then return 0 end

        local nodes = self._nodes
        local hash_to_node = self._hash_to_node
        local spatial_change_count = 0

        -- count operations that actually change the spatial tree before selecting a strategy
        for i = 1, operation_count do
            local object_hash = pending_order[i]
            local operation = pending_operations[object_hash]
            if operation ~= nil then
                local kind = operation[1]
                local leaf = hash_to_node[object_hash]

                if kind == 1 then
                    spatial_change_count = spatial_change_count + 1
                elseif kind == 2 and leaf ~= nil and leaf ~= 0 then
                    local min_x, min_y, max_x, max_y = _normalize_aabb(
                        operation[2], operation[3], operation[4], operation[5]
                    )
                    local base = (leaf - 1) * _stride
                    if nodes[base + _min_x_offset] ~= min_x
                        or nodes[base + _min_y_offset] ~= min_y
                        or nodes[base + _max_x_offset] ~= max_x
                        or nodes[base + _max_y_offset] ~= max_y
                    then
                        spatial_change_count = spatial_change_count + 1
                    end
                elseif kind == 3 and leaf ~= nil and leaf ~= 0 then
                    spatial_change_count = spatial_change_count + 1
                end
            end
        end

        -- incremental changes are cheaper for small batches; large batches use one rebuild
        local incremental_limit = math_max(8, math_floor(self._leaf_count * 0.1))
        if spatial_change_count > 0 and spatial_change_count <= incremental_limit then
            local applied_count = 0
            for i = 1, operation_count do
                local object_hash = pending_order[i]
                local operation = pending_operations[object_hash]
                if operation ~= nil then
                    local kind = operation[1]
                    if kind == 1 then
                        local next_hash = self._next_hash
                        self._next_hash = object_hash - 1
                        self:add_object(
                            operation[2], operation[3], operation[4], operation[5],
                            operation[6], operation[7], operation[8], operation[9],
                            operation[10]
                        )
                        self._next_hash = next_hash
                        applied_count = applied_count + 1
                    elseif kind == 2 then
                        local leaf = hash_to_node[object_hash]
                        if leaf ~= nil and leaf ~= 0 then
                            local min_x, min_y, max_x, max_y = _normalize_aabb(
                                operation[2], operation[3], operation[4], operation[5]
                            )
                            local base = (leaf - 1) * _stride
                            local bounds_changed = nodes[base + _min_x_offset] ~= min_x
                                or nodes[base + _min_y_offset] ~= min_y
                                or nodes[base + _max_x_offset] ~= max_x
                                or nodes[base + _max_y_offset] ~= max_y

                            if bounds_changed then
                                self:update_object(
                                    object_hash,
                                    operation[2], operation[3], operation[4], operation[5],
                                    operation[6], operation[7], operation[8], operation[9],
                                    operation[10]
                                )
                            elseif operation[6] ~= nil then
                                nodes[base + _data_type_offset] = operation[6]
                                nodes[base + _data_a_offset] = operation[7]
                                nodes[base + _data_b_offset] = operation[8]
                                nodes[base + _data_c_offset] = operation[9]
                                nodes[base + _data_d_offset] = operation[10]
                            end
                            applied_count = applied_count + 1
                        end
                    elseif kind == 3 and self:remove_object(object_hash) then
                        applied_count = applied_count + 1
                    end
                end
            end
            return applied_count
        end

        local applied_count = 0
        local rebuild_needed = false

        -- apply only final object states; tree links are rebuilt after all leaves are updated
        for i = 1, operation_count do
            local object_hash = pending_order[i]
            local operation = pending_operations[object_hash]
            if operation ~= nil then
                local kind = operation[1]

                if kind == 1 then
                    local leaf = _allocate_node(self)
                    local base = (leaf - 1) * _stride
                    local min_x, min_y, max_x, max_y = _normalize_aabb(
                        operation[2], operation[3], operation[4], operation[5]
                    )

                    nodes[base + _min_x_offset] = min_x
                    nodes[base + _min_y_offset] = min_y
                    nodes[base + _max_x_offset] = max_x
                    nodes[base + _max_y_offset] = max_y
                    nodes[base + _hash_offset] = object_hash
                    nodes[base + _is_active_offset] = 1
                    nodes[base + _height_offset] = 0
                    nodes[base + _data_type_offset] = operation[6]
                    nodes[base + _data_a_offset] = operation[7]
                    nodes[base + _data_b_offset] = operation[8]
                    nodes[base + _data_c_offset] = operation[9]
                    nodes[base + _data_d_offset] = operation[10]

                    hash_to_node[object_hash] = leaf
                    self._leaf_count = self._leaf_count + 1
                    rebuild_needed = true
                    applied_count = applied_count + 1
                elseif kind == 2 then
                    local leaf = hash_to_node[object_hash]
                    if leaf ~= nil and leaf ~= 0 then
                        local min_x, min_y, max_x, max_y = _normalize_aabb(
                            operation[2], operation[3], operation[4], operation[5]
                        )
                        local base = (leaf - 1) * _stride

                        if nodes[base + _min_x_offset] ~= min_x
                            or nodes[base + _min_y_offset] ~= min_y
                            or nodes[base + _max_x_offset] ~= max_x
                            or nodes[base + _max_y_offset] ~= max_y
                        then
                            nodes[base + _min_x_offset] = min_x
                            nodes[base + _min_y_offset] = min_y
                            nodes[base + _max_x_offset] = max_x
                            nodes[base + _max_y_offset] = max_y
                            rebuild_needed = true
                        end

                        if operation[6] ~= nil then
                            nodes[base + _data_type_offset] = operation[6]
                            nodes[base + _data_a_offset] = operation[7]
                            nodes[base + _data_b_offset] = operation[8]
                            nodes[base + _data_c_offset] = operation[9]
                            nodes[base + _data_d_offset] = operation[10]
                        end
                        applied_count = applied_count + 1
                    end
                elseif kind == 3 then
                    local leaf = hash_to_node[object_hash]
                    if leaf ~= nil and leaf ~= 0 then
                        hash_to_node[object_hash] = 0
                        self._leaf_count = self._leaf_count - 1
                        _free_node(self, leaf)
                        rebuild_needed = true
                        applied_count = applied_count + 1
                    end
                end
            end
        end

        if rebuild_needed then
            local leaf_nodes = {}
            local leaf_count = 0

            -- keep active leaves and put all old internal nodes back on the free list
            for node = 1, self._node_slot_count do
                local base = (node - 1) * _stride
                if nodes[base + _hash_offset] ~= 0 then
                    leaf_count = leaf_count + 1
                    leaf_nodes[leaf_count] = node
                    nodes[base + _parent_index_offset] = 0
                elseif nodes[base + _height_offset] > 0 then
                    _free_node(self, node)
                end
            end

            self._leaf_count = leaf_count
            if leaf_count == 0 then
                self._root = 0
            else
                self._root = _build_subtree(self, leaf_nodes, 1, leaf_count)
                nodes[(self._root - 1) * _stride + _parent_index_offset] = 0
            end
        end

        return applied_count
    end

    function rt.BVH:add_object(x, y, width, height, object_type, data_a, data_b, data_c, data_d)
        if object_type == nil then object_type = _type_unknown end
        if data_a == nil then data_a = 0 end
        if data_b == nil then data_b = 0 end
        if data_c == nil then data_c = 0 end
        if data_d == nil then data_d = 0 end

        meta.typecheck(
            x, mt.Number, y, mt.Number, width, mt.Number, height, mt.Number,
            object_type, rt.BVHObjectType, data_a, mt.Number, data_b, mt.Number, data_c, mt.Number, data_d, mt.Number
        )

        local min_x, min_y, max_x, max_y = _normalize_aabb(x, y, width, height)
        local object_hash = self._next_hash + 1
        self._next_hash = object_hash

        if self._updates_paused then
            local pending_operations = self._pending_operations
            local pending_order = self._pending_operation_order
            pending_operations[object_hash] = {
                1, x, y, width, height,
                object_type, data_a, data_b, data_c, data_d
            }
            pending_order[#pending_order + 1] = object_hash
            return object_hash
        end

        local leaf = _allocate_node(self)
        local base = (leaf - 1) * _stride
        local nodes = self._nodes
        nodes[base + _min_x_offset] = min_x
        nodes[base + _min_y_offset] = min_y
        nodes[base + _max_x_offset] = max_x
        nodes[base + _max_y_offset] = max_y
        nodes[base + _hash_offset] = object_hash
        nodes[base + _is_active_offset] = 1
        nodes[base + _height_offset] = 0
        nodes[base + _data_type_offset] = object_type
        nodes[base + _data_a_offset] = data_a
        nodes[base + _data_b_offset] = data_b
        nodes[base + _data_c_offset] = data_c
        nodes[base + _data_d_offset] = data_d

        self._hash_to_node[object_hash] = leaf
        self._leaf_count = self._leaf_count + 1
        _insert_leaf(self, leaf)
        return object_hash
    end

    --- @brief Updates an object's AABB without changing its hash or leaf allocation.
    --- @return boolean
    function rt.BVH:update_object(object_hash, x, y, width, height, object_type, data_a, data_b, data_c, data_d)
        meta.typecheck(object_hash, Hash_t, x, mt.Number, y, mt.Number, width, mt.Number, height, mt.Number)

        if object_type ~= nil then
            if data_a == nil then data_a = 0 end
            if data_b == nil then data_b = 0 end
            if data_c == nil then data_c = 0 end
            if data_d == nil then data_d = 0 end
            meta.typecheck(
                object_type, rt.BVHObjectType,
                data_a, mt.Number, data_b, mt.Number, data_c, mt.Number, data_d, mt.Number
            )
        end

        if self._updates_paused then
            local pending_operations = self._pending_operations
            local pending = pending_operations[object_hash]
            local leaf = self._hash_to_node[object_hash]

            if (pending == nil and (leaf == nil or leaf == 0))
                or (pending ~= nil and pending[1] == 3)
            then
                return false
            end

            local is_pending_add = pending ~= nil and pending[1] == 1
            if pending ~= nil and object_type == nil
                and (pending[1] == 1 or pending[1] == 2)
                and pending[6] ~= nil
            then
                object_type = pending[6]
                data_a = pending[7]
                data_b = pending[8]
                data_c = pending[9]
                data_d = pending[10]
            end

            if pending == nil then
                self._pending_operation_order[#self._pending_operation_order + 1] = object_hash
            end

            pending_operations[object_hash] = {
                is_pending_add and 1 or 2,
                x, y, width, height,
                object_type, data_a, data_b, data_c, data_d
            }
            return true
        end

        local leaf = self._hash_to_node[object_hash]
        if leaf == nil or leaf == 0 then return false end

        local min_x, min_y, max_x, max_y = _normalize_aabb(x, y, width, height)
        _detach_leaf(self, leaf)

        local base = (leaf - 1) * _stride
        local nodes = self._nodes
        nodes[base + _min_x_offset] = min_x
        nodes[base + _min_y_offset] = min_y
        nodes[base + _max_x_offset] = max_x
        nodes[base + _max_y_offset] = max_y
        nodes[base + _height_offset] = 0
        if object_type ~= nil then
            nodes[base + _data_type_offset] = object_type
            nodes[base + _data_a_offset] = data_a
            nodes[base + _data_b_offset] = data_b
            nodes[base + _data_c_offset] = data_c
            nodes[base + _data_d_offset] = data_d
        end

        _insert_leaf(self, leaf)
        return true
    end

    --- @brief Updates a rectangle without changing its object hash.
    --- @return boolean
    function rt.BVH:update_rectangle(object_hash, x, y, width, height)
        meta.typecheck(object_hash, Hash_t, x, mt.Number, y, mt.Number, width, mt.Number, height, mt.Number)
        return self:update_object(
            object_hash, x, y, width, height,
            _type_rectangle, x, y, width, height
        )
    end

    --- @brief Updates a line segment using its axis-aligned bounding box.
    --- @return boolean
    function rt.BVH:update_line_segment(object_hash, ax, ay, bx, by)
        meta.typecheck(object_hash, Hash_t, ax, mt.Number, ay, mt.Number, bx, mt.Number, by, mt.Number)

        local min_x = math_min(ax, bx)
        local min_y = math_min(ay, by)
        return self:update_object(
            object_hash, min_x, min_y, math_abs(bx - ax), math_abs(by - ay),
            _type_line_segment, ax, ay, bx, by
        )
    end

    --- @brief Updates a circle using its axis-aligned bounding square.
    --- @return boolean
    function rt.BVH:update_circle(object_hash, x, y, radius)
        meta.typecheck(object_hash, Hash_t, x, mt.Number, y, mt.Number, radius, mt.Number)

        radius = math_abs(radius)
        local diameter = radius + radius
        return self:update_object(
            object_hash, x - radius, y - radius, diameter, diameter,
            _type_circle, x, y, radius, 0
        )
    end

    function rt.BVH:remove_object(object_hash)
        meta.typecheck(object_hash, Hash_t)

        local hash_to_node = self._hash_to_node
        local leaf = hash_to_node[object_hash]

        if self._updates_paused then
            local pending_operations = self._pending_operations
            local pending = pending_operations[object_hash]

            if pending ~= nil and pending[1] == 1 then
                pending_operations[object_hash] = nil
                return true
            end

            if pending ~= nil and pending[1] == 3 then return false end
            if leaf == nil or leaf == 0 then return false end

            if pending == nil then
                self._pending_operation_order[#self._pending_operation_order + 1] = object_hash
            end
            pending_operations[object_hash] = { 3 }
            return true
        end

        if leaf == nil or leaf == 0 then return false end

        hash_to_node[object_hash] = 0
        self._leaf_count = self._leaf_count - 1
        _detach_leaf(self, leaf)
        _free_node(self, leaf)
        return true
    end

    local function _query_aabb(return_hashes, return_properties, self, x, y, width, height, filter)
        local root = self._root
        local hashes, properties

        if return_hashes then hashes = {} end
        if return_properties then properties = {} end

        if root == 0 then
            return hashes, properties
        end

        local min_x, min_y, max_x, max_y = _normalize_aabb(x, y, width, height)
        local nodes = self._nodes
        local stack = self._query_stack
        local stack_size = 0
        local result_size = 0
        local property_result_size = 0
        local root_base = (root - 1) * _stride

        if nodes[root_base + _max_x_offset] < min_x or max_x < nodes[root_base + _min_x_offset] or
            nodes[root_base + _max_y_offset] < min_y or max_y < nodes[root_base + _min_y_offset]
        then
            return hashes, properties
        end

        stack_size = stack_size + 1
        stack[stack_size] = root_base

        while stack_size > 0 do
            local base = stack[stack_size]
            stack_size = stack_size - 1

            local left = nodes[base + _left_index_offset]
            if left == 0 then
                if nodes[base + _is_active_offset] == 1 then
                    if filter == nil or filter[nodes[base + _data_type_offset]] == true then
                        if return_hashes then
                            result_size = result_size + 1
                            hashes[result_size] = nodes[base + _hash_offset]
                        end

                        if return_properties then
                            properties[property_result_size + 1] = nodes[base + _data_a_offset]
                            properties[property_result_size + 2] = nodes[base + _data_b_offset]
                            properties[property_result_size + 3] = nodes[base + _data_c_offset]
                            properties[property_result_size + 4] = nodes[base + _data_d_offset]
                            property_result_size = property_result_size + 4
                        end
                    end
                end
            else
                local right = nodes[base + _right_index_offset]
                local left_base = (left - 1) * _stride
                if not (
                    nodes[left_base + _max_x_offset] < min_x or max_x < nodes[left_base + _min_x_offset] or
                        nodes[left_base + _max_y_offset] < min_y or max_y < nodes[left_base + _min_y_offset]
                ) then
                    stack_size = stack_size + 1
                    stack[stack_size] = left_base
                end

                local right_base = (right - 1) * _stride
                if not (
                    nodes[right_base + _max_x_offset] < min_x or max_x < nodes[right_base + _min_x_offset] or
                        nodes[right_base + _max_y_offset] < min_y or max_y < nodes[right_base + _min_y_offset]
                ) then
                    stack_size = stack_size + 1
                    stack[stack_size] = right_base
                end
            end
        end

        return hashes, properties
    end

    --- @param filter Set<rt.BVHObjectType>
    --- @return Table<Hash>, Table<Number, Number, Number, Number>
    function rt.BVH:get_objects_in_aabb(x, y, width, height, filter)
        meta.typecheck(x, mt.Number, y, mt.Number, width, mt.Number, height, mt.Number, filter, mt.Optional(mt.Table(mt.BVHObjectType)))
        return _query_aabb(true, true, self, x, y, width, height, filter)
    end

    --- @return Table<Hash>
    function rt.BVH:get_object_hashes_in_aabb(x, y, width, height, filter)
        meta.typecheck(x, mt.Number, y, mt.Number, width, mt.Number, height, mt.Number, filter, mt.Optional(mt.Table(mt.BVHObjectType)))
        return select(1, _query_aabb(true, false, self, x, y, width, height, filter))
    end

    --- @brief Finds objects overlapping target_aabb from a previously queried source hash set.
    --- target_aabb must be fully contained in source_aabb; results preserve source_hashes order.
    --- @return Table<Hash>
    function rt.BVH:get_object_hashes_in_aabb_accelerated(target_aabb, source_aabb, source_hashes)
        meta.typecheck(target_aabb, rt.AABB, source_aabb, rt.AABB, source_hashes, mt.Table)

        local target_x, target_y, target_width, target_height = target_aabb:unpack()
        local source_x, source_y, source_width, source_height = source_aabb:unpack()
        local min_x, min_y, max_x, max_y = _normalize_aabb(
            target_x, target_y, target_width, target_height
        )
        local source_min_x, source_min_y, source_max_x, source_max_y = _normalize_aabb(
            source_x, source_y, source_width, source_height
        )

        rt.assert(
            min_x >= source_min_x and min_y >= source_min_y
                and max_x <= source_max_x and max_y <= source_max_y,
            "In rt.BVH:get_object_hashes_in_aabb_accelerated: target AABB must be fully contained in source AABB"
        )

        local nodes = self._nodes
        local hash_to_node = self._hash_to_node
        local results = {}
        local result_count = 0

        for i = 1, #source_hashes do
            local node = hash_to_node[source_hashes[i]]
            if node ~= nil and node ~= 0 then
                local base = (node - 1) * _stride
                if nodes[base + _is_active_offset] == 1
                    and not (
                    nodes[base + _max_x_offset] < min_x
                        or max_x < nodes[base + _min_x_offset]
                        or nodes[base + _max_y_offset] < min_y
                        or max_y < nodes[base + _min_y_offset]
                )
                then
                    result_count = result_count + 1
                    results[result_count] = source_hashes[i]
                end
            end
        end

        return results
    end

    --- @return Table<Number, Number, Number, Number>
    function rt.BVH:get_object_properties_in_aabb(x, y, width, height, filter)
        meta.typecheck(x, mt.Number, y, mt.Number, width, mt.Number, height, mt.Number, filter, mt.Optional(mt.Table(mt.BVHObjectType)))
        return select(2, _query_aabb(false, true, self, x, y, width, height, filter))
    end
end
