require "common.scene"
require "common.keybinding_indicator"
require "common.control_indicator"
require "menu.message_dialog"
require "menu.verbose_info_panel"
require "menu.settings_scene"

rt.settings.keybinding_scene = {
    spacer_width = 3
}

--- @class mn.KeybindingScene
mn.KeybindingScene = meta.class("KeybindingsScene", rt.Scene)

--- @class mn.KeybindingScene.Item
mn.KeybindingScene.Item = meta.class("KeybindingsSceneItem", rt.Widget)

local sound_ids = require "menu.menu_sound_ids"

--- @brief [internal]
function mn.KeybindingScene.Item:instantiate(t)
    meta.install(self, t)
end

--- @brief [internal]
function mn.KeybindingScene.Item:realize()
    self.prefix:realize()
    self.controller_indicator:realize()
    self.keyboard_indicator:realize()
end

--- @brief [internal]
function mn.KeybindingScene.Item:draw()
    self.prefix:draw()
    self.controller_indicator:draw()
    self.keyboard_indicator:draw()
    self.spacer_outline:draw()
    self.spacer:draw()
end

local _ellipses = "\u{2026}"
local _shader = rt.Shader("menu/settings_scene_background.glsl", { MODE = 1 })
local _lch_texture = rt.LCHTexture(1, 1, 512)

--- @brief
function mn.KeybindingScene:instantiate()
    self._background_only = false

    local translation = rt.Translation.keybinding_scene
    self._control_indicator = rt.ControlIndicator(
        rt.ControlIndicatorButton.UP_DOWN, translation.control_indicator_move,
        rt.ControlIndicatorButton.CONFIRM, translation.control_indicator_select,
        rt.ControlIndicatorButton.BACK, translation.control_indicator_back,
        rt.ControlIndicatorButton.RESET, translation.control_indicator_reset_to_default,
        rt.ControlIndicatorButton.PAUSE, translation.control_indicator_abort
    )

    self._heading_label = rt.Label("<b>" .. translation.heading .. "</b>")
    self._heading_label:set_wrap_mode(rt.LabelWrapMode.SINGLE_LINE)
    self._heading_label_frame = rt.Frame()

    self._confirm_exit_dialog = mn.MessageDialog(
        translation.confirm_exit_message,
        translation.confirm_exit_submessage,
        mn.MessageDialogOption.ACCEPT, mn.MessageDialogOption.CANCEL
    )

    self._confirm_reset_to_default_dialog = mn.MessageDialog(
        translation.confirm_reset_to_default_message,
        translation.confirm_reset_to_default_submessage,
        mn.MessageDialogOption.ACCEPT, mn.MessageDialogOption.CANCEL
    )

    self._keybinding_invalid_dialog = mn.MessageDialog(
        translation.keybinding_invalid_message,
        "", -- set on check,
        mn.MessageDialogOption.CANCEL
    )

    self._verbose_info = mn.VerboseInfoPanel()
    self._list = mn.ScrollableList()

    -- items

    local input_action_order = {
        rt.InputAction.UP,
        rt.InputAction.RIGHT,
        rt.InputAction.DOWN,
        rt.InputAction.LEFT,

        rt.InputAction.JUMP,
        rt.InputAction.SPRINT,
        rt.InputAction.INTERACT,

        rt.InputAction.CONFIRM,
        rt.InputAction.BACK,
        rt.InputAction.RESET,
        rt.InputAction.PAUSE,
        rt.InputAction.SPECIAL
    }

    local input_action_to_verbose_info = {
        [rt.InputAction.UP] = mn.VerboseInfoObject.INPUT_ACTION_UP,
        [rt.InputAction.RIGHT] = mn.VerboseInfoObject.INPUT_ACTION_RIGHT,
        [rt.InputAction.DOWN] = mn.VerboseInfoObject.INPUT_ACTION_DOWN,
        [rt.InputAction.LEFT] = mn.VerboseInfoObject.INPUT_ACTION_LEFT,

        [rt.InputAction.JUMP] = mn.VerboseInfoObject.INPUT_ACTION_JUMP,
        [rt.InputAction.SPRINT] = mn.VerboseInfoObject.INPUT_ACTION_SPRINT,
        [rt.InputAction.INTERACT] = mn.VerboseInfoObject.INPUT_ACTION_INTERACT,

        [rt.InputAction.CONFIRM] = mn.VerboseInfoObject.INPUT_ACTION_CONFIRM,
        [rt.InputAction.BACK] = mn.VerboseInfoObject.INPUT_ACTION_BACK,
        [rt.InputAction.RESET] = mn.VerboseInfoObject.INPUT_ACTION_RESET,
        [rt.InputAction.PAUSE] = mn.VerboseInfoObject.INPUT_ACTION_PAUSE,
        [rt.InputAction.SPECIAL] = mn.VerboseInfoObject.INPUT_ACTION_SPECIAL
    }

    local prefix_prefix, prefix_postfix = "<b>", "</b>"

    local scene = self
    for input_action in values(input_action_order) do
        if rt.GameState:get_has_input_binding(input_action) then
            local text = rt.Translation.input_action_to_string(input_action)

            local info = input_action_to_verbose_info[input_action]
            assert(text ~= nil, input_action)
            assert(info ~= nil, input_action)

            local item = mn.KeybindingScene.Item({
                prefix = rt.Label(prefix_prefix .. text .. prefix_postfix),
                input_action = input_action,
                keyboard_indicator = rt.KeybindingIndicator(),
                keyboard_key = nil,
                controller_indicator = rt.KeybindingIndicator(),
                controller_button = nil,
                spacer = rt.Rectangle(),
                spacer_outline = rt.Rectangle(),
                info = info,
            })

            item.prefix:set_wrap_mode(rt.LabelWrapMode.SINGLE_LINE)

            item.spacer_outline:set_color(rt.Palette.BLACK)
            item.spacer:set_color(rt.Palette.FOREGROUND)
            for space in range(item.spacer, item.spacer_outline) do
                item.spacer:set_corner_radius(2)
            end

            item.set_selection_state = function(self, state)
                if state == rt.SelectionState.ACTIVE then
                    scene._verbose_info:show(item.info)
                end
            end

            item.set_keyboard_indicator = function(self, key)
                if key == nil then
                    self.keyboard_indicator:create_as_label(_ellipses)
                else
                    self.keyboard_indicator:create_from_keyboard_key(key)
                    self.keyboard_key = key
                end
            end

            item.set_controller_indicator = function(self, button)
                if button == nil then
                    self.controller_indicator:create_as_label(_ellipses)
                else
                    self.controller_indicator:create_from_gamepad_button(button)
                    self.controller_button = button
                end
            end

            self._list:add_item(item)
        end
    end

    self:_update_all_indicators()

    -- input
    self._listening_active = false
    self._listening_item = nil

    self._scroll_elapsed = 0
    self._scroll_active = false
    self._scroll_direction = nil

    for dialog in range(
        self._confirm_exit_dialog,
        self._confirm_reset_to_default_dialog,
        self._keybinding_invalid_dialog
    ) do
        dialog:signal_connect(self, "presented", function()
            self:_abort_listening()
        end)
    end

    local handle_input_action_pressed = function(which)
        if self._listening_active then return end

        if self._confirm_exit_dialog:get_is_active() then
            self._confirm_exit_dialog:handle_button(which)
        elseif self._confirm_reset_to_default_dialog:get_is_active() then
            self._confirm_reset_to_default_dialog:handle_button(which)
        elseif self._keybinding_invalid_dialog:get_is_active() then
            self._keybinding_invalid_dialog:handle_button(which)
        elseif which == rt.InputAction.UP then
            self:_start_scroll(rt.Direction.UP)
        elseif which == rt.InputAction.DOWN then
            self:_start_scroll(rt.Direction.DOWN)
        elseif which == rt.InputAction.CONFIRM then
            if self._listening_active == false then
                self._listening_active = true
                self._listening_item = self._list:get_selected_item()

                if self._input:get_input_method() == rt.InputMethod.KEYBOARD then
                    self._listening_item:set_keyboard_indicator(nil)
                elseif self._input:get_input_method() == rt.InputMethod.CONTROLLER then
                    self._listening_item:set_controller_indicator(nil)
                end

                self._start_listen_sound_handler = rt.SoundManager:play(sound_ids.left, { stop = self._start_listen_sound_handler })
            end
        elseif which == rt.InputAction.RESET then
            if self:_was_modified() then
                self._confirm_reset_to_default_dialog:signal_connect(self, "selection", function(dialog, option)
                    if option == mn.MessageDialogOption.ACCEPT then
                        rt.GameState:load_default_input_binding()
                        self:_update_all_indicators()
                        self._reset_sound_handler = rt.SoundManager:play(sound_ids.reset, { stop = self._reset_sound_handler })
                    end

                    dialog:close()
                    return meta.DISCONNECT_SIGNAL
                end)

                self._confirm_reset_to_default_dialog:present()
            else
                -- noop
            end
        elseif which == rt.InputAction.BACK then
            self:_exit(true) -- save bindings
        elseif which == rt.InputAction.PAUSE then
            self:_exit(false) -- reset bindings
        elseif which == rt.InputAction.SPECIAL then
            self._background_only = true
        end
    end

    local handle_input_action_released = function(which)
        if which == rt.InputAction.UP or which == rt.InputAction.DOWN then
            self:_stop_scroll()
        elseif which == rt.InputAction.SPECIAL then
            self._background_only = false
        end
    end

    local signal_handler = self

    self._input = rt.InputSubscriber()
    self._input:signal_connect(signal_handler, "pressed", function(_, which)
        handle_input_action_pressed(which)
    end)

    self._input:signal_connect(signal_handler, "released", function(_, which)
        handle_input_action_released(which)
    end)

    self._joystick_gesture = rt.JoystickGestureDetector()
    self._joystick_gesture:signal_connect(signal_handler, "pressed", function(_, which)
        handle_input_action_pressed(which)
    end)

    self._joystick_gesture:signal_connect(signal_handler, "released", function(_, which)
        handle_input_action_released(which)
    end)

    self._input:signal_connect(signal_handler, "input_method_changed", function(_, new)
        self:_abort_listening()
        self._abort_sound_handler = rt.SoundManager:play(sound_ids.back, { stop = self._abort_sound_handler })
    end)

    self._input:signal_connect(signal_handler, "keyboard_key_pressed", function(_, which)
        if not self._listening_active then return end
        self._listening_item:set_keyboard_indicator(which)
        self._listening_active = false
        rt.InputManager:flush()
        self._end_listen_sound_handler = rt.SoundManager:play(sound_ids.right, { stop = self._end_listen_sound_handler })
    end)

    self._input:signal_connect(signal_handler, "controller_button_pressed", function(_, which)
        if not self._listening_active then return end
        self._listening_item:set_controller_indicator(which)
        self._listening_active = false
        rt.InputManager:flush()
        self._end_listen_sound_handler = rt.SoundManager:play(sound_ids.right, { stop = self._end_listen_sound_handler })
    end)
end

--- @brief
function mn.KeybindingScene:realize()
    for widget in range(
        self._control_indicator,
        self._heading_label,
        self._heading_label_frame,
        self._confirm_exit_dialog,
        self._confirm_reset_to_default_dialog,
        self._keybinding_invalid_dialog,
        self._verbose_info,
        self._list
    ) do
        widget:realize()
    end
end

--- @brief
function mn.KeybindingScene:size_allocate(x, y, width, height)

    local m = rt.SceneManager:get_margin_unit()
    local outer_margin = 2 * m
    local item_outer_margin = 2 * m

    for dialog in range(
        self._confirm_exit_dialog,
        self._confirm_reset_to_default_dialog,
        self._keybinding_invalid_dialog
    ) do
        dialog:reformat(x, y, width, height)
    end

    local control_w, control_h = self._control_indicator:measure()

    local heading_w, heading_h = self._heading_label:measure()
    local left_x, top_y = x + outer_margin, y + outer_margin
    local heading_frame_h = math.max(heading_h + 2 * m, control_h)
    self._heading_label_frame:reformat(left_x, top_y, heading_w + 2 * item_outer_margin, heading_frame_h)
    self._heading_label:reformat(left_x + item_outer_margin, top_y + 0.5 * heading_frame_h - 0.5 * heading_h)

    local current_x, current_y = left_x, top_y + heading_frame_h + m
    self._control_indicator:reformat(
        x + width - outer_margin - control_w, top_y,
        control_w, control_h
    )

    local list_w = 2 / 3 * width - 2 * outer_margin + self._list:get_scrollbar_width()

    local verbose_info_w = width - list_w - 2 * outer_margin - m
    local verbose_info_h = height - 2 * outer_margin - heading_frame_h - m
    self._verbose_info:reformat(
        x + width - outer_margin - verbose_info_w, current_y, verbose_info_w, verbose_info_h
    )

    local max_prefix_w = -math.huge
    for i = 1, self._list:get_n_items() do
        local item = self._list:get_item(i)
        local prefix_w, prefix_h = item.prefix:measure()
        max_prefix_w = math.max(max_prefix_w, prefix_w)
    end


    for i = 1, self._list:get_n_items() do
        local item = self._list:get_item(i)
        item.size_allocate = function(self, x, y, width, height)
            local prefix_w, prefix_h = self.prefix:measure()

            self.prefix:reformat(
                x + item_outer_margin,
                y + 0.5 * height - 0.5 * prefix_h
            )

            local widget_w, widget_h = height, height

            local widget_left_x = x + item_outer_margin + max_prefix_w + m
            local widget_right_x = x + width - item_outer_margin
            local widget_area_w = widget_right_x - widget_left_x
            local widget_margin = (widget_area_w - 2 * widget_w) / (2 + 1)

            local left_indicator_x = love.graphics.getWidth() / 3 - 0.5 * widget_w
            self.keyboard_indicator:reformat(
                left_indicator_x,
                y + 0.5 * height - 0.5 * widget_h,
                widget_w,
                widget_h
            )

            local right_indicator_x = love.graphics.getWidth() / 2 - 0.5 * widget_w
            self.controller_indicator:reformat(
                right_indicator_x,
                y + 0.5 * height - 0.5 * widget_h,
                widget_w,
                widget_h
            )

            local spacer_x = math.mix(love.graphics.getWidth() / 3, love.graphics.getWidth() / 2, 0.5)
            self.spacer:reformat(
                spacer_x,
                y + m,
                rt.settings.keybinding_scene.spacer_width * rt.SceneManager:get_pixel_scale(),
                height - 2 * m
            )

            self.spacer_outline:reformat(
                spacer_x,
                y + m,
                rt.settings.keybinding_scene.spacer_width * rt.SceneManager:get_pixel_scale() + 2,
                height - 2 * m
            )
        end

        item.measure = function(self)
            local prefix_w, prefix_h = self.prefix:measure()
            return prefix_w + 2 * outer_margin, 2 * prefix_h + 2 * m
        end
    end

    self._list:reformat(
        current_x, current_y,
        list_w,
        verbose_info_h
    )
end

--- @brief
function mn.KeybindingScene:update(delta)
    for widget in range(
        self._confirm_reset_to_default_dialog,
        self._confirm_exit_dialog,
        self._keybinding_invalid_dialog
    ) do
        widget:update(delta)
    end

    if self._scroll_active then
        local step = 1 / rt.settings.settings_scene.scroll_ticks_per_second
        while self._scroll_elapsed > step do
            self._scroll_elapsed = self._scroll_elapsed - step
            if self._scroll_direction == rt.Direction.UP then
                if self._list:scroll_up() then
                    self._up_sound_handler = rt.SoundManager:play(sound_ids.up, { stop = self._up_sound_handler })
                end
            elseif self._scroll_direction == rt.Direction.DOWN then
                if self._list:scroll_down() then
                    self._down_sound_handler = rt.SoundManager:play(sound_ids.down, { stop = self._down_sound_handler })
                end
            end
        end

        self._scroll_elapsed = self._scroll_elapsed + delta
    end
end

--- @brief
function mn.KeybindingScene:_update_all_indicators()
    for i = 1, self._list:get_n_items() do
        local item = self._list:get_item(i)
        local keyboard_binding = rt.GameState:get_input_binding(item.input_action, rt.InputMethod.KEYBOARD)[1]
        if keyboard_binding ~= nil then
            item:set_keyboard_indicator(keyboard_binding)
        end

        local controller_binding = rt.GameState:get_input_binding(item.input_action, rt.InputMethod.CONTROLLER)[1]
        if controller_binding ~= nil then
            item:set_controller_indicator(controller_binding)
        end
    end

    if self:get_is_realized() then self:reformat() end
end

--- @brief
function mn.KeybindingScene:_was_modified()
    for i = 1, self._list:get_n_items() do
        local item = self._list:get_item(i)
        local expected = rt.GameState:get_input_binding(item.input_action, rt.InputMethod.KEYBOARD)[1]
        if expected ~= nil then
            if item.keyboard_key ~= nil and item.keyboard_key ~= expected then return true end
        end

        expected = rt.GameState:get_input_binding(item.input_action, rt.InputMethod.CONTROLLER)[1]
        if expected ~= nil then
            if item.controller_button ~= nil and item.controller_button ~= expected then return true end
        end
    end

    return false
end

--- @brief
function mn.KeybindingScene:_abort_listening()
    if self._listening_active == false then return end
    local item = self._listening_item
    item:set_keyboard_indicator(item.keyboard_key)
    item:set_controller_indicator(item.controller_button)
    self._listening_active = false
end

--- @brief
function mn.KeybindingScene:_start_scroll(direction)
    if self._scroll_active == false then
        self._scroll_active = true
        self._scroll_elapsed = 1 / rt.settings.settings_scene.scroll_ticks_per_second
    end

    self._scroll_direction = direction
end

--- @brief
function mn.KeybindingScene:_stop_scroll()
    self._scroll_active = false
end

--- @brief
function mn.KeybindingScene:_exit(save)
    if not self:_was_modified() then
        rt.SceneManager:pop()
        return
    end

    if self:_was_modified() then
        local can_exit = false
        if save then
            local new_input_action_to_keyboard_key = {}
            local new_input_action_to_controller_button = {}

            for i = 1, self._list:get_n_items() do
                local item = self._list:get_item(i)
                new_input_action_to_keyboard_key[item.input_action] = item.keyboard_key
                new_input_action_to_controller_button[item.input_action] = item.controller_button
            end

            local valid, error_maybe = rt.GameState:set_input_binding(
                new_input_action_to_keyboard_key,
                new_input_action_to_controller_button
            )

            if not valid then
                self._keybinding_invalid_dialog:set_submessage(error_maybe, rt.JustifyMode.LEFT)
                self._keybinding_invalid_dialog:present()
                self._error_sound_handler = rt.SoundManager:play(sound_ids.error, { stop = self._error_sound_handler })
            else
                can_exit = true
            end
        end

        if not save or can_exit then
            self._confirm_exit_dialog:signal_connect(self, "selection", function(dialog, which)
                if which == mn.MessageDialogOption.CANCEL then
                    -- noop
                    self._back_sound_handler = rt.SoundManager:play(sound_ids.back, { stop = self._back_sound_handler })
                elseif which == mn.MessageDialogOption.ACCEPT then
                    rt.SceneManager:pop()
                    self._confirm_sound_handler = rt.SoundManager:play(sound_ids.confirm, { stop = self._confirm_sound_handler })
                end

                dialog:close()
                return meta.DISCONNECT_SIGNAL
            end)
            self._confirm_exit_dialog:present()
        end
    end
end

--- @brief
function mn.KeybindingScene:draw()
    _shader:bind()
    _shader:send("elapsed", rt.SceneManager:get_elapsed())
    _shader:send("black", { rt.Palette.BLACK:unpack() })
    _shader:send("lch_texture", _lch_texture)
    love.graphics.rectangle("fill", self._bounds:unpack())
    _shader:unbind()

    if self._background_only then return end

    self._heading_label_frame:draw()
    self._heading_label:draw()
    self._verbose_info:draw()
    self._list:draw()
    self._control_indicator:draw()

    self._confirm_reset_to_default_dialog:draw()
    self._confirm_exit_dialog:draw()
    self._keybinding_invalid_dialog:draw()
end

--- @brief
function mn.KeybindingScene:enter()
    self._background_only = false
    self._input:activate()
    rt.SceneManager:set_use_fixed_timestep(false)
    self._list:set_selected_item(1)
    self:_abort_listening()
    self:_update_all_indicators()
end

--- @brief
function mn.KeybindingScene:exit()
    self._input:activate()
    self:_abort_listening()
end
