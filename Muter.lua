-- SpellMuter: the muting engine
-- The game mutes sound FILES (MuteSoundFile / UnmuteSoundFile), forgets every mute when it closes,
-- and has no notion of spells. So:
--   * ns.db.muted says what the player chose (per spell entry: everything, or some sound kits);
--   * Recompute turns that into the set of files to mute and changes only the difference;
--   * the resulting file list is cached (ns.db.cache) so the next login mutes it straight away,
--     without parsing the spell data. The cache is rebuilt when the data set changes (game patch,
--     addon update) or the player changes something.
-- A file muted for one spell is silent for every spell (and every player) using it. That is how the
-- game works; the window shows which other spells share a sound.

local _, ns = ...
local D = ns.SpellData

local M = {}
ns.Muter = M

local MuteSoundFile, UnmuteSoundFile = MuteSoundFile, UnmuteSoundFile
local applied = {} -- [fileID] = true: muted by us right now
local warned      -- the "search data missing" message was shown this session

---------------------------------------------------------------------------
-- Choice -> files
---------------------------------------------------------------------------

-- Mutes of spells outside the class data are resolved from their saved copies (ns.db.searchDefs), or
-- from the search data when it is loaded. Only a mute without a copy (none saved yet) loads the data.
-- Returns false if some mute can't be resolved (the data addon is disabled or missing).
local function EnsureSearchData()
    local S = ns.SearchData
    if S.IsLoaded() then return true end
    for key in pairs(ns.db.muted) do
        if not D.IsClassKey(key) and not S.HasCopy(key) then
            local ok, err = S.Load()
            if not ok and not warned then
                warned = true
                ns.Print(err)
            end
            return ok
        end
    end
    return true
end

-- Keeps ns.db.searchDefs = copies of the muted non-class spells' definitions (fresh from the data when
-- it is loaded; otherwise only the copies of spells no longer muted are dropped).
local function SaveCopies()
    local db, S = ns.db, ns.SearchData
    local keys = {}
    for key in pairs(db.muted) do
        if not D.IsClassKey(key) then keys[#keys + 1] = key end
    end
    if #keys == 0 then
        db.searchDefs = nil
    elseif S.IsLoaded() then
        db.searchDefs = S.MakeCopies(keys)
    elseif db.searchDefs and db.searchDefs.lines then
        for key in pairs(db.searchDefs.lines) do
            if not db.muted[key] then db.searchDefs.lines[key] = nil end
        end
    end
end

-- Returns the wanted file set, and whether it is complete.
local function WantedFiles()
    local complete = EnsureSearchData()
    local want = {}
    for key, choice in pairs(ns.db.muted) do
        local e = D.GetEntry(key)
        if e then
            for _, s in ipairs(e.sounds) do
                if choice == true or (type(choice) == "table" and choice[s.kit]) then
                    for _, fid in ipairs(D.KitFiles(s.kit)) do want[fid] = true end
                end
            end
        end
    end
    return want, complete
end

local function SaveCache(want)
    local list = {}
    for fid in pairs(want) do list[#list + 1] = fid end
    table.sort(list)
    ns.db.cache = { data = D.Version(), files = list }
end

function M.Recompute()
    if not (ns.db and D.IsAvailable()) then return end
    local want, complete = WantedFiles()
    if not complete then
        -- Some mutes can't be resolved: keep everything muted now (it may belong to them), add the new
        -- files, and keep the old cache.
        for fid in pairs(want) do
            if not applied[fid] then MuteSoundFile(fid); applied[fid] = true end
        end
        ns.FireMutesChanged()
        return
    end
    for fid in pairs(applied) do
        if not want[fid] then UnmuteSoundFile(fid) end
    end
    for fid in pairs(want) do
        if not applied[fid] then MuteSoundFile(fid) end
    end
    applied = want
    SaveCache(want)
    SaveCopies()
    ns.FireMutesChanged()
end

-- The search data just loaded: refresh the muted non-class spells from it (a game patch may have
-- changed their sounds since their copies were saved).
function M.OnSearchDataLoaded()
    if not ns.db then return end
    local defs = ns.db.searchDefs
    local fresh = defs and defs.lines and defs.data == ns.SearchData.Version()
    for key in pairs(ns.db.muted) do
        if not D.IsClassKey(key) and not (fresh and defs.lines[key]) then
            M.Recompute()
            return
        end
    end
end

-- At ADDON_LOADED: re-apply the saved mutes.
function M.ApplyAtLoad()
    local db = ns.db
    local cache = db.cache
    if not next(db.muted) then
        db.cache = {}
        return
    end
    if cache and cache.files and cache.data and cache.data == D.Version() then
        for _, fid in ipairs(cache.files) do
            MuteSoundFile(fid)
            applied[fid] = true
        end
    else
        M.Recompute() -- new data set (patch / update) or no cache yet
    end
end

---------------------------------------------------------------------------
-- State
---------------------------------------------------------------------------

-- Is this file muted by us right now (for any spell)?
function M.IsFileMuted(fid) return applied[fid] == true end

-- Did the player choose to mute this sound of this spell?
function M.IsKitChosen(e, kit)
    local choice = ns.db.muted[e.key]
    return choice == true or (type(choice) == "table" and choice[kit] == true)
end

-- Is this sound kit silent right now, whichever spell muted it?
function M.IsKitSilenced(kit)
    local files = D.KitFiles(kit)
    if #files == 0 then return false end
    for _, fid in ipairs(files) do
        if not applied[fid] then return false end
    end
    return true
end

-- The other entries whose choice silences this kit (for "muted through X").
function M.KitMutedBy(kit, except)
    local out = {}
    for key in pairs(ns.db.muted) do
        local other = D.GetEntry(key)
        if other and other.key ~= (except and except.key) and M.IsKitChosen(other, kit) then
            for _, s in ipairs(other.sounds) do
                if s.kit == kit then out[#out + 1] = other break end
            end
        end
    end
    return out
end

-- "all" (every sound chosen), "some" or "none".
function M.EntryState(e)
    local choice = ns.db.muted[e.key]
    if choice == true then return "all" end
    if type(choice) ~= "table" then return "none" end
    local n = 0
    for _, s in ipairs(e.sounds) do
        if choice[s.kit] then n = n + 1 end
    end
    if n == 0 then return "none" end
    return n == #e.sounds and "all" or "some"
end

-- Number of other spells that lose a sound when this spell is muted completely.
function M.SharedWith(e)
    local others, n = {}, 0
    for _, s in ipairs(e.sounds) do
        for _, key in ipairs(D.KitUserKeys(s.kit)) do
            if key ~= e.key and not others[key] then
                others[key] = true
                n = n + 1
            end
        end
    end
    return n
end

function M.MutedCount()
    local n = 0
    for _ in pairs(ns.db.muted) do n = n + 1 end
    return n
end

---------------------------------------------------------------------------
-- Changes
---------------------------------------------------------------------------

-- Without recompute (bulk changes call Recompute once).
local function SetEntry(e, muted)
    ns.db.muted[e.key] = muted and true or nil
end

function M.SetEntryMuted(e, muted)
    SetEntry(e, muted)
    M.Recompute()
end

function M.SetKitMuted(e, kit, muted)
    local muted_ = ns.db.muted
    local choice = muted_[e.key]
    local set = {}
    if choice == true then
        for _, s in ipairs(e.sounds) do set[s.kit] = true end
    elseif type(choice) == "table" then
        for k in pairs(choice) do set[k] = true end
    end
    set[kit] = muted or nil
    local n, all = 0, true
    for _, s in ipairs(e.sounds) do
        if set[s.kit] then n = n + 1 else all = false end
    end
    if n == 0 then
        muted_[e.key] = nil
    elseif all then
        muted_[e.key] = true -- whole spell: also covers sounds a future data update adds
    else
        local clean = {}
        for _, s in ipairs(e.sounds) do
            if set[s.kit] then clean[s.kit] = true end
        end
        muted_[e.key] = clean
    end
    M.Recompute()
end

-- Mute everything of the spell, or unmute it if anything of it is muted. Returns the new state.
function M.ToggleEntry(e)
    local mute = M.EntryState(e) == "none"
    M.SetEntryMuted(e, mute)
    return mute
end

function M.SetMany(list, muted)
    for _, e in ipairs(list) do SetEntry(e, muted) end
    M.Recompute()
end

function M.UnmuteEverything()
    wipe(ns.db.muted)
    if D.IsAvailable() then
        M.Recompute()
    else
        for fid in pairs(applied) do UnmuteSoundFile(fid) end
        applied = {}
        ns.db.cache = {}
        ns.db.searchDefs = nil
        ns.FireMutesChanged()
    end
end
