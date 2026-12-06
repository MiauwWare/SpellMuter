-- SpellMuter: sound preview
-- Plays sound kits one after another (a spell's casting loop, cast, impact, ...). A muted sound would
-- stay silent, so its files are unmuted for the preview only and muted again right after.
-- Each sound plays until it finishes (SOUNDKIT_FINISHED) or MAX_SECONDS, whichever comes first, so a
-- looping casting sound can't play forever. Nothing runs while no preview is playing.

local _, ns = ...
local Compat = ns.Compat
local D = ns.SpellData

local P = {}
ns.Preview = P

local MAX_SECONDS = 3.5
local GAP_SECONDS = 0.2

local queue, pos     -- kits to play, index of the one playing
local owner          -- who started it (a row), for IsPlaying
local handle         -- sound handle playing
local unmuted = {}   -- files unmuted for the current sound
local timer
local listeners = {}
local OnFinished     -- defined below

function P.OnChange(fn) listeners[#listeners + 1] = fn end
local function Changed()
    for i = 1, #listeners do listeners[i]() end
end

local function Remute()
    for i = #unmuted, 1, -1 do
        local fid = unmuted[i]
        if ns.Muter.IsFileMuted(fid) then MuteSoundFile(fid) end
        unmuted[i] = nil
    end
end

local function EndCurrent()
    if timer then timer:Cancel(); timer = nil end
    if handle then
        StopSound(handle)
        handle = nil
    end
    Remute()
end

local function Finish()
    EndCurrent()
    queue, pos, owner = nil, nil, nil
    ns.UnregisterEvent("SOUNDKIT_FINISHED", OnFinished)
    Changed()
end

local PlayNext
local function ScheduleNext(delay)
    timer = C_Timer.NewTimer(delay, function()
        timer = nil
        PlayNext()
    end)
end

function PlayNext()
    EndCurrent()
    pos = pos + 1
    local kit = queue and queue[pos]
    if not kit then
        Finish()
        return
    end
    for _, fid in ipairs(D.KitFiles(kit)) do
        if ns.Muter.IsFileMuted(fid) then
            UnmuteSoundFile(fid)
            unmuted[#unmuted + 1] = fid
        end
    end
    local willPlay, h = Compat.PlaySoundKit(kit)
    handle = willPlay and h or nil
    timer = C_Timer.NewTimer(willPlay and MAX_SECONDS or 0.05, function()
        timer = nil
        EndCurrent()
        ScheduleNext(GAP_SECONDS)
    end)
end

function OnFinished(_, finishedHandle)
    if handle and finishedHandle == handle then
        handle = nil
        EndCurrent()
        ScheduleNext(GAP_SECONDS)
    end
end

-- Plays the kits in order. by = the caller's token (e.g. the entry or sound being previewed).
function P.Play(kits, by)
    if queue then Finish() end
    if not kits or #kits == 0 then return end
    queue, pos, owner = kits, 0, by
    ns.RegisterEvent("SOUNDKIT_FINISHED", OnFinished)
    Changed()
    PlayNext()
end

function P.Stop()
    if queue then Finish() end
end

function P.IsPlaying(by)
    return queue ~= nil and (by == nil or owner == by)
end

-- Starts the preview of a whole spell, or stops it if that spell is already playing.
function P.ToggleEntry(e)
    if P.IsPlaying(e) then P.Stop() return end
    local kits = {}
    for _, s in ipairs(e.sounds) do kits[#kits + 1] = s.kit end
    P.Play(kits, e)
end

-- One sound of a spell. `token` identifies it (the sound table).
function P.ToggleSound(s)
    if P.IsPlaying(s) then P.Stop() return end
    P.Play({ s.kit }, s)
end
