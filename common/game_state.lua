require "overworld.stage_config"
require "common.msaa_quality"
require "common.vsync_mode"
require "common.input_action"
require "common.random"
require "common.player_sprint_mode"
require "common.player"
require "common.player_body_core_type"

require "common.filesystem"
require "common.file_io"

rt.settings.game_state = {
    min_double_click_threshold = 0.2, -- seconds
    max_double_click_threshold = 0.5,

    log_directory = "logs",
    save_directory = "saves",
    save_file_prefix = "save_",
    save_keyboard_binding_prefix = "keyboard_binding",
    save_controller_binding_prefix = "controller_binding",

    default_background_id = "nebula",
    encrypt_save = true
}

--- @class rt.GameState
rt.GameState = meta.class("GameState")

function rt.GameState:instantiate()
    local width, height, mode = love.window.getMode()
    self._state = {
        -- stage results
        stage_results = {}, --[[ Table<StageID, {
            was_cleared,
            best_time,
            best_flow_percentage,
            collected_coins
        }]]--
        player_body_core_type = rt.PlayerBodyCoreType.DEFAULT
    }

    self._input_action_to_keyboard_key = {}
    self._keyboard_key_to_input_action = {}

    self._input_action_to_controller_button = {}
    self._controller_button_to_input_action = {}
    self:load_default_input_binding()

    self._file_io = rt.FileIO()
    self._save_futures = {}
    self._log_futures = {}
end

--- @brief
function rt.GameState:update(delta)
    self._file_io:update(nil)

    do
        local to_remove = {}
        for i, future in ipairs(self._save_futures) do
            if future:get_is_done() == true then
                if future:get_error() ~= nil then
                    rt.fatal("rt.GameState.save: unable to save")
                end
                table.insert(to_remove, i, 1)
            end
        end

        for i in values(to_remove) do
            table.remove(self._save_futures, i)
        end
    end

    do
        local to_remove = {}
        for i, future in ipairs(self._log_futures) do
            if future:get_is_done() == true then
                table.insert(to_remove, i, 1)
            end
        end

        for i in values(to_remove) do
            table.remove(self._log_futures, i)
        end
    end
end

--- @brief
function rt.GameState:set_vsync_mode(mode)
    meta.typecheck(mode, rt.VSyncMode)
    bd.get_config().vsync = mode
    love.window.setVSync(rt.graphics.vsync_mode_to_native(mode))
end

--- @brief
function rt.GameState:get_vsync_mode(mode)
    return bd.get_config().vsync
end

--- @brief
function rt.GameState:set_msaa_quality(msaa)
    meta.typecheck(msaa, rt.MSAAQuality)
    msaa = rt.graphics.msaa_quality_to_native(msaa)
    
    local config = bd.get_config()
    config.msaa = math.min(msaa, love.graphics.getSystemLimits().texturemsaa)
    local w, h, mode = love.window.getMode()
    mode.msaa = ternary(config.is_hdr_enabled, 0, config.msaa)
    love.window.setMode(w, h, mode)
end

--- @brief
--- @return rt.MSAAQuality
function rt.GameState:get_msaa_quality()
    return bd.get_config().msaa
end

--- @brief
--- @return Number
function rt.GameState:get_msaa()
    return rt.graphics.msaa_quality_to_native(bd.get_config().msaa)
end

--- @brief
function rt.GameState:get_is_bloom_enabled()
    return bd.get_config().bloom_quality ~= rt.BloomQuality.OFF
end

--- @brief
function rt.GameState:get_bloom_quality()
    return bd.get_config().bloom_quality
end

--- @brief
function rt.GameState:set_bloom_quality(quality)
    meta.typecheck(quality, rt.BloomQuality)
    bd.get_config().bloom_quality = quality
end

--- @brief
function rt.GameState:get_is_hdr_enabled()
    return bd.get_config().is_hdr_enabled
end

--- @brief
function rt.GameState:set_is_hdr_enabled(b)
    meta.typecheck(b, mt.Boolean)
    bd.get_config().is_hdr_enabled = b
end

--- @brief
function rt.GameState:get_is_dynamic_lighting_enabled()
    return bd.get_config().is_dynamic_lighting_enabled
end

--- @brief
function rt.GameState:set_is_dynamic_lighting_enabled(b)
    meta.typecheck(b, mt.Boolean)
    bd.get_config().is_dynamic_lighting_enabled = b
end

--- @brief
function rt.GameState:get_are_reflections_enabled()
    return bd.get_config().are_reflections_enabled
end

--- @brief
function rt.GameState:set_are_reflections_enabled(b)
    meta.typecheck(b, mt.Boolean)
    bd.get_config().are_reflections_enabled = b
end

--- @brief
function rt.GameState:get_are_dynamic_shadows_enabled()
    return bd.get_config().are_dynamic_shadows_enabled
end

--- @brief
function rt.GameState:set_are_dynamic_shadows_enabled(b)
    meta.typecheck(b, mt.Boolean)
    bd.get_config().are_dynamic_shadows_enabled = b
end

--- @brief
function rt.GameState:get_is_background_animated()
    return bd.get_config().is_background_animated
end

--- @brief
function rt.GameState:set_is_background_animated(b)
    meta.typecheck(b, mt.Boolean)
    bd.get_config().is_background_animated = b
end

--- @brief
function rt.GameState:set_is_fullscreen(b)
    meta.typecheck(b, mt.Boolean)
    bd.get_config().is_fullscreen = b
    love.window.setFullscreen(b)
end

--- @brief
function rt.GameState:get_is_fullscreen()
    return love.window.getFullscreen()
end

--- @brief
function rt.GameState:get_internal_resolution_scaling()
    return bd.get_config().internal_resolution_scaling
end

--- @brief
function rt.GameState:set_internal_resolution_scaling(scaling)
    require "common.internal_resolution"
    meta.typecheck(scaling, rt.InternalResolutionScaling)
    bd.get_config().internal_resolution_scaling = scaling
end

--- @brief
function rt.GameState:get_internal_resolution()
    require "common.internal_resolution"
    return rt.graphics.resolution_to_internal_resolution(
        love.graphics.getWidth(), love.graphics.getHeight(),
        self:get_internal_resolution_scaling()
    )
end

--- @brief
function rt.GameState:set_sound_effect_level(level)
    meta.typecheck(level, mt.Number)
    bd.get_config().sound_effect_level = math.clamp(level, 0, 1)
end

--- @brief
function rt.GameState:get_sound_effect_level()
    return bd.get_config().sound_effect_level
end

--- @brief
function rt.GameState:set_music_level(level)
    meta.typecheck(level, mt.Number)
    bd.get_config().music_level = math.clamp(level, 0, 1)
end

--- @brief
function rt.GameState:get_music_level()
    return bd.get_config().music_level
end

--- @brief
function rt.GameState:set_text_speed(fraction)
    meta.typecheck(fraction, mt.Number)
    bd.get_config().text_speed = fraction -- no clamp
end

--- @brief
function rt.GameState:get_text_speed()
    return bd.get_config().text_speed
end

--- @brief
function rt.GameState:set_joystick_deadzone(fraction)
    meta.typecheck(fraction, mt.Number)
    bd.get_config().joystick_deadzone = math.clamp(fraction, 0, 0.5) -- not 1, or controller would deadlock
end

--- @brief
function rt.GameState:get_joystick_deadzone()
    return bd.get_config().joystick_deadzone
end

--- @brief
function rt.GameState:set_trigger_deadzone(fraction)
    meta.typecheck(fraction, mt.Number)
    bd.get_config().trigger_deadzone = math.clamp(fraction, 0, 0.5)
end

--- @brief
function rt.GameState:get_trigger_deadzone()
    return bd.get_config().trigger_deadzone
end

--- @brief
function rt.GameState:set_player_sprint_mode(mode)
    meta.typecheck(mode, rt.PlayerSprintMode)
    bd.get_config().player_sprint_mode = mode
end

--- @brief
function rt.GameState:get_player_sprint_mode()
    return bd.get_config().player_sprint_mode
end

--- @brief
function rt.GameState:get_double_press_threshold()
    return math.mix(
        rt.settings.game_state.min_double_click_threshold,
        rt.settings.game_state.max_double_click_threshold,
        bd.get_config().double_press_threshold
    )
end

--- @brief
--- @param t Number fraction, in 0, 1
function rt.GameState:set_double_press_threshold(t)
    meta.typecheck(t, mt.Number)
    bd.get_config().double_press_threshold = t
end

--- @brief
function rt.GameState:get_is_input_buffering_enabled()
    return bd.get_config().is_input_buffering_enabled
end

--- @brief
function rt.GameState:set_is_input_buffering_enabled(is_enabled)
    meta.typecheck(is_enabled, mt.Boolean)
    bd.get_config().is_input_buffering_enabled = is_enabled
end

--- @brief
function rt.GameState:set_is_color_blind_mode_enabled(enabled)
    meta.typecheck(enabled, mt.Boolean)
    bd.get_config().is_color_blind_mode_enabled = enabled
end

--- @brief
function rt.GameState:get_is_color_blind_mode_enabled()
    return bd.get_config().is_color_blind_mode_enabled
end

--- @brief
function rt.GameState:set_is_screen_shake_enabled(b)
    bd.get_config().is_screen_shake_enabled = b
end

--- @brief
function rt.GameState:get_is_screen_shake_enabled()
    return bd.get_config().is_screen_shake_enabled
end

--- @brief
function rt.GameState:set_controller_vibration_strength(t)
    meta.typecheck(t, mt.Number)
    t = math.clamp(t, 0, 1)
    bd.get_config().controller_vibration_strength = t
end

--- @brief
function rt.GameState:get_controller_vibration_strength()
    return bd.get_config().controller_vibration_strength
end

--- @brief
function rt.GameState:set_draw_debug_information(b)
    meta.typecheck(b, mt.Boolean)
    bd.get_config().draw_debug_information = b
end

--- @brief
function rt.GameState:get_draw_debug_information()
    return bd.get_config().draw_debug_information
end

--- @brief
function rt.GameState:set_draw_speedrun_splits(b)
    meta.typecheck(b, mt.Boolean)
    bd.get_config().draw_speedrun_splits = b
end

--- @brief
function rt.GameState:get_draw_speedrun_splits()
    return bd.get_config().draw_speedrun_splits
end

--- @brief
function rt.GameState:set_player_body_core_type(type)
    meta.typecheck(type, rt.PlayerBodyCoreType)
    self._state.player_body_core_type = type
end

--- @brief
function rt.GameState:get_player_body_core_type()
    return self._state.player_body_core_type
end

--- @brief
function rt.GameState:get_pause_on_focus_lost()
    return bd.get_config().pause_on_focus_lost
end

--- @brief
function rt.GameState:pause_on_focus_lost(b)
    meta.typecheck(b, mt.Boolean)
    bd.get_config().pause_on_focus_lost = b
end

--- @brief
function rt.GameState:load_default_input_binding()
    self._input_action_to_keyboard_key, self._input_action_to_controller_button = bd.get_default_keybinding()
    local valid, error = self:_validate_input_binding()

    if valid then
        self:_update_reverse_binding()
    else
        rt.error("In rt.GameState.validate_input_binding: ", error)
    end
end

--- @brief
function rt.GameState:_validate_input_binding()
    local unassigned_keyboard = {}
    local unassigned_keyboard_active = false

    local unassigned_controller = {}
    local unassigned_controller_active = false

    local native_keyboard_to_action = {}
    local double_assigned_keyboard = {}
    local double_assigned_keyboard_active = false

    local native_controller_to_action = {}
    local double_assigned_controller = {}
    local double_assigned_controller_active = false

    local unused_actions = {}

    local input_actions = {} -- Set
    for action in values(meta.get_enum_values(rt.InputAction)) do
        input_actions[action] = true
    end

    -- verify that all actions have an assignment
    for action in keys(input_actions) do
        local keyboard_entry = self._input_action_to_keyboard_key[action]

        local keyboard_unused = false
        local keyboard

        if keyboard_entry == nil then
            keyboard_unused = false
        else
            if #keyboard_entry == 0 then
                table.insert(unassigned_keyboard, action)
                unassigned_keyboard_active = true
            end

            for key in values(keyboard_entry) do
                local entry = native_keyboard_to_action[key]
                if entry == nil then
                    entry = {}
                    native_keyboard_to_action[key] = entry
                end

                entry[action] = true -- set, since enum has aliases
            end
        end

        local controller_entry = self._input_action_to_controller_button[action]
        local controller_unused = false
        local controller

        if controller_entry == nil then
            controller_unused = true
        else
            if #controller_entry == 0 then
                table.insert(unassigned_controller, action)
                unassigned_controller_active = true
            end

            for button in values(controller_entry) do
                local entry = native_controller_to_action[button]
                if entry == nil then
                    entry = {}
                    native_controller_to_action[button] = entry
                end

                entry[action] = true
            end
        end
    end

    local valid = not unassigned_keyboard_active and not unassigned_controller_active

    if not valid then
        local translation = rt.Translation.game_state.validate_keybinding_error
        local indent = "\t"
        local input_action_to_string = rt.Translation.input_action_to_string

        local error = {}

        if unassigned_keyboard_active then
            table.insert(error, translation.unassigned_keyboard_message)
            local line = { indent }
            for i, action in ipairs(unassigned_keyboard) do
                table.insert(line, input_action_to_string(action))
                if i ~= #unassigned_keyboard then
                    table.insert(line, ", ")
                end
            end
            table.insert(error, table.concat(line, ""))
        end

        if unassigned_controller_active then
            table.insert(error, translation.unassigned_controller_message)
            local line = { indent }
            for i, action in ipairs(unassigned_controller) do
                table.insert(line, input_action_to_string(action))
                if i ~= #unassigned_controller then
                    table.insert(line, ", ")
                end
            end
            table.insert(error, table.concat(line, ""))
        end

        return false, table.concat(error, "\n")
    else
        return valid, nil
    end
end

--- @brief
function rt.GameState:_update_reverse_binding()
    self._keyboard_key_to_input_action = {}
    self._controller_button_to_input_action = {}

    local input_actions = {}
    for action in values(meta.get_enum_values(rt.InputAction)) do input_actions[action] = true end

    for action in keys(input_actions) do
        local keyboard_binding = self._input_action_to_keyboard_key[action]
        local controller_binding = self._input_action_to_controller_button[action]
        assert(keyboard_binding ~= nil and controller_binding ~= nil)

        for key in values(keyboard_binding) do
            local actions = self._keyboard_key_to_input_action[key]
            if actions == nil then
                actions = {}
                self._keyboard_key_to_input_action[key] = actions
            end
            table.insert(actions, action)
        end

        for button in values(controller_binding) do
            local actions = self._controller_button_to_input_action[button]
            if actions == nil then
                actions = {}
                self._controller_button_to_input_action[button] = actions
            end
            table.insert(actions, action)
        end
    end
end

--- @brief
function rt.GameState:get_input_binding(input_action, method)
    meta.typecheck(input_action, rt.InputAction)
    local keyboard_entry = self._input_action_to_keyboard_key[input_action]
    local controller_entry = self._input_action_to_controller_button[input_action]

    if method == rt.InputMethod.KEYBOARD then
        if keyboard_entry == nil then
            return {}
        else
            return table.deepcopy(keyboard_entry)
        end
    elseif method == rt.InputMethod.CONTROLLER then
        if controller_entry == nil then
            return {}
        else
            return table.deepcopy(controller_entry)
        end
    elseif method == nil then
        local keyboard, controller = {}, {}
        if keyboard_entry ~= nil then
            keyboard = table.deepcopy(keyboard_entry)
        end

        if controller_entry ~= nil then
            controller = table.deepcopy(controller_entry)
        end

        return keyboard, controller
    else
        meta.typecheck_arg_i(method, rt.InputMethod, 2) -- always throws
    end
end

--- @brief
function rt.GameState:get_has_input_binding(input_action, method)
    local keyboard_entry = self._input_action_to_keyboard_key[input_action]
    local controller_entry = self._input_action_to_controller_button[input_action]

    if method == rt.InputMethod.KEYBOARD then
        return keyboard_entry ~= nil
    elseif method == rt.InputMethod.CONTROLLER then
        return controller_entry ~= nil
    elseif method == nil then
        return keyboard_entry ~= nil, controller_entry ~= nil
    else
        meta.typecheck_arg_i(method, rt.InputMethod, 2) -- always throws
    end
end

--- @brief
function rt.GameState:get_reverse_input_binding(native, method)
    meta.typecheck(method, rt.InputMethod)
    if method == rt.InputMethod.KEYBOARD then
        return self._keyboard_key_to_input_action[native]
    elseif method == rt.InputMethod.CONTROLLER then
        return self._controller_button_to_input_action[native]
    else
        return self._keyboard_key_to_input_action[native], self._controller_button_to_input_action[native]
    end
end

--- @brief
function rt.GameState:set_input_binding(input_action_to_keyboard_key, input_action_to_controller_button)
    meta.typecheck(
        input_action_to_keyboard_key, mt.Table,
        input_action_to_controller_button, mt.Table
    )

    for key, value in pairs(input_action_to_keyboard_key) do
        if not meta.is_table(value) then
            value = { value }
            input_action_to_keyboard_key[key] = value
        end

        for i, x in ipairs(value) do
            if not meta.is_enum_value(x, rt.KeyboardKey) then
                rt.error("In rt.GameState.set_input_binding: table `input_action_to_keyboard_key` has `", x, "` at index `", i, "`, which is not a valid keyboard key")
            end
        end
    end

    for key, value in pairs(input_action_to_controller_button) do
        if not meta.is_table(value) then
            value = { value }
            input_action_to_controller_button[key] = value
        end

        for i, x in ipairs(value) do
            if not meta.is_enum_value(x, rt.ControllerButton) then
                rt.error("In rt.GameState.set_input_binding: table `input_action_to_controller_button` has `", x, "` at index `", i, "`, which is not a valid controller button")
            end
        end
    end

    local keyboard_before = table.deepcopy(self._input_action_to_keyboard_key)
    local controller_before = table.deepcopy(self._input_action_to_controller_button)

    for action, entry in pairs(input_action_to_keyboard_key) do
        if not meta.is_table(entry) then entry = { entry } end
        meta.typecheck(action, rt.InputAction)
        for key in values(entry) do
            meta.typecheck(key, rt.KeyboardKey)
        end
    end

    for action, entry in pairs(input_action_to_controller_button) do
        if not meta.is_table(entry) then entry = { entry } end
        meta.typecheck(action, rt.InputAction)
        for button in values(entry) do
            meta.typecheck(button, rt.ControllerButton)
        end
    end

    self._input_action_to_keyboard_key = input_action_to_keyboard_key
    self._input_action_to_controller_button = input_action_to_controller_button

    local valid, error = self:_validate_input_binding()
    if not valid then
        -- restore backup
        self._input_action_to_keyboard_key = keyboard_before
        self._input_action_to_controller_button = controller_before
        return false, error
    else
        self:_update_reverse_binding()
        return true
    end
end

--- @brief
function rt.GameState:_init_save_directory()
    local save_prefix = rt.settings.game_state.save_directory
    if not bd.exists(save_prefix) then
        bd.create_directory(save_prefix)
        rt.log("In rt.GameState._init_save_directory: created `", save_prefix, "` directory")
    end
end

local _save_pattern = "(%d+).*"

--- @brief
function rt.GameState:save()
    self:_init_save_directory()

    local state = self._state
    for key, value in pairs(bd.get_config()) do
        state[key] = value
    end

    local settings = rt.settings.game_state

    state[settings.save_keyboard_binding_prefix] = self._input_action_to_keyboard_key
    state[settings.save_controller_binding_prefix] = self._input_action_to_controller_button

    local serialized
    if settings.encrypt_save == true then
        serialized = table.encrypt(state)
    else
        rt.assert(
            table.is_serializable(state),
            "In rt.GameState.save: state is not fully serializable"
        )
        serialized = "return " .. table.serialize(state)
    end

    -- find latest save id
    local max_save_id = 0
    bd.apply_recursively(settings.save_directory, function(path, filename)
        local number = math.to_number(string.match(filename, settings.save_file_prefix .. _save_pattern))
        if number ~= nil then
            max_save_id = math.max(max_save_id, number)
        end
    end)

    local save_name = bd.join_path(settings.save_directory, settings.save_file_prefix .. tostring(max_save_id + 1))
    local success, error_maybe = pcall(bd.create_file, save_name, serialized)
    if success ~= true then
        rt.fatal("In rt.GameState.save: unable to write save to `", bd.join_path(bd.get_save_directory(), save_name), "`: ", error_maybe)
    else
        rt.log("in rt.GameState.save: saved `", bd.join_path(bd.get_save_directory(), save_name), "`")
    end
end

--- @brief load and validte the newest available save file
function rt.GameState:load_save()
    local settings = rt.settings.game_state

    local max_save_id = -math.huge
    local max_save_name
    bd.apply_recursively(settings.save_directory, function(path, filename)
        local number = math.to_number(string.match(filename, settings.save_file_prefix .. _save_pattern))
        if number ~= nil then
            if max_save_id < number then
                max_save_id = number
                max_save_name = path
            end
        end
    end)

    if max_save_name == nil then return end

    local result = table.decrypt(bd.read_file(max_save_name))
    if result == nil then
        rt.error("In rt.GameState.load_save: save at `", max_save_name, "` is corrupted")
        return
    end

    -- sanitize and load from state
    local config = bd.get_config()

    for key in keys(config) do
        if key == settings.save_keyboard_binding_prefix or key == settings.save_controller_binding_prefix then
            -- load keybinds
            local enum = ternary(
                key == settings.save_keyboard_binding_prefix,
                rt.KeyboardKey,
                rt.ControllerButton
            )

            local binding = result[key]
            local is_valid = true
            for input_action, assigned in pairs(binding) do
                if not meta.is_enum_value(input_action, rt.InputAction) then
                    is_valid = false
                    break
                end

                for v in values(assigned) do
                    if not meta.is_enum_value(v, enum) then
                        is_valid = false
                        break
                    end
                end
            end

            if key == settings.save_keyboard_binding_prefix then
                self._input_action_to_keyboard_key = binding
            elseif key == settings.save_controller_binding_prefix then
                self._keyboard_key_to_input_action = binding
            end
        elseif config[key] ~= nil then
            -- load config
            local value = result[key]
            if value ~= nil then
                local validation_success
                validation_success, value = bd.config.validate_settings_entry(key, value)
                if validation_success == true then
                    config[key] = value
                end

                result[key] = nil
            end
        else
           -- load gamestate
        end
    end

    self:_validate_input_binding()
    self:_update_reverse_binding()
    rt.log("In rt.GameState.load_save: successfully loaded save at `", bd.join_path(
        bd.get_save_directory(),
        settings.save_directory,
        bd.get_file_name(max_save_name)
    ), "`")
end

--- @brief
function rt.GameState:_init_log_directory()
    local log_prefix = bd.join_path(bd.get_save_directory(), rt.settings.game_state.log_directory)
    if not bd.exists(log_prefix) then
        bd.create_directory(log_prefix)
    end
end

--- @brief
function rt.GameState:get_player()
    return self._player
end

--- @brief
function rt.GameState:get_language()
    return bd.get_config().language
end

--- @brief
function rt.GameState:set_language(language)
   meta.typecheck(language, rt.Language)
    bd.get_config().language = language
end

require "common.game_state_stage"

rt.GameState = rt.GameState()
rt.GameState._player = rt.Player()
