-- SpellMuter: the browse window
--
--   [ Muted (3) ]  | [search............]                 Mage: 74 spells, 3 muted
--   [ Warrior   ]  | [+] [icon] Fireball   12 ranks                    [>] [x]
--   [ Mage    3 ]  |      Casting   2 variations                       [>] [x]
--   [ ...       ]  |      Impact    shared with 3 spells               [>] [ ]
--                  | [Mute all listed] [Unmute all listed]
--
-- Left: the Muted view and every class. Right: that class's spells (or search results), each
-- expandable into its sounds. Checkbox = mute; [>] = preview.
-- Search: class spells match at once; every other spell (items, mounts, creatures, effects) is searched
-- in the search data (ns.SearchData, loaded on the first search), spread over frames, after a short
-- typing pause and from 3 letters on. Its results (best matches first) follow the class spells.
-- Closing the window drops everything built for it (rows' entries, search results, caches).
-- The list is virtual: one uniform row height, and only the rows on screen exist (a class can have
-- 150 spells, a search several hundred). Built on first open; listens to nothing while hidden.

local _, ns = ...
local Compat = ns.Compat
local D = ns.SpellData
local M = ns.Muter
local P = ns.Preview

local FRAME_NAME = "SpellMuterFrame"
local DEFAULT_W, DEFAULT_H = 660, 540
local MIN_W, MIN_H, MAX_W, MAX_H = 560, 470, 1100, 1000
local SIDEBAR_W = 168
local SIDE_BTN_H = 26
local ROW_H = 26
local FOOTER_H = 40
local ICON_SIZE = 20
local MUTED_VIEW = "muted"

local floor, ceil, max, min = math.floor, math.ceil, math.max, math.min

local frame
local view             -- class ID or MUTED_VIEW
local searchText = ""
local items = {}       -- shown rows: { e = entry } or { e = entry, s = sound }
local listed = {}      -- the entries listed (for the bulk buttons)
local expanded = {}    -- [entry.key] = true
local rows = {}        -- visible row frames
local sideButtons = {}
local Refresh, UpdateRows, QueueRefresh, StopSearch, RestartSearch
local S = ns.SearchData
local SEARCH_DELAY = 0.35 -- typing pause before the search over every spell starts
-- The search over every spell, for the current searchText:
local search = { state = nil, results = {}, truncated = false, matches = 0, err = nil, timer = nil }
-- state: nil (no search text) | "short" (too short for every spell) | "waiting" (typing) | "running"
--        | "done" | "error"

---------------------------------------------------------------------------
-- Helpers
---------------------------------------------------------------------------

local function ClassLabel(class)
    local name, file = Compat.GetClassInfo(class)
    if not name then return "?" end
    local r, g, b = Compat.GetClassColor(file)
    return ("|cff%02x%02x%02x%s|r"):format(r * 255, g * 255, b * 255, name), file
end

local function ByName(a, b)
    if not a.pet ~= not b.pet then return not a.pet end
    return D.SortName(a) < D.SortName(b)
end

local function ByClassThenName(a, b) -- spells outside the class data (no class) last
    local ca, cb = a.class or 999, b.class or 999
    if ca ~= cb then return ca < cb end
    return ByName(a, b)
end

local function Plural(n, word)
    return ("%d %s%s"):format(n, word, n == 1 and "" or "s")
end

local function PlaySoundSafe(kit)
    if PlaySound and SOUNDKIT and SOUNDKIT[kit] then PlaySound(SOUNDKIT[kit]) end
end

---------------------------------------------------------------------------
-- Building the list
---------------------------------------------------------------------------

local function Collect()
    wipe(items)
    wipe(listed)
    local query = searchText:lower()
    local source
    if query ~= "" then
        source = {}
        local asID = tonumber(query)
        for _, e in ipairs(D.AllEntries()) do
            local hit = D.SortName(e):find(query, 1, true)
            if not hit and asID then
                for _, id in ipairs(e.ids) do
                    if id == asID then hit = true break end
                end
            end
            if hit and Compat.GetClassInfo(e.class) then source[#source + 1] = e end
        end
        table.sort(source, ByClassThenName)
        for _, e in ipairs(search.results) do source[#source + 1] = e end -- sorted when complete
    elseif view == MUTED_VIEW then
        source = {}
        local missing
        for key in pairs(ns.db.muted) do
            local e = D.GetEntry(key)
            if e then source[#source + 1] = e else missing = true end
        end
        -- A muted spell without a saved copy (normally none): only the search data knows it.
        if missing and not S.IsLoaded() and S.Load() then
            wipe(source)
            for key in pairs(ns.db.muted) do source[#source + 1] = D.GetEntry(key) end
        end
        table.sort(source, ByClassThenName)
    else
        source = {}
        for _, e in ipairs(D.ClassEntries(view)) do source[#source + 1] = e end
        table.sort(source, ByName)
    end
    for _, e in ipairs(source) do
        listed[#listed + 1] = e
        items[#items + 1] = { e = e }
        if expanded[e.key] then
            for _, s in ipairs(e.sounds) do items[#items + 1] = { e = e, s = s } end
        end
    end
end

---------------------------------------------------------------------------
-- Rows
---------------------------------------------------------------------------

local function SharedText(e, s)
    local by = M.KitMutedBy(s.kit, e)
    if #by > 0 and not M.IsKitChosen(e, s.kit) then
        return ("|cff6fb6ffmuted through %s|r"):format(D.Name(by[1]))
    end
    local users = #D.KitUserKeys(s.kit) - 1
    if users > 0 then return ("|cffffa040shared with %s|r"):format(Plural(users, "spell")) end
    return ""
end

local function SetCheck(cb, state)
    cb:SetChecked(state ~= "none")
    local tex = cb:GetCheckedTexture()
    if tex then
        tex:SetDesaturated(state == "some" or state == "through")
        tex:SetAlpha((state == "some" or state == "through") and 0.6 or 1)
    end
end

local function FillRow(row, item)
    row.item = item
    local e, s = item.e, item.s
    row.Highlight:Hide()
    if s then
        -- A sound of the spell
        row.Expand:Hide()
        row.Icon:Hide()
        row.Stripe:SetColorTexture(0, 0, 0, 0.25)
        row.Stripe:Show()
        row.Name:SetPoint("LEFT", 52, 0)
        row.Name:SetFontObject("GameFontHighlight")
        row.Name:SetText(s.label)
        local nfiles = #D.KitFiles(s.kit)
        row.Sub:SetText((nfiles > 1 and ("|cff9a9a9a%s|r   "):format(Plural(nfiles, "variation")) or "") .. SharedText(e, s))
        local state = M.IsKitChosen(e, s.kit) and "all" or (M.IsKitSilenced(s.kit) and "through" or "none")
        SetCheck(row.Check, state)
        row.Play.playing = P.IsPlaying(s)
    else
        -- The spell
        row.Expand:Show()
        row.Expand:SetNormalTexture(expanded[e.key] and "Interface\\Buttons\\UI-MinusButton-Up" or "Interface\\Buttons\\UI-PlusButton-Up")
        row.Expand:SetPushedTexture(expanded[e.key] and "Interface\\Buttons\\UI-MinusButton-Down" or "Interface\\Buttons\\UI-PlusButton-Down")
        row.Icon:Show()
        row.Icon:SetTexture(D.Icon(e))
        row.Stripe:Hide()
        row.Name:SetPoint("LEFT", 52, 0)
        row.Name:SetFontObject("GameFontNormal")
        row.Name:SetText(D.Name(e))
        local bits = {}
        if e.search then
            bits[#bits + 1] = e.mount and "|cffa0d0ffMount|r" or e.item and "|cffa0d0ffItem|r" or "|cffa0a0a0Other|r"
            if #e.ids > 1 then bits[#bits + 1] = ("|cff9a9a9a%d versions|r"):format(#e.ids) end
        else
            if searchText ~= "" or view == MUTED_VIEW then bits[#bits + 1] = (ClassLabel(e.class)) end
            if e.pet then bits[#bits + 1] = "|cff9a9a9aPet|r" end
            if Compat.spellRanks and #e.ids > 1 then bits[#bits + 1] = ("|cff9a9a9a%d ranks|r"):format(#e.ids) end
        end
        bits[#bits + 1] = ("|cff707070%s|r"):format(Plural(#e.sounds, "sound"))
        row.Sub:SetText(table.concat(bits, "   "))
        SetCheck(row.Check, M.EntryState(e))
        row.Play.playing = P.IsPlaying(e)
    end
    row.Play.Icon:SetTexture(row.Play.playing and "Interface\\Buttons\\UI-GroupLoot-Pass-Up"
        or "Interface\\Buttons\\UI-SpellbookIcon-NextPage-Up")
    row:Show()
end

local function RowOnEnter(row)
    local item = row.item
    if not item then return end
    row.Highlight:Show()
    local e, s = item.e, item.s
    GameTooltip:SetOwner(row, "ANCHOR_NONE")
    GameTooltip:SetPoint("TOPLEFT", row, "TOPRIGHT", 8, 0)
    if s then
        GameTooltip:AddLine(("%s: %s"):format(D.Name(e), s.label))
        GameTooltip:AddLine(D.PHASE_HELP[s.phase] or D.PHASE_HELP[8], 1, 1, 1, true)
        local nfiles = #D.KitFiles(s.kit)
        if nfiles > 1 then
            GameTooltip:AddLine(("The game picks one of %d variations each time."):format(nfiles), 0.7, 0.7, 0.7, true)
        end
        local users = D.KitUserKeys(s.kit)
        if #users > 1 then
            GameTooltip:AddLine(" ")
            GameTooltip:AddLine(("Also used by %s (muting it silences them too):"):format(Plural(#users - 1, "other spell")), 1, 0.63, 0.25, true)
            local shown = 0
            for _, key in ipairs(users) do
                local other = key ~= e.key and D.GetEntry(key)
                if other then
                    shown = shown + 1
                    if shown > 10 then
                        GameTooltip:AddLine(("  ... and %d more"):format(#users - 1 - 10), 0.7, 0.7, 0.7)
                        break
                    end
                    GameTooltip:AddLine("  " .. D.Name(other) .. "  " .. (other.class and ClassLabel(other.class) or ""), 1, 1, 1)
                end
            end
        end
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine("|cffffd200Checkbox|r  mute this sound   |cffffd200[>]|r  listen", 0.8, 0.8, 0.8)
    else
        GameTooltip:SetSpellByID(e.key)
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine("|cffffd200Click|r  show its sounds   |cffffd200Shift-click|r  link in chat", 0.8, 0.8, 0.8)
        local shared = M.SharedWith(e)
        if shared > 0 then
            GameTooltip:AddLine(("Shares sounds with %s: muting the whole spell silences those sounds there too. Expand it to mute single sounds."):format(
                Plural(shared, "other spell")), 1, 0.63, 0.25, true)
        end
    end
    GameTooltip:Show()
end

local function RowOnLeave(row)
    row.Highlight:Hide()
    GameTooltip:Hide()
end

local function ToggleExpand(e)
    expanded[e.key] = not expanded[e.key] or nil
    PlaySoundSafe(expanded[e.key] and "IG_MAINMENU_OPTION_CHECKBOX_ON" or "IG_MAINMENU_OPTION_CHECKBOX_OFF")
    Refresh()
end

local function RowOnClick(row)
    local item = row.item
    if not item then return end
    if IsShiftKeyDown() then
        local link = C_Spell and C_Spell.GetSpellLink and C_Spell.GetSpellLink(item.e.key)
            or (GetSpellLink and GetSpellLink(item.e.key))
        if link and ChatEdit_InsertLink then ChatEdit_InsertLink(link) end
        return
    end
    if not item.s then ToggleExpand(item.e) end
end

local function CheckOnClick(cb)
    local item = cb:GetParent().item
    if not item then return end
    local e, s = item.e, item.s
    if s then
        M.SetKitMuted(e, s.kit, not M.IsKitChosen(e, s.kit))
    else
        M.SetEntryMuted(e, M.EntryState(e) == "none")
    end
    PlaySoundSafe(cb:GetChecked() and "IG_MAINMENU_OPTION_CHECKBOX_ON" or "IG_MAINMENU_OPTION_CHECKBOX_OFF")
    -- The refresh comes from OnMutesChanged; show the click's result right away.
    FillRow(cb:GetParent(), item)
end

local function CheckOnEnter(cb)
    local row = cb:GetParent()
    row.Highlight:Show()
    local item = row.item
    if not item then return end
    GameTooltip:SetOwner(cb, "ANCHOR_RIGHT")
    if item.s then
        GameTooltip:AddLine(M.IsKitChosen(item.e, item.s.kit) and "Unmute this sound" or "Mute this sound")
    else
        local state = M.EntryState(item.e)
        GameTooltip:AddLine(state == "none" and "Mute every sound of this spell" or "Unmute this spell")
        if state == "some" then GameTooltip:AddLine("Some of its sounds are muted.", 1, 1, 1) end
    end
    GameTooltip:Show()
end

local function PlayOnClick(button)
    local item = button:GetParent().item
    if not item then return end
    if item.s then P.ToggleSound(item.s) else P.ToggleEntry(item.e) end
end

local function PlayOnEnter(button)
    button:GetParent().Highlight:Show()
    GameTooltip:SetOwner(button, "ANCHOR_RIGHT")
    GameTooltip:AddLine(button.playing and "Stop" or (button:GetParent().item.s and "Listen to this sound" or "Listen to its sounds, one by one"))
    GameTooltip:Show()
end

local function ChildOnLeave(child)
    child:GetParent().Highlight:Hide()
    GameTooltip:Hide()
end

local function CreateRow(i)
    local row = CreateFrame("Button", nil, frame.Content)
    row:SetHeight(ROW_H)
    row:RegisterForClicks("LeftButtonUp")
    row:SetScript("OnEnter", RowOnEnter)
    row:SetScript("OnLeave", RowOnLeave)
    row:SetScript("OnClick", RowOnClick)

    row.Stripe = row:CreateTexture(nil, "BACKGROUND")
    row.Stripe:SetAllPoints()
    row.Highlight = row:CreateTexture(nil, "BORDER")
    row.Highlight:SetAllPoints()
    row.Highlight:SetColorTexture(1, 1, 1, 0.07)
    row.Highlight:Hide()

    row.Expand = CreateFrame("Button", nil, row)
    row.Expand:SetSize(14, 14)
    row.Expand:SetPoint("LEFT", 6, 0)
    row.Expand:SetHighlightTexture("Interface\\Buttons\\UI-PlusButton-Hilight", "ADD")
    row.Expand:SetScript("OnClick", function(b) if b:GetParent().item then ToggleExpand(b:GetParent().item.e) end end)

    row.Icon = row:CreateTexture(nil, "ARTWORK")
    row.Icon:SetSize(ICON_SIZE, ICON_SIZE)
    row.Icon:SetPoint("LEFT", 26, 0)
    row.Icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)

    row.Check = CreateFrame("CheckButton", nil, row, "UICheckButtonTemplate")
    row.Check:SetSize(24, 24)
    row.Check:SetPoint("RIGHT", -4, 0)
    row.Check:SetScript("OnClick", CheckOnClick)
    row.Check:SetScript("OnEnter", CheckOnEnter)
    row.Check:SetScript("OnLeave", ChildOnLeave)

    row.Play = CreateFrame("Button", nil, row)
    row.Play:SetSize(20, 20)
    row.Play:SetPoint("RIGHT", row.Check, "LEFT", -6, 0)
    row.Play.Icon = row.Play:CreateTexture(nil, "ARTWORK")
    row.Play.Icon:SetAllPoints()
    row.Play:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
    row.Play:SetScript("OnClick", PlayOnClick)
    row.Play:SetScript("OnEnter", PlayOnEnter)
    row.Play:SetScript("OnLeave", ChildOnLeave)

    row.Name = row:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    row.Name:SetJustifyH("LEFT")
    row.Name:SetWordWrap(false)
    row.Sub = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.Sub:SetPoint("LEFT", row.Name, "RIGHT", 10, 0)
    row.Sub:SetPoint("RIGHT", row.Play, "LEFT", -8, 0)
    row.Sub:SetJustifyH("LEFT")
    row.Sub:SetWordWrap(false)

    rows[i] = row
    return row
end

function UpdateRows()
    if not frame then return end
    local scroll = frame.Scroll
    local first = floor(scroll:GetVerticalScroll() / ROW_H)
    local visible = ceil(scroll:GetHeight() / ROW_H) + 1
    local width = frame.Content:GetWidth()
    for j = 1, max(visible, #rows) do
        local idx = first + j
        local item = j <= visible and items[idx]
        local row = rows[j]
        if item then
            row = row or CreateRow(j)
            row:SetPoint("TOPLEFT", frame.Content, "TOPLEFT", 0, -(idx - 1) * ROW_H)
            row:SetWidth(width)
            FillRow(row, item)
            local nameW = row.Name.GetUnboundedStringWidth and row.Name:GetUnboundedStringWidth() or row.Name:GetStringWidth()
            row.Name:SetWidth(min(nameW + 2, max(60, width * 0.45)))
        elseif row then
            row:Hide()
            row.item = nil
        end
    end
    -- The tooltip may belong to a row whose content just changed.
    local owner = GameTooltip:IsShown() and GameTooltip:GetOwner()
    if owner and owner.item ~= nil and owner:GetParent() == frame.Content and owner:IsMouseOver() then
        RowOnEnter(owner)
    end
end

---------------------------------------------------------------------------
-- Sidebar
---------------------------------------------------------------------------

local function SideOnClick(button)
    view = button.view
    ns.db.window.view = view
    if searchText ~= "" then frame.Search:SetText("") end -- also refreshes
    frame.Scroll:SetVerticalScroll(0)
    PlaySoundSafe("IG_CHARACTER_INFO_TAB")
    Refresh()
end

local function CreateSideButton(i, viewKey)
    local b = CreateFrame("Button", nil, frame)
    b:SetSize(SIDEBAR_W - 8, SIDE_BTN_H)
    b:SetPoint("TOPLEFT", frame.insetSide + 6, -(frame.insetTop + 8 + (i - 1) * (SIDE_BTN_H + 2) + (i > 1 and 8 or 0)))
    b.view = viewKey
    b.Selected = b:CreateTexture(nil, "BACKGROUND")
    b.Selected:SetAllPoints()
    b.Selected:SetColorTexture(1, 0.82, 0, 0.12)
    b.Accent = b:CreateTexture(nil, "ARTWORK")
    b.Accent:SetPoint("TOPLEFT")
    b.Accent:SetPoint("BOTTOMLEFT")
    b.Accent:SetWidth(3)
    b.Accent:SetColorTexture(1, 0.82, 0, 0.9)
    local hover = b:CreateTexture(nil, "HIGHLIGHT")
    hover:SetAllPoints()
    hover:SetColorTexture(1, 1, 1, 0.06)
    b.Icon = b:CreateTexture(nil, "ARTWORK")
    b.Icon:SetSize(18, 18)
    b.Icon:SetPoint("LEFT", 8, 0)
    b.Label = b:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    b.Label:SetPoint("LEFT", b.Icon, "RIGHT", 6, 0)
    b.Count = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    b.Count:SetPoint("RIGHT", -8, 0)
    b:SetScript("OnClick", SideOnClick)
    sideButtons[#sideButtons + 1] = b
    return b
end

local function BuildSidebar()
    local mutedBtn = CreateSideButton(1, MUTED_VIEW)
    mutedBtn.Icon:SetTexture("Interface\\AddOns\\SpellMuter\\media\\logo")
    mutedBtn.Label:SetText("Muted")
    for i, class in ipairs(D.Classes()) do
        local b = CreateSideButton(i + 1, class)
        local label, file = ClassLabel(class)
        b.Label:SetText(label)
        Compat.SetClassIcon(b.Icon, file)
    end
end

local function UpdateSidebar()
    local perClass, total = {}, M.MutedCount()
    for key in pairs(ns.db.muted) do
        local e = D.IsClassKey(key) and D.GetEntry(key)
        if e then perClass[e.class] = (perClass[e.class] or 0) + 1 end
    end
    for _, b in ipairs(sideButtons) do
        local selected = searchText == "" and b.view == view
        b.Selected:SetShown(selected)
        b.Accent:SetShown(selected)
        local n = b.view == MUTED_VIEW and total or perClass[b.view] or 0
        b.Count:SetText(n > 0 and n or "")
        if b.view == MUTED_VIEW then b.Count:SetTextColor(1, 0.4, 0.4) else b.Count:SetTextColor(0.75, 0.75, 0.75) end
    end
end

---------------------------------------------------------------------------
-- Refresh
---------------------------------------------------------------------------

function Refresh()
    if not (frame and frame:IsShown()) then return end
    Collect()
    UpdateSidebar()
    frame.Content:SetHeight(max(1, #items * ROW_H))
    local mutedHere, fullyMuted = 0, 0
    for _, e in ipairs(listed) do
        local state = M.EntryState(e)
        if state ~= "none" then mutedHere = mutedHere + 1 end
        if state == "all" then fullyMuted = fullyMuted + 1 end
    end
    local title
    if searchText ~= "" then
        if search.state == "waiting" or search.state == "running" then
            title = ("Searching every spell... %s"):format(Plural(#listed, "result"))
        else
            title = ("%s for \"%s\""):format(Plural(#listed, "result"), searchText)
        end
    elseif view == MUTED_VIEW then
        title = ("%s muted"):format(Plural(#listed, "spell"))
    else
        title = ("%s: %s, %d muted"):format((ClassLabel(view)), Plural(#listed, "spell"), mutedHere)
    end
    frame.Summary:SetText(title)

    local empty
    if searchText ~= "" and search.state == "error" then
        empty = search.err -- class results (if any) are listed; the message goes on top of nothing
        if #listed > 0 then empty = nil; frame.Summary:SetText(title .. "  |cffff6060(class spells only)|r") end
    end
    if #listed == 0 and not empty then
        if searchText ~= "" then
            if search.state == "short" then
                empty = ("No class spell matches \"%s\". Type at least %d letters to search every spell."):format(searchText, S.MIN_QUERY)
            elseif search.state == "waiting" or search.state == "running" then
                empty = "Searching every spell..."
            else
                empty = ("No spell with sounds matches \"%s\"."):format(searchText)
            end
        elseif view == MUTED_VIEW then
            empty = "Nothing is muted yet.\n\nPick a class on the left and tick the spells to silence, or search for a spell above."
        else
            empty = "No spells with sounds found for this class."
        end
    end
    frame.Empty:SetText(empty or "")
    frame.Empty:SetShown(empty ~= nil)
    -- Footer tip, or a note when the search over every spell stopped at its result limit.
    if searchText ~= "" and search.state == "done" and search.truncated then
        frame.Tip:SetText(("|cffffd200Best %d of %s other spells listed: type more of the name.|r"):format(
            S.MAX_RESULTS, BreakUpLargeNumbers and BreakUpLargeNumbers(search.matches) or search.matches))
    elseif search.state == "short" then
        frame.Tip:SetText(("Type at least %d letters to search every spell, not only class spells"):format(S.MIN_QUERY))
    else
        frame.Tip:SetText("Muting a sound silences it for every player")
    end
    frame.MuteAll:SetEnabled(fullyMuted < #listed)
    frame.UnmuteAll:SetEnabled(mutedHere > 0)
    UpdateRows()
end

local refreshQueued = false
function QueueRefresh()
    if refreshQueued then return end
    refreshQueued = true
    C_Timer.After(0, function()
        refreshQueued = false
        Refresh()
    end)
end

ns.OnMutesChanged(function()
    if frame and frame:IsShown() then QueueRefresh() end
end)
P.OnChange(function()
    if frame and frame:IsShown() then UpdateRows() end
end)

---------------------------------------------------------------------------
-- Search over every spell
---------------------------------------------------------------------------

function StopSearch()
    S.Cancel()
    if search.timer then search.timer:Cancel() search.timer = nil end
    if search.state == "waiting" or search.state == "running" then search.state = nil end
end

local function StartSearch(text)
    search.timer = nil
    if text ~= searchText then return end
    search.state = "running"
    local ok, err = S.Search(text,
        function(results)
            search.results = results
            QueueRefresh()
        end,
        function(results, truncated, matches) -- best matches first, by name within each
            search.results, search.truncated, search.matches, search.state = results, truncated, matches, "done"
            QueueRefresh()
        end)
    if not ok then search.state, search.err = "error", err end
    QueueRefresh()
end

-- The search text changed: class results show at once, the rest after a short typing pause.
function RestartSearch()
    StopSearch()
    search.results, search.truncated, search.matches, search.err = {}, false, 0, nil
    if searchText == "" then
        search.state = nil
        return
    end
    if not S.CanSearch(searchText) then
        search.state = "short"
        return
    end
    search.state = "waiting"
    local text = searchText
    search.timer = C_Timer.NewTimer(SEARCH_DELAY, function() StartSearch(text) end)
end

---------------------------------------------------------------------------
-- Bulk buttons
---------------------------------------------------------------------------

StaticPopupDialogs["SPELLMUTER_BULK"] = {
    text = "%s",
    button1 = YES,
    button2 = NO,
    OnAccept = function(_, data)
        if data then M.SetMany(data.list, data.mute) end
    end,
    timeout = 0,
    whileDead = true,
    hideOnEscape = true,
}

local function Bulk(mute)
    local list = {}
    for _, e in ipairs(listed) do
        local state = M.EntryState(e)
        if (mute and state ~= "all") or (not mute and state ~= "none") then list[#list + 1] = e end
    end
    if #list == 0 then return end
    local text = mute
        and ("Mute every sound of the %s listed?\n\nSounds they share with other spells go quiet there too."):format(Plural(#list, "spell"))
        or ("Unmute the %s listed?"):format(Plural(#list, "spell"))
    StaticPopup_Show("SPELLMUTER_BULK", text, nil, { list = list, mute = mute })
end

---------------------------------------------------------------------------
-- Window
---------------------------------------------------------------------------

local function SavePosition()
    local saved = ns.db.window
    local point, _, relPoint, x, y = frame:GetPoint(1)
    saved.point, saved.relPoint, saved.x, saved.y = point, relPoint, x, y
    saved.width = floor(frame:GetWidth() + 0.5)
    saved.height = floor(frame:GetHeight() + 0.5)
end

local function RestorePosition()
    local saved = ns.db.window
    frame:ClearAllPoints()
    if saved.point then
        frame:SetPoint(saved.point, UIParent, saved.relPoint or saved.point, saved.x or 0, saved.y or 0)
    else
        frame:SetPoint("CENTER", UIParent, "CENTER", 0, 30)
    end
    frame:SetSize(max(MIN_W, min(MAX_W, saved.width or DEFAULT_W)), max(MIN_H, min(MAX_H, saved.height or DEFAULT_H)))
end

local function CreateWindow()
    frame = Compat.CreatePanelFrame(FRAME_NAME, "SpellMuter")
    frame:Hide()
    frame:SetFrameStrata("MEDIUM")
    frame:SetToplevel(true)
    frame:SetClampedToScreen(true)
    frame:EnableMouse(true)
    frame:SetMovable(true)
    frame:SetResizable(true)
    Compat.SetResizeBounds(frame, MIN_W, MIN_H, MAX_W, MAX_H)
    frame:RegisterForDrag("LeftButton")
    frame:SetScript("OnDragStart", frame.StartMoving)
    frame:SetScript("OnDragStop", function(f)
        f:StopMovingOrSizing()
        SavePosition()
    end)
    local top = frame.insetTop + 8

    -- Sidebar background + divider
    local sideBg = frame:CreateTexture(nil, "BACKGROUND", nil, 2)
    sideBg:SetPoint("TOPLEFT", frame.insetSide + 2, -frame.insetTop)
    sideBg:SetPoint("BOTTOMRIGHT", frame, "BOTTOMLEFT", SIDEBAR_W + 4, frame.insetBottom)
    sideBg:SetColorTexture(0, 0, 0, 0.25)
    local divider = frame:CreateTexture(nil, "ARTWORK")
    divider:SetColorTexture(1, 1, 1, 0.08)
    divider:SetWidth(1)
    divider:SetPoint("TOPLEFT", SIDEBAR_W + 4, -frame.insetTop)
    divider:SetPoint("BOTTOMLEFT", SIDEBAR_W + 4, frame.insetBottom)

    local left = SIDEBAR_W + 16

    -- Search
    local box = CreateFrame("EditBox", nil, frame, "SearchBoxTemplate")
    box:SetSize(220, 20)
    box:SetPoint("TOPLEFT", left + 6, -top)
    box:SetAutoFocus(false)
    if box.Instructions then box.Instructions:SetText("Search every spell") end
    box:HookScript("OnTextChanged", function(b)
        local text = strtrim(b:GetText() or "")
        if text ~= searchText then
            searchText = text
            frame.Scroll:SetVerticalScroll(0)
            RestartSearch()
            Refresh()
        end
    end)
    frame.Search = box

    frame.Summary = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    frame.Summary:SetPoint("LEFT", box, "RIGHT", 14, 0)
    frame.Summary:SetPoint("RIGHT", frame, "RIGHT", -16, 0)
    frame.Summary:SetJustifyH("RIGHT")
    frame.Summary:SetWordWrap(false)

    -- List
    local scroll = CreateFrame("ScrollFrame", nil, frame, "UIPanelScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", left, -(top + 28))
    scroll:SetPoint("BOTTOMRIGHT", -30, FOOTER_H + 6)
    local content = CreateFrame("Frame", nil, scroll)
    content:SetSize(1, 1)
    scroll:SetScrollChild(content)
    scroll:HookScript("OnVerticalScroll", function() UpdateRows() end)
    scroll:HookScript("OnSizeChanged", function(s, w)
        content:SetWidth(max(1, w))
        UpdateRows()
    end)
    frame.Scroll, frame.Content = scroll, content

    frame.Empty = frame:CreateFontString(nil, "OVERLAY", "GameFontDisable")
    frame.Empty:SetPoint("TOPLEFT", scroll, "TOPLEFT", 12, -14)
    frame.Empty:SetPoint("RIGHT", scroll, "RIGHT", -12, 0)
    frame.Empty:SetJustifyH("LEFT")
    frame.Empty:SetJustifyV("TOP")

    -- Footer
    local band = frame:CreateTexture(nil, "BORDER")
    band:SetPoint("BOTTOMLEFT", SIDEBAR_W + 5, frame.insetBottom)
    band:SetPoint("TOPRIGHT", frame, "BOTTOMRIGHT", -frame.insetSide, FOOTER_H)
    band:SetColorTexture(0, 0, 0, 0.3)

    local muteAll = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    muteAll:SetSize(130, 22)
    muteAll:SetPoint("BOTTOMLEFT", left, 10)
    muteAll:SetText("Mute all listed")
    muteAll:SetScript("OnClick", function() Bulk(true) end)
    frame.MuteAll = muteAll
    local unmuteAll = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    unmuteAll:SetSize(130, 22)
    unmuteAll:SetPoint("LEFT", muteAll, "RIGHT", 6, 0)
    unmuteAll:SetText("Unmute all listed")
    unmuteAll:SetScript("OnClick", function() Bulk(false) end)
    frame.UnmuteAll = unmuteAll

    local tip = frame:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    tip:SetPoint("LEFT", unmuteAll, "RIGHT", 12, 0)
    tip:SetPoint("RIGHT", frame, "RIGHT", -28, 0)
    tip:SetJustifyH("RIGHT")
    tip:SetWordWrap(true)
    frame.Tip = tip

    -- Resize grip
    local grip = CreateFrame("Button", nil, frame)
    grip:SetSize(16, 16)
    grip:SetPoint("BOTTOMRIGHT", -5, 5)
    grip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
    grip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
    grip:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
    grip:SetScript("OnMouseDown", function() frame:StartSizing("BOTTOMRIGHT") end)
    grip:SetScript("OnMouseUp", function()
        frame:StopMovingOrSizing()
        SavePosition()
    end)

    BuildSidebar()

    frame:SetScript("OnShow", function()
        if searchText ~= "" and search.state == nil then RestartSearch() end -- stopped when hidden
        Refresh()
    end)
    frame:SetScript("OnHide", function()
        P.Stop()
        StopSearch()
        -- Let go of everything built for the window; reopening rebuilds what it shows.
        items, listed, search.results, search.state = {}, {}, {}, nil -- OnShow searches again
        for _, row in ipairs(rows) do
            row.item = nil
            row:Hide()
        end
        D.ReleaseCaches()
        if GameTooltip:GetOwner() and GameTooltip:GetOwner():GetParent() == content then GameTooltip:Hide() end
    end)

    tinsert(UISpecialFrames, FRAME_NAME) -- Escape closes it
    RestorePosition()
end

local function PickStartView()
    local saved = ns.db.window.view
    if saved == MUTED_VIEW then return MUTED_VIEW end
    for _, class in ipairs(D.Classes()) do
        if class == saved then return saved end
    end
    local playerClass = select(3, UnitClass("player"))
    for _, class in ipairs(D.Classes()) do
        if class == playerClass then return class end
    end
    return D.Classes()[1] or MUTED_VIEW
end

-- Opens the window (optionally searching for `query`).
function ns.ShowWindow(query)
    if not ns.db then return end
    if not D.IsAvailable() then
        ns.Print(("There is no spell data for this game version (WoW %s, interface %d)."):format(Compat.flavor, Compat.interface))
        return
    end
    if not frame then
        view = PickStartView()
        CreateWindow()
    end
    frame:Show()
    frame:Raise()
    if query and query ~= "" then frame.Search:SetText(query) end
end

function ns.ToggleWindow()
    if frame and frame:IsShown() then frame:Hide() else ns.ShowWindow() end
end
