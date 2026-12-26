local BOOLEAN_TYPE = mt.Boolean
local BOOLEAN = function(default)
    return {
        type = BOOLEAN_TYPE,
        default = default
    }
end

local ENUM_TYPE = "Enum"
local ENUM = function(default, ...)
    return {
        type = ENUM_TYPE,
        default = default,
        values = { ... }
    }
end

local FLOAT_RANGE_TYPE = "FloatRange"
local FLOAT_RANGE = function(default, lower, upper)
    return {
        type = FLOAT_RANGE_TYPE,
        default = default,
        lower = math.min(lower, upper),
        upper = math.max(lower, upper)
    }
end

local INTEGER_RANGE_TYPE = "IntegerRange"
local INTEGER_RANGE = function(default, lower, upper)
    return {
        type = INTEGER_RANGE_TYPE,
        default = default,
        lower = math.min(lower, upper),
        upper = math.max(lower, upper)
    }
end

local POWER_OF_2_RANGE = function(default, min, max)
    local values = {}
    for n = min, max do
        assert(n >= 1)
        table.insert(values, 2^n)
    end

    return {
        type = ENUM_TYPE,
        default = 2^default,
        values = values
    }
end

do
    local height = 600
    local aspect_ratio = 16 / 9

    require "common.meta"
    require "common.vsync_mode"
    require "common.msaa_quality"
    require "common.bloom_quality"
    require "common.player_sprint_mode"
    require "common.language"
    require "common.internal_resolution"

    bd.config.entries = {
        -- global internals
        enable_debug_mode = BOOLEAN(false),
        enable_profiling_mode = BOOLEAN(false),

        -- should window initialize in fullscreen mode
        is_fullscreen = BOOLEAN(false),

        -- full screen type
        fullscreen_type = ENUM("desktop",
            "desktop", "exclusive"
        ),

        -- should window have title bar
        is_borderless = BOOLEAN(true),

        -- initial window width
        window_width = INTEGER_RANGE(
            height * aspect_ratio,
            0, math.huge
        ),

        -- initial window height
        window_height = INTEGER_RANGE(
            height,
            0, math.huge
        ),

        -- scaling magnitude
        internal_resolution_scaling = ENUM(rt.InternalResolutionScaling.NONE,
            rt.InternalResolutionScaling.NONE,
            rt.InternalResolutionScaling.HALF,
            rt.InternalResolutionScaling.QUARTER,
            rt.InternalResolutionScaling.EIGHTH
        ),

        -- scaling filter mode
        internal_resolution_scaling_mode = ENUM(rt.InternalResolutionScalingMode.LINEAR,
            rt.InternalResolutionScalingMode.LINEAR,
            rt.InternalResolutionScalingMode.NEAREST
        ),

        -- if window can be resized
        is_resizable = BOOLEAN(true),

        -- if dpi scale should be applied, also sets `highdpi`
        use_dpi_scale = BOOLEAN(false),

        -- which renderers are allowed
        allow_opengl = BOOLEAN(true),
        allow_vulkan = BOOLEAN(true),
        allow_metal = BOOLEAN(true),

        -- whether to use sRGB for the backbuffer
        use_gamma_correction = BOOLEAN(false),

        -- vsync mode
        vsync = ENUM(rt.VSyncMode.ADAPTIVE,
            rt.VSyncMode.OFF,
            rt.VSyncMode.ON,
            rt.VSyncMode.ADAPTIVE
        ),

        -- graphics
        msaa = ENUM(rt.MSAAQuality.GOOD,
            rt.MSAAQuality.OFF,
            rt.MSAAQuality.GOOD,
            rt.MSAAQuality.BETTER,
            rt.MSAAQuality.BEST
        ),

        -- apply hdr tonemapping as post processing
        is_hdr_enabled = BOOLEAN(true),

        -- bloom blur quality
        bloom_quality = ENUM(rt.BloomQuality.NORMAL,
            rt.BloomQuality.OFF,
            rt.BloomQuality.LOWEST,
            rt.BloomQuality.LOW,
            rt.BloomQuality.NORMAL,
            rt.BloomQuality.BETTER,
            rt.BloomQuality.BEST
        ),

        -- light map
        is_dynamic_lighting_enabled = BOOLEAN(true),

        -- light map config
        dynamic_lighting_start_n_point_lights = POWER_OF_2_RANGE(9, 1, 12), -- 2^9 = 512
        dynamic_lighting_max_n_point_lights = POWER_OF_2_RANGE(10, 1, 13), -- 2^10 = 1024

        dynamic_lighting_start_n_segment_lights = POWER_OF_2_RANGE(8, 4, 12), -- 2^8 = 256
        dynamic_lighting_max_n_segment_lights = POWER_OF_2_RANGE(9, 4, 12), -- 2^9 = 512

        dynamic_lighting_start_n_point_lights_per_tile = POWER_OF_2_RANGE(6, 1, 10), -- 2^6 = 64
        dynamic_lighting_max_n_point_lights_per_tile = POWER_OF_2_RANGE(8, 3, 10), -- 2^8 = 256

        dynamic_lighting_start_n_segment_lights_per_tile = POWER_OF_2_RANGE(4, 1, 9), -- 2^4 = 16
        dynamic_lighting_max_n_segment_lights_per_tile = POWER_OF_2_RANGE(7, 1, 9), -- 2^7 = 128

        -- enable dynamic shadows
        are_dynamic_shadows_enabled = BOOLEAN(true),

        -- enable mirror
        are_reflections_enabled = BOOLEAN(true),

        -- enable background animation
        is_background_animated = BOOLEAN(true),

        -- screen shake
        is_screen_shake_enabled = BOOLEAN(true),

        -- camera zoom in / out
        is_camera_zoom_inverted = BOOLEAN(false),

        -- non-diagetic overlay
        draw_debug_information = BOOLEAN(true),
        draw_speedrun_splits = BOOLEAN(true),

        -- should system console be shown
        show_console = BOOLEAN(true),

        -- should engine stop updating on focus lost
        pause_on_focus_lost = BOOLEAN(true),

        -- audio
        sound_effect_level = FLOAT_RANGE(1, 0, 1),
        music_level = FLOAT_RANGE(1, 0, 1),

        -- language
        language = ENUM(rt.Language.ENGLISH,
            rt.Language.ENGLISH,
            rt.Language.JAPANESE,
            rt.Language.GERMAN
        ),

        -- accessibility
        is_color_blind_mode_enabled = BOOLEAN(false),
        text_speed = FLOAT_RANGE(1, 0, 1),

        -- controls
        player_sprint_mode = ENUM(rt.PlayerSprintMode.HOLD_TO_SPRINT,
            rt.PlayerSprintMode.HOLD_TO_SPRINT,
            rt.PlayerSprintMode.HOLD_TO_WALK
        ),

        is_input_buffering_enabled = BOOLEAN(true),

        double_press_threshold = FLOAT_RANGE(0.5,
            0, 1
        ),

        joystick_deadzone = FLOAT_RANGE(0.05,
            0, 0.95
        ),

        trigger_deadzone = FLOAT_RANGE(0,
            0, 0.95
        ),

        controller_vibration_strength = FLOAT_RANGE(1, 0, 1),
    }
end

--- @brief check if a config entry has the correct format
bd.config.validate_settings_entry = function(key, value)
    local throw = function(...)
        rt.fatal("In bd.config.validate_settings_entry: ", ...)
    end

    value = string.match(tostring(value), '^"(.-)"$') or value -- strip `"`

    local to_number = function(value)
        local success, number_or_error = pcall(tonumber, value)
        if success == true then
            return number_or_error
        else
            return nil
        end
    end

    local to_string = function(value)
        if value == "nil" then
            return "nil"
        else
            return tostring(value)
        end
    end

    local to_boolean = function(value)
        if value == true or value == "true" or to_number(value) == 1 then
            return true
        elseif value == false or value == "false" or to_number(value) == 0 then
            return false
        end
    end

    local entry = bd.config.entries[key]
    if entry == nil then
        throw("unrecognized settings key `", key, "`")
        return false, nil
    end

    if entry.type == BOOLEAN_TYPE then
        value = to_boolean(value)
        if not (value == true or value == false) then
            throw("for key `", key, "`, expected `true` or `false`, got `", value, "`")
            return false, nil
        end
    elseif entry.type == ENUM_TYPE then
        local as_number = to_number(value)
        local as_string = tostring(value)
        local as_boolean = to_boolean(value)

        local is_valid = false
        for _, enum_value in ipairs(entry.values) do
            if value == enum_value
                or as_number == enum_value
                or as_string == enum_value
                or as_boolean == enum_value
            then
                is_valid = true
            end

            if type(entry.default) == "string" then
                value = as_string
            elseif type(entry.default) == "number" then
                value = as_number
            elseif type(entry.default) == "boolean" then
                value = as_boolean
            end

            if is_valid == true then break end
        end

        if not is_valid then
            local to_throw = {
                "for key `", key, "`, expected one of "
            }

            for i, enum_value in ipairs(entry.values) do
                table.insert(to_throw, "`")
                table.insert(to_throw, to_string(enum_value))
                table.insert(to_throw, "`")
                if i ~= #entry.values then
                    table.insert(to_throw, ", ")
                end
            end

            table.insert(to_throw, "; got `")
            table.insert(to_throw, tostring(value))
            table.insert(to_throw, "`")

            throw(table.concat(to_throw))
            return false, nil
        end
    elseif entry.type == INTEGER_RANGE_TYPE then
        value = to_number(value)

        -- findent nearest valid integer if float
        if math.fmod(value, 1) ~= 0 then
            for round in range(math.round, math.floor, math.ceil) do
                if round(value) >= entry.lower and round(value) <= entry.upper then
                    value = round(value)
                    break
                end
            end
        end

        if math.fmod(value, 1) ~= 0 or value < entry.lower or value > entry.upper then
            throw("for key `", key, "` expected integer in range [", entry.lower, ", ", entry.upper, "], got `", value, "`")
            return false, nil
        end
    elseif entry.type == FLOAT_RANGE_TYPE then
        value = to_number(value)
        if value < entry.lower or value > entry.upper then
            throw("for key `", key, "` expected float in range [", entry.lower, ", ", entry.upper, "], got `", value, "`")
            return false, nil
        end
    else
        rt.assert(false, "In ow.config.validate_settings_entry: unknown entry type `", to_string(entry.type), "`")
        return false, nil
    end

    return true, value
end

bd.config.parse_settings_from_string = function(str)
    local out = {}
    local parsed = bd.config._string_to_table(str)

    for key, value in pairs(parsed) do
        local success = false
        success, value = bd.config.validate_settings_entry(key, value)

        if success then
            out[key] = value
        end
    end

    return bd.config._make_immutable(out)
end

do -- load default config
    for key, entry in pairs(bd.config.entries) do
        if not bd.config.validate_settings_entry(key, entry.default) then
            rt.error("In config.lua: default value for entry `", key, "` is invalid")
        end
    end

    local path = bd.config.default_settings_path
    local success, file_or_error = pcall(love.filesystem.read, path)

    if not success then
        rt.error("In bd.parse_config: unable to open config file at `", path, "`: ", file_or_error)
    else
        bd.config.default_settings = bd.config.parse_settings_from_string(file_or_error)
        bd.config.settings = table.deepcopy(bd.config.default_settings)
    end

    for t in range(bd.config, bd.config.settings, bd.config.default_settings) do
        setmetatable(t, {
            __index = function(_, key)
                rt.error("In bd.config: trying to access field `", key, "`, but it does not exist")
            end
        })
    end
end

-- make screen size even
for config in range(bd.config.default_settings, bd.config.settings) do
    for which in range("window_width", "window_height") do
        if config[which] % 2 == 1 then config[which] = config[which] + 1 end
    end
end