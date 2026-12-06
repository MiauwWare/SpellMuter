-- SpellMuter: spell tooltips + the mute key
-- When the real GameTooltip shows a class spell (spellbook, action bars, talents, the SpellMuter
-- window, ...): adds a line saying whether its sounds are muted, and binds the mute key ONLY while that
-- tooltip is visible (override binding, out of combat). The rest of the time the key keeps its normal
-- function. Same pattern as BagPlanner's hover key.

local _, ns = ...
local D = ns.SpellData
local M = ns.Muter

local GameTooltip = GameTooltip
local InCombatLockdown = InCombatLockdown

local hoverEntry = nil

-- Insecure button the override binding clicks (not a secure action).
local toggleButton = CreateFrame("Button", "SpellMuterToggleButton", UIParent)
toggleButton:Hide()
local boundKey = nil

function ns.SyncBinding()
    if InCombatLockdown() then return end -- bindings are protected in combat
    local want = nil
    if hoverEntry and ns.db then
        local key = ns.db.keybind
        if key and key ~= "" then want = key end
    end
    if want == boundKey then return end
    ClearOverrideBindings(toggleButton)
    if want then SetOverrideBindingClick(toggleButton, true, want, toggleButton:GetName(), "LeftButton") end
    boundKey = want
end

-- Deferred one frame so the clear -> refill on every tooltip refresh does not churn bindings.
local syncQueued = false
local function RunQueuedSync()
    syncQueued = false
    ns.SyncBinding()
end
local function QueueSync()
    if syncQueued then return end
    syncQueued = true
    C_Timer.After(0, RunQueuedSync)
end

local function KeyText(key)
    return GetBindingText and GetBindingText(key) or key
end
ns.KeyText = KeyText

local function Decorate(tooltip, e)
    local db = ns.db
    local state = M.EntryState(e)
    if db.showTooltip then
        if state == "all" then
            tooltip:AddLine("|cffff6060Sounds muted|r |cff808080(SpellMuter)|r")
        elseif state == "some" then
            local n = 0
            for _, s in ipairs(e.sounds) do if M.IsKitChosen(e, s.kit) then n = n + 1 end end
            tooltip:AddLine(("|cffffa040%d of %d sounds muted|r |cff808080(SpellMuter)|r"):format(n, #e.sounds))
        end
    end
    local key = db.keybind
    if db.showHint and key and key ~= "" and not InCombatLockdown() then
        local action = state == "none" and "mute" or "unmute"
        tooltip:AddLine(("|cff808080Press %s to %s its sounds|r"):format(KeyText(key), action))
    end
end

local function OnSpellTooltip(tooltip, spellID)
    if not (ns.db and D.IsAvailable()) then return end
    local e = D.FindBySpell(spellID)
    if not e then return end
    if hoverEntry ~= e then
        hoverEntry = e
        QueueSync()
    end
    Decorate(tooltip, e)
end

local function ClearHover()
    if hoverEntry then
        hoverEntry = nil
        QueueSync()
    end
end

if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum.TooltipDataType then
    TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Spell, function(tooltip, data)
        if tooltip ~= GameTooltip or not data then return end
        OnSpellTooltip(tooltip, data.id)
    end)
else
    -- Legacy fallback: no tooltip data system.
    GameTooltip:HookScript("OnTooltipSetSpell", function(tooltip)
        local _, id = tooltip:GetSpell()
        OnSpellTooltip(tooltip, id)
    end)
end

GameTooltip:HookScript("OnTooltipCleared", ClearHover)
GameTooltip:HookScript("OnHide", ClearHover)

-- Number of other spells that lose a sound when this spell is muted completely.
function ns.SharedWith(e)
    local others = {}
    for _, s in ipairs(e.sounds) do
        for _, other in ipairs(D.KitUsers(s.kit)) do
            if other ~= e then others[other] = true end
        end
    end
    local n = 0
    for _ in pairs(others) do n = n + 1 end
    return n
end

function ns.ToggleHovered()
    local e = hoverEntry
    if not (e and GameTooltip:IsShown()) then return end
    local muted = M.ToggleEntry(e)
    local name = D.Name(e)
    if muted then
        local shared = ns.SharedWith(e)
        ns.Print(("%s: sounds muted.%s"):format(name, shared > 0
            and (" Some of its sounds are shared with %d other spell%s, which go quiet too (/smute to fine-tune)."):format(
                shared, shared == 1 and "" or "s") or ""))
    else
        ns.Print(("%s: sounds playing again."):format(name))
    end
    if GameTooltip.RefreshData then GameTooltip:RefreshData() end
end

toggleButton:SetScript("OnClick", ns.ToggleHovered)

ns.RegisterEvent("PLAYER_REGEN_DISABLED", function()
    -- Fires just before lockdown: drop the override so it can't get stuck.
    ClearOverrideBindings(toggleButton)
    boundKey = nil
end)
ns.RegisterEvent("PLAYER_REGEN_ENABLED", ns.SyncBinding)
