-- SpellMuter: Core
-- Saved data, the event bus, change notification and slash commands.
-- See AGENTS.md for the design rules.

local ADDON, ns = ...

local SM = {}
ns.SM = SM
_G.SpellMuter = SM -- public handle (debugging / other addons)

ns.CREDIT = "Made with love by Miauwware"

ns.DEFAULTS = {
    showMinimap = true,
    minimapAngle = 200,
    window = {},            -- browse window: point, relPoint, x, y, width, height, class
    showWhatsNew = true,    -- open the What's new window once after an update (off: a chat line)
    changelogWindow = {},
    -- Mutes, keyed by the spell entry's key (its lowest spell ID, see SpellData.lua):
    --   true                    the whole spell (every sound it has, now and after data updates)
    --   { [soundKitID] = true } only those sounds
    muted = {},
    -- Files muted at the last change, so login can mute them without parsing the spell data:
    --   { data = "<flavor> <build>", files = { fileID, ... } }   (Muter.lua)
    cache = {},
    -- searchDefs (no default): copies of the muted non-class spells' definitions, so they need no search
    --   data (SearchData.lua): { data = "<build>", lines = { [key] = "..." }, kits = { [kit] = "..." } }
    -- lastSeenVersion (no default): the addon version the player last logged in with
    -- whatsNewTurnedOn (no default): showWhatsNew was turned on once, for everyone
}

---------------------------------------------------------------------------
-- Utilities
---------------------------------------------------------------------------

function ns.Print(msg)
    DEFAULT_CHAT_FRAME:AddMessage("|cff33ff99SpellMuter|r: " .. tostring(msg))
end

local function ApplyDefaults(target, defaults)
    for k, v in pairs(defaults) do
        if target[k] == nil then
            target[k] = type(v) == "table" and CopyTable(v) or v
        end
    end
    return target
end

---------------------------------------------------------------------------
-- Change notification (window, tooltips, minimap)
---------------------------------------------------------------------------

-- Coalesced: any number of mute changes in one frame ("Mute all" on a class) cause ONE refresh on
-- the next frame.
local listeners = {}
local changeQueued = false
local function FlushChanged()
    changeQueued = false
    for i = 1, #listeners do listeners[i]() end
end
function ns.OnMutesChanged(fn) listeners[#listeners + 1] = fn end
function ns.FireMutesChanged()
    if changeQueued then return end
    changeQueued = true
    C_Timer.After(0, FlushChanged)
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------

local events = CreateFrame("Frame")
local handlers = {}

function ns.RegisterEvent(event, fn)
    local list = handlers[event]
    if not list then
        list = {}
        handlers[event] = list
        events:RegisterEvent(event)
    end
    list[#list + 1] = fn
end

function ns.UnregisterEvent(event, fn)
    local list = handlers[event]
    if not list then return end
    for i = #list, 1, -1 do
        if list[i] == fn then table.remove(list, i) end
    end
    if #list == 0 then
        handlers[event] = nil
        events:UnregisterEvent(event)
    end
end

events:SetScript("OnEvent", function(_, event, ...)
    local list = handlers[event]
    if not list then return end
    for i = #list, 1, -1 do -- backwards: a handler may unregister itself
        if list[i] then list[i](event, ...) end
    end
end)

ns.RegisterEvent("ADDON_LOADED", function(_, name)
    if name ~= ADDON then return end
    events:UnregisterEvent("ADDON_LOADED")
    handlers.ADDON_LOADED = nil
    ns.isNewInstall = SpellMuterDB == nil -- no "what's new" on a first install
    SpellMuterDB = ApplyDefaults(SpellMuterDB or {}, ns.DEFAULTS)
    -- showWhatsNew was off by default at first, and that "off" is saved for everyone who has the addon.
    -- Turn it on once; a player who turns it off after this keeps it off.
    if not SpellMuterDB.whatsNewTurnedOn then SpellMuterDB.whatsNewTurnedOn, SpellMuterDB.showWhatsNew = true, true end
    -- Removed before the first release: the hover mute key and its tooltip lines.
    SpellMuterDB.keybind, SpellMuterDB.showTooltip, SpellMuterDB.showHint = nil, nil, nil
    ns.db = SpellMuterDB
    ns.Muter.ApplyAtLoad() -- re-mute (the game forgets mutes when it closes)
    if ns.OnLoaded then ns.OnLoaded() end
end)

---------------------------------------------------------------------------
-- Slash commands
---------------------------------------------------------------------------

function ns.RunCommand(msg)
    local cmd, rest = strtrim(msg or ""):match("^(%S*)%s*(.-)$")
    cmd = strlower(cmd or "")
    if cmd == "" or cmd == "window" or cmd == "show" then
        if ns.ToggleWindow then ns.ToggleWindow() end
    elseif cmd == "settings" or cmd == "config" or cmd == "options" then
        if ns.OpenSettings then ns.OpenSettings() end
    elseif cmd == "changelog" or cmd == "whatsnew" or cmd == "news" or cmd == "changes" then
        if ns.ToggleChangelog then ns.ToggleChangelog() end
    elseif cmd == "kofi" or cmd == "ko-fi" then
        ns.ShowSupport()
    elseif cmd == "search" or cmd == "find" then
        if ns.ShowWindow then ns.ShowWindow(rest) end
    elseif cmd == "unmuteall" or cmd == "reset" then
        ns.Muter.UnmuteEverything()
        ns.Print("Every spell sound is playing again.")
    else
        ns.Print("Commands: /smute [window] | search <spell> | settings | changelog | unmuteall | kofi")
        ns.Print(("Running on WoW %s (interface %d)."):format(ns.Compat.flavor, ns.Compat.interface))
    end
end

SLASH_SPELLMUTER1 = "/spellmuter"
SLASH_SPELLMUTER2 = "/smute"
SlashCmdList.SPELLMUTER = ns.RunCommand
