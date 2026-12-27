-- SpellMuter: Settings (Esc > Options > AddOns > SpellMuter)
-- Built on Blizzard's vertical settings layout so every option shows up in the Options search box.
-- Rows are created lazily by Blizzard (only when viewed). Rules for this page: the AddOns folder's AGENTS.md.

local _, ns = ...

---------------------------------------------------------------------------
-- Text row (credit)
---------------------------------------------------------------------------

SpellMuterTextRowMixin = {}
function SpellMuterTextRowMixin:Init(initializer)
    self.Text:SetText(initializer.data and initializer.data.text or "")
end

---------------------------------------------------------------------------
-- Category
---------------------------------------------------------------------------

StaticPopupDialogs["SPELLMUTER_UNMUTE_EVERYTHING"] = {
    text = "Unmute every spell muted by SpellMuter? All their sounds play again.",
    button1 = YES,
    button2 = NO,
    OnAccept = function() ns.Muter.UnmuteEverything() end,
    timeout = 0,
    whileDead = true,
    hideOnEscape = true,
}

local category

local function BuildSettings()
    if not (Settings and Settings.RegisterVerticalLayoutCategory and Settings.RegisterProxySetting) then
        return
    end
    local layout
    category, layout = Settings.RegisterVerticalLayoutCategory("SpellMuter")

    local function Proxy(key, varType, label, onSet)
        return Settings.RegisterProxySetting(category, "SpellMuter_" .. key, varType, label, ns.DEFAULTS[key],
            function() return ns.db[key] end,
            function(value)
                ns.db[key] = value
                if onSet then onSet(value) end
            end)
    end

    -- Muting ----------------------------------------------------------------
    layout:AddInitializer(CreateSettingsListSectionHeaderInitializer("Muting spells"))

    layout:AddInitializer(CreateSettingsButtonInitializer("Spell sounds", "Open SpellMuter",
        function() if ns.ShowWindow then ns.ShowWindow() end end,
        "Browse the spells of every class or search every spell in the game (items, mounts, creatures, ...), "
        .. "listen to their sounds, and tick the ones to mute: a whole spell, or only its casting loop, cast, "
        .. "impact, ... Also: left-click the minimap button or type /smute.", true))

    Settings.CreateCheckbox(category,
        Proxy("showMinimap", Settings.VarType.Boolean, "Show minimap button", ns.UpdateMinimapButton),
        "Left-click the minimap button to open SpellMuter, right-click for these settings, drag to move it. "
        .. "SpellMuter is also in the addons menu next to the minimap.")

    layout:AddInitializer(CreateSettingsButtonInitializer("Unmute every spell", "Unmute all",
        function() StaticPopup_Show("SPELLMUTER_UNMUTE_EVERYTHING") end,
        "Make every spell sound play again. Also: /smute unmuteall.", true))

    -- Updates --------------------------------------------------------------
    layout:AddInitializer(CreateSettingsListSectionHeaderInitializer("Updates"))

    Settings.CreateCheckbox(category,
        Proxy("showWhatsNew", Settings.VarType.Boolean, "Show what's new after an update"),
        "Open the What's new window once after SpellMuter is updated.\n\nWhen off, you get a single chat "
        .. "line instead, and /smute changelog opens the window.")

    layout:AddInitializer(CreateSettingsButtonInitializer("What's new / changelog", "Open changelog",
        function() if ns.ShowChangelog then ns.ShowChangelog() end end,
        "Show the changes of the latest version and of every earlier version. Also: /smute changelog, "
        .. "or Shift-click the minimap button.", true))

    -- About -------------------------------------------------------------------
    layout:AddInitializer(CreateSettingsListSectionHeaderInitializer("About"))

    layout:AddInitializer(ns.CreateSupportButton("/smute kofi"))

    -- Credit ------------------------------------------------------------------
    layout:AddInitializer(Settings.CreateElementInitializer("SpellMuterTextRowTemplate",
        { text = "|cffff80c0<3|r " .. ns.CREDIT }))

    Settings.RegisterAddOnCategory(category)
end

function ns.OnLoaded()
    local ok, err = pcall(BuildSettings)
    if not ok then ns.Print("Settings panel unavailable: " .. tostring(err)) end
end

function ns.OpenSettings()
    if category and Settings.OpenToCategory then
        Settings.OpenToCategory(category:GetID())
    else
        ns.RunCommand("help")
    end
end
