-- SpellMuter: Compat
-- The ONLY place that knows which WoW client the addon runs on. Every difference between clients is
-- answered here; the other files ask ns.Compat and never test the client themselves.
--
-- Supported: WoW Forever (Classic rules on the modern client, ## Interface 16xxx) and Retail
-- (## Interface 12xxxx). Both share the modern APIs (C_Spell, TooltipDataProcessor, Settings).
-- Rule of thumb: detect by capability (does the API exist?), not by version.

local _, ns = ...

local Compat = {}
ns.Compat = Compat

local interface = select(4, GetBuildInfo()) or 0

Compat.interface = interface
Compat.isForever = interface >= 16000 and interface < 20000
Compat.isRetail = not Compat.isForever and WOW_PROJECT_ID == WOW_PROJECT_MAINLINE
-- Short client name: also the name of the spell data set to use (Data_<flavor>.lua).
Compat.flavor = Compat.isRetail and "Retail" or Compat.isForever and "Forever" or "Classic"
-- Spells come in ranks (Fireball rank 1..12) on Forever: the list shows "12 ranks".
Compat.spellRanks = Compat.isForever

---------------------------------------------------------------------------
-- Spells
---------------------------------------------------------------------------

local C_Spell = C_Spell
local LegacyGetSpellInfo = GetSpellInfo

-- name, iconFileID for a spell ID (nil if the client doesn't know the spell).
function Compat.GetSpellNameAndIcon(spellID)
    if C_Spell and C_Spell.GetSpellInfo then
        local info = C_Spell.GetSpellInfo(spellID)
        if info then return info.name, info.iconID end
        return nil
    end
    if LegacyGetSpellInfo then
        local name, _, icon = LegacyGetSpellInfo(spellID)
        return name, icon
    end
end

-- Just the name (fast path for searching many spells).
function Compat.GetSpellName(spellID)
    if C_Spell and C_Spell.GetSpellName then return C_Spell.GetSpellName(spellID) end
    return (Compat.GetSpellNameAndIcon(spellID))
end

---------------------------------------------------------------------------
-- Classes
---------------------------------------------------------------------------

-- localized name, classFile ("MAGE") for a class ID; nil if this client has no such class.
function Compat.GetClassInfo(classID)
    if not GetClassInfo then return nil end
    local name, file = GetClassInfo(classID)
    if not name or name == "" then return nil end
    return name, file
end

function Compat.GetClassColor(classFile)
    if C_ClassColor and C_ClassColor.GetClassColor then
        local color = C_ClassColor.GetClassColor(classFile)
        if color then return color.r, color.g, color.b end
    end
    local color = RAID_CLASS_COLORS and RAID_CLASS_COLORS[classFile]
    if color then return color.r, color.g, color.b end
    return 1, 0.82, 0
end

-- Puts the class icon on a texture: the modern atlas where it exists, else the classic icon sheet.
function Compat.SetClassIcon(texture, classFile)
    local atlas = "classicon-" .. classFile:lower()
    if C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(atlas) then
        texture:SetAtlas(atlas)
        return
    end
    local coords = CLASS_ICON_TCOORDS and CLASS_ICON_TCOORDS[classFile]
    texture:SetTexture("Interface\\Glues\\CharacterCreate\\UI-CharacterCreate-Classes")
    if coords then texture:SetTexCoord(coords[1], coords[2], coords[3], coords[4]) end
end

---------------------------------------------------------------------------
-- Sound
---------------------------------------------------------------------------

-- Plays a sound kit on the effects channel with a finish callback (SOUNDKIT_FINISHED).
-- Returns willPlay, handle. pcall: an unknown kit must not break the preview.
function Compat.PlaySoundKit(kitID)
    local ok, willPlay, handle = pcall(PlaySound, kitID, "SFX", false, true)
    if ok then return willPlay, handle end
    return false
end

---------------------------------------------------------------------------
-- Frames
---------------------------------------------------------------------------

-- A window frame: Blizzard's modern flat panel (thin border, flat background, modern close button)
-- where the client has it, else the classic gold-framed one. Sets f.TitleText (the title font string)
-- and f.insetTop / f.insetSide / f.insetBottom: the content area's margins inside the border.
function Compat.CreatePanelFrame(name, title)
    local modern = not (C_XMLUtil and C_XMLUtil.GetTemplateInfo)
        or C_XMLUtil.GetTemplateInfo("DefaultPanelFlatTemplate") ~= nil
    local f = CreateFrame("Frame", name, UIParent, modern and "DefaultPanelFlatTemplate" or "BasicFrameTemplateWithInset")
    f.TitleText = (f.TitleContainer and f.TitleContainer.TitleText) or f.TitleText
    if not f.TitleText then
        f.TitleText = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        f.TitleText:SetPoint("TOP", 0, -5)
    end
    f.TitleText:SetText(title or "")
    if modern then
        local close = CreateFrame("Button", nil, f, "UIPanelCloseButtonDefaultAnchors")
        close:SetScript("OnClick", function() f:Hide() end)
        f.insetTop, f.insetSide, f.insetBottom = 22, 4, 3
    else
        f.insetTop, f.insetSide, f.insetBottom = 24, 6, 5
    end
    return f, modern
end

function Compat.SetResizeBounds(frame, minW, minH, maxW, maxH)
    if frame.SetResizeBounds then
        frame:SetResizeBounds(minW, minH, maxW, maxH)
    else
        frame:SetMinResize(minW, minH)
        frame:SetMaxResize(maxW, maxH)
    end
end
