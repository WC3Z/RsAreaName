-- A separate, movable window with all the settings, opened from the plugin's
-- page. Its tabs are Text (how titles look and how long they show), Sound,
-- Areas (which kinds of area, and which kingdoms, places, boss fights and
-- heists get titles) and Death (the YOU DIED screen and the death jingle).
local db = require("src/database/db")
local title_styles = require("src/ui/title_styles")
local title_sounds = require("src/ui/title_sounds")
local death_screen = require("src/ui/death_screen")
local world_areas = require("src/game/world_areas")
local settings_controls = require("src/interface/settings_controls")
local area_checkboxes = require("src/interface/area_checkboxes")

local settings_window = {}

local window
local tabs

local key_subscription_name = "area-names-settings-escape"

-- Which area lists are open, by heading. Kept while the game is running, so
-- they're still open when the window is opened again.
---@type table<string, boolean>
local open_lists = {}
-- Which tab is open, kept the same way.
local open_tab = 1

-- The main game screen, so the window can be moved anywhere over the game.
local function game_area()
    return ui.Interfaces:GetComponent(id.Component.TOPLEVEL_V2__GAME_AREA)
end

local seconds_per_tick = 0.6

---@param page table
local function add_text_page(page)
    settings_controls.add_font_choices(page, settings_controls.title_font)
    settings_controls.add_choice(page, "Colour", title_styles.colours, db.get_colour(), db.set_colour)
    page:AddText("Custom colour")
    page:AddColourPicker({
        value = db.get_custom_colour(),
        tooltip = "The colour used when Colour is Custom",
        onChange = function (_, colour)
            db.set_custom_colour(colour)
        end
    })
    page:AddText("Shadow colour")
    page:AddColourPicker({
        value = db.get_shadow_colour(),
        tooltip = "The colour of the shadow behind the title and subtitle",
        onChange = function (_, colour)
            db.set_shadow_colour(colour)
        end
    })
    settings_controls.add_toggle(
        page, "Show shields", "Shows an area's lodestone shield above its name, if it has one", db.get_show_shield(),
        db.set_show_shield
    )
    settings_controls.add_toggle(
        page, "Show subtitles", "Shows an areas subtitle if it has one", db.get_should_show_subtitle(),
        db.set_should_show_subtitle
    )

    settings_controls.add_slider(page, {
        label = function (percent) return string.format("Height on screen: %d%%", percent) end,
        min = 5,
        max = 80,
        step = 5,
        value = db.get_title_height(),
        tooltip = "How far down the screen the title is",
        on_change = db.set_title_height
    })

    settings_controls.add_slider(page, {
        label = function (percent) return string.format("width across the screen: %d%%", percent) end,
        min = 15,
        max = 85,
        step = 5,
        value = db.get_title_across_percentage(),
        tooltip = "How far across the screen the titles center is",
        on_change = db.set_title_across_percentage
    })
    settings_controls.add_fade_sliders(page, "the title", {
        get = db.get_title_timing,
        set_fade_in = db.set_fade_in,
        set_stay = db.set_stay,
        set_fade_out = db.set_fade_out
    })
    settings_controls.add_slider(page, {
        label = function (ticks)
            return "Delay after teleport: " .. settings_controls.seconds_text(ticks * seconds_per_tick)
        end,
        min = 0,
        max = 5,
        step = 1,
        value = db.get_teleport_delay_ticks(),
        tooltip = "How long titles wait after a teleport, so they don't play under its loading screen. With loading screens turned off, 0 shows them at once",
        on_change = db.set_teleport_delay_ticks
    })
    settings_controls.add_preview_button(page)
end

---@param page table
-- The sounds as a list of radio buttons, which the tab scrolls, rather than a
-- dropdown, since there are a lot of them. Play is above the list, so it
-- stays in reach.
local function add_sound_page(page)
    settings_controls.add_sound_toggle(page)
    settings_controls.add_toggle(
        page, "Stop the sound with the title",
        "Cuts the sound off when the title is gone. A playing sound can't be faded, so it's a hard stop. Off: sounds always play to the end",
        db.get_stop_sound_with_title(), db.set_stop_sound_with_title
    )
    page:AddSimpleButton("Play", function ()
        title_sounds.play()
    end)
    page:AddTitle("Sound")
    local items = {}
    for _, sound in ipairs(title_sounds.all) do
        table.insert(items, { text = sound.label, value = sound.id })
    end
    page:AddRadioButton(items, {
        selectedValue = db.get_sound(),
        onChange = function (_, sound)
            if sound then
                db.set_sound(sound)
                -- So the sound can be heard while picking one.
                title_sounds.play()
            end
        end
    })
end

-- What happens when the player dies: the YOU DIED screen and the death jingle.
---@param page table
local function add_death_page(page)
    settings_controls.add_toggle(
        page, "Show YOU DIED when you die",
        "Darkens the screen and shows YOU DIED in red when your lifepoints hit 0 and stay there, like in Dark Souls",
        db.get_death_screen_on(), db.set_death_screen_on
    )
    settings_controls.add_toggle(
        page, "Insult me", "Shows a random insult under YOU DIED", db.get_death_insults_on(), db.set_death_insults_on
    )
    settings_controls.add_toggle(
        page, "Play the death jingle on death",
        "Plays the death jingle when you die, always to its end. The game plays its own death jingle only with music turned on; with music on you'll hear both, so you may want this off",
        db.get_death_jingle_on(), db.set_death_jingle_on
    )
    page:AddSimpleButton("Preview", function ()
        death_screen.preview()
    end)
    settings_controls.add_font_choices(page, {
        get_font = db.get_death_font,
        set_font = db.set_death_font,
        get_size = db.get_death_font_size,
        set_size = db.set_death_font_size
    })
    settings_controls.add_fade_sliders(page, "YOU DIED", {
        get = db.get_death_timing,
        set_fade_in = db.set_death_fade_in,
        set_stay = db.set_death_stay,
        set_fade_out = db.set_death_fade_out
    })
end

-- The kinds of area that can be turned off as a whole, as on the Areas tab.
local area_kinds = {
    { kind = "kingdoms", text = "Kingdoms", tooltip = "Titles when you cross into a kingdom" },
    { kind = "places", text = "Places", tooltip = "Titles for towns, islands, dungeons and other places" },
    { kind = "bosses", text = "Boss fights", tooltip = "Titles for boss fights, some only once the fight starts" },
    { kind = "heists", text = "Heists", tooltip = "Titles for heists" }
}

-- The boss fights and the heists, for their checkboxes, keyed by instance id.
-- A boss whose name another boss has too, like Nex, also gets its subtitle.
---@return { name: string, key: string } [] bosses
---@return { name: string, key: string } [] heists
local function instance_lists()
    local name_counts = {}
    for _, instance in pairs(world_areas.instances) do
        name_counts[instance.name] = (name_counts[instance.name] or 0) + 1
    end
    local bosses, heists = {}, {}
    for instance_id, instance in pairs(world_areas.instances) do
        local name = instance.name
        if name_counts[name] > 1 and instance.subtitle then
            name = name .. ", " .. instance.subtitle
        end
        table.insert(instance.heist and heists or bosses, { name = name, key = tostring(instance_id) })
    end
    return bosses, heists
end

-- The kingdoms, places, boss fights and heists are lists that can be opened
-- and closed, so the tab isn't one very long page.
---@param page table
local function add_areas_page(page)
    page:AddTitle("Show titles for")
    local items = {}
    for _, area_kind in ipairs(area_kinds) do
        table.insert(items, {
            text = area_kind.text,
            value = area_kind.kind,
            selected = db.get_show_kind(area_kind.kind),
            tooltip = area_kind.tooltip
        })
    end
    page:AddCheckboxButton(items, {
        width = settings_controls.checkbox_width(items),
        onChange = function (_, _, kind, selected)
            db.set_show_kind(kind, selected)
        end
    })

    settings_controls.add_slider(page, {
        label = function (minutes) return string.format("Repeat titles after: %d min", minutes) end,
        min = 0,
        max = 5,
        step = 1,
        value = db.get_repeat_minutes(),
        tooltip = "How long before an area's title shows again when you walk back in. 0 shows it every time. Arriving by teleport always shows it",
        on_change = db.set_repeat_minutes
    })

    local function is_shown(name)
        return not db.is_area_hidden(name)
    end
    local function set_shown(names, shown)
        for _, name in ipairs(names) do
            db.set_area_hidden(name, not shown)
        end
    end
    local bosses, heists = instance_lists()
    local function is_instance_shown(key)
        return not db.is_instance_hidden(tonumber(key))
    end
    local function set_instances_shown(keys, shown)
        for _, key in ipairs(keys) do
            db.set_instance_hidden(tonumber(key), not shown)
        end
    end

    local function add_list(heading, areas, is_checked, set_checked)
        area_checkboxes.add(page, heading, areas, is_checked, set_checked, {
            expanded = open_lists[heading] == true,
            on_toggle = function (expanded)
                open_lists[heading] = expanded
            end
        })
    end
    add_list("Kingdoms", world_areas.kingdoms, is_shown, set_shown)
    add_list("Places", world_areas.places, is_shown, set_shown)
    add_list("Boss fights", bosses, is_instance_shown, set_instances_shown)
    add_list("Heists", heists, is_instance_shown, set_instances_shown)
end

-- prettyui only re-measures the window's own scroll area when the window is
-- resized, not the tabs', so their scrollbars would keep the old size. There
-- is no resize callback, so the window's SetSize (which resizing calls) is
-- wrapped. Selecting the open tab again makes prettyui re-measure every tab.
local function refresh_tabs_on_resize()
    local set_size = window.SetSize
    window.SetSize = function (self, width, height)
        set_size(self, width, height)
        if tabs then
            tabs:SetActive(tabs:GetActiveIndex(), false)
        end
    end
end

-- Saves where the window is and how big, so it opens like that next time.
-- prettyui has no callback for resizing, and versions before 1.3.0 don't
-- call onPositionChange either, so this is done when the window closes.
---@param closing table The prettyui window
local function save_bounds(closing)
    db.set_settings_window_position(closing.root.x, closing.root.y)
    db.set_settings_window_size(closing.root.width, closing.root.height)
end

-- Opens the window, or brings back a fresh one if it's already open, so it
-- shows settings changed on the plugin's page meanwhile. It opens where it was
-- and at the size it had when it was last closed.
function settings_window.open()
    settings_window.close()
    local saved_x, saved_y = db.get_settings_window_position()
    local width, height = db.get_settings_window_size()
    window = prettyui.Window.new(game_area(), {
        categoryID = "auto",
        title = "Area Names settings",
        x = saved_x,
        y = saved_y,
        width = width,
        height = height,
        resizable = true,
        minWidth = 240,
        minHeight = 200,
        -- The tabs scroll instead.
        scrollable = false,
        destroyOnClose = true,
        onClose = function (closing)
            save_bounds(closing)
            window = nil
            tabs = nil
        end,
        onPositionChange = function (_, x, y)
            db.set_settings_window_position(x, y)
        end
    })
    refresh_tabs_on_resize()
    -- Escape closes the window, like the game's own interfaces. The game
    -- still gets the key too. Left subscribed when the window closes this way
    -- (it does nothing without a window) rather than unsubscribing from
    -- inside the key's own event.
    Event.KeyDown.Subscribe(key_subscription_name, function (event)
        if window and not event.isRepeat and event.gameKey == GameKey.ESCAPE then
            window:Close()
        end
    end)
    -- prettyui tabs keep a fixed height, so they're made to fill the window,
    -- and each tab scrolls on its own.
    tabs = window:AddTabs({ "Text", "Sound", "Areas", "Death" }, {
        activeIndex = open_tab,
        y = 0,
        height = 0,
        heightAnchor = 1.0,
        onChange = function (_, index)
            open_tab = index
        end
    })
    add_text_page(tabs:GetPage(1))
    add_sound_page(tabs:GetPage(2))
    add_areas_page(tabs:GetPage(3))
    add_death_page(tabs:GetPage(4))
end

function settings_window.close()
    Event.KeyDown.Unsubscribe(key_subscription_name)
    if window then
        save_bounds(window)
        window:Destroy()
        window = nil
        tabs = nil
    end
end

return settings_window
