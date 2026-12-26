# SpellMuter — project spec for AI assistants

World of Warcraft addon for **Forever** and **Retail**, one TOC and one zip
(`## Interface: 120107, 120105, 16001`), plus the load-on-demand data addon `SpellMuter_Data` in the same
zip. Forever is Classic-era game rules on the **modern** client, so
both clients share the modern APIs (`C_Spell`, `TooltipDataProcessor`, the `Settings` API).
No external libraries; plain Lua/XML + Blizzard API. Sister addons (same author, same patterns):
BagPlanner, BetterTransmog — when in doubt, do it the way BagPlanner does.

Author / credit: **Miauwware** — "Made with love by Miauwware" must stay in the TOC (`## Author`,
`## Notes`), the settings page (last row) and the README. Repository: https://github.com/MiauwWare/SpellMuter.
CurseForge project id **1856728** (`## X-Curse-Project-ID` in the TOC): a pushed version tag uploads there.

## What it does (user requirements — do not regress)

1. **Mute any spell's sounds** (class spells, and through the search item effects, mounts, creature/boss
   spells, other effects) on Forever and Retail, persistently (re-applied at every login).
2. **Browse & search window** (`/smute`, minimap left-click): class list (own class first) + the class's
   spells with icon and a mute checkbox; search **every spell** (name or spell ID): class spells at once,
   the rest from the search data after a typing pause, spread over frames; a Muted view;
   "Mute all listed" / "Unmute all listed" (with a confirmation).
3. **Per-sound detail**: a spell expands into its sounds (phase label: Casting, Cast, Projectile, Impact,
   Aura, Ground effect, Channeling, Other), each with its own checkbox. Partially muted spells show a grey check.
4. **Preview**: play a spell's sounds one by one, or a single sound. Muted sounds play for the preview too.
5. **No mute key / tooltip lines**: the user asked to remove them (hover + `M`). Don't bring them back.
6. **Honest about shared sounds**: the game mutes files, not spells. Sounds shared with other spells are
   marked ("shared with N spells", tooltip lists them; "muted through X" when another spell silenced it).
7. **All settings are findable via the Options search box.**
8. **As lightweight as possible** (see Performance rules). User-friendly wording everywhere (players, not devs).

## How muting works (read before touching Muter.lua / SpellData.lua)

- The game only offers `MuteSoundFile(fileDataID)` / `UnmuteSoundFile`. Mutes are global (every player's
  casts), not saved by the game, and there is **no API from a spell to its sounds**. Hence the generated data.
- **Data**: `Data_Forever.lua` / `Data_Retail.lua` are **GENERATED** by `tools/make_spelldata.py` straight from
  the local game install (`tools/casc.py`: a dependency-free CASC + DB2 WDC3–5 reader). Never edit them by
  hand. Regenerate after a game patch (`python tools/make_spelldata.py`), check the counts, commit.
  - Spells: `SkillLine` category 7 (class + pet lines; class from `SkillRaceClassInfo` or the ability's own
    `ClassMask`; `Pet - X` lines by name, `PET_CLASS_BY_NAME`, default Hunter; Mounts/Companions/Runes skipped),
    talent trees (`TraitDefinition` → … → `SkillLineXTraitTree`), `SpecializationSpells`.
  - Sounds: `SpellXSpellVisual` → `SpellVisual` (+ its caster/hostile variants) → `SpellVisualEvent` (phase from
    `StartEvent`) → `SpellVisualKitEffect` type 5 → sound kit; also `SpellVisual.AnimEventSoundID`, `StateKit`,
    missile `SoundEntriesID`; triggered spells (`SpellEffect.EffectTriggerSpell`) one level deep.
    `SoundKitEntry` → FileDataIDs.
  - Ranks / variants with the same name in the same class are **one entry**; its key (saved) is the lowest ID.
  - The script checks each table's hash and **layout hash**; a patch that changes a layout stops it with a
    message (update `LAYOUTS` from WoWDBDefs `definitions/<Table>.dbd`). DB2 FileDataIDs come from
    WoWDBDefs `manifest.json` (the root has no names for DB2s).
  - **Every other spell** with sounds (`build_all`): grouped by (name, sounds); tagged `m` (mount,
    `Mount.SourceSpellID`) / `i` (item, `ItemEffect.SpellID`); class spell IDs excluded (so keys never collide).
    No names are shipped (the client has them). Written to `SpellMuter_Data/Search_<Flavor>.lua` in a compact
    base-36 delta format (see `render_all` and the header of `SearchData.lua`): ~200 KB Forever, ~4 MB Retail.
  - Output is one Lua long string per client. `SpellData.lua` keeps only the running client's string (the other
    is dropped at load: compiling a string constant is nearly free) and parses it on first use.
- **Search data** (`SearchData.lua`): `SpellMuter_Data` is `LoadOnDemand` and loaded **only to search**
  (an addon can't be unloaded; it stays until `/reload`). The muted non-class spells' definitions are copied
  into `db.searchDefs` (`MakeCopies`, rewritten by every `Recompute` while the data is loaded, from the
  entries, so no 4 MB search per spell), so mutes, the Muted view and logins (also after a patch) work without
  it; when it loads, `Muter.OnSearchDataLoaded` recomputes if a copy is stale. The data is never turned into
  tables: lookups and the search are `string.find` over the one string (the generator writes its leading and
  trailing `"
"`, so the file's string is used as is, no 4 MB copy); names via `C_Spell.GetSpellName`.
  Entries are built only when shown or muted, cached until the window closes (`D.ReleaseCaches`).
  Search: 3+ letters (or a spell ID), ~6 ms per frame (`C_Timer.After(0)`), a new search cancels the running
  one (job token); ranked (exact > prefix > word start > anywhere; internal names like `[DNT]` last); the best
  400 are kept (`Keep`), sorted by name within a rank. ID search stops early (groups are sorted by first ID).
  Lookups in the 4 MB are plain finds (memchr speed), never patterns (tried at every byte), except the
  search's per-line step. `D.GetEntry`/`D.KitFiles`/`D.KitUserKeys` fall back to it, so the rest of the addon treats search entries
  like class entries (`e.search`, no `e.class`; compare entries by `key`, not identity: caches are rebuilt).
  Shared-sound counts include non-class spells only while the data is loaded.
  If the data addon is disabled/missing, `Recompute` keeps every applied file muted (no unmute, no cache save).
- **Choice → files** (`Muter.lua`): `db.muted[key] = true` (whole spell, incl. sounds a later data update adds)
  or `{ [soundKitID] = true }`. `Recompute` builds the wanted file set and mutes/unmutes only the difference
  (`applied` = what we muted this session). The file list is cached in `db.cache` with the data version, so
  **login mutes from the cache without parsing the data**; a different data version recomputes.
- Unmuting a file another addon also muted unmutes it for them too (accepted; the game has no refcount).
- **Preview** (`Preview.lua`): unmutes a kit's files that we muted, `PlaySound(kit, "SFX", false, true)`, then
  re-mutes after `SOUNDKIT_FINISHED` or 3.5 s (looping casting sounds), whichever is first. Event registered
  only while a preview plays; the window stops it when it closes.

## Settings panel (`Settings.lua` + `Settings.xml`)

Copied from BagPlanner, same rules: vertical layout + proxy settings (searchable; never a canvas layout);
custom rows (the credit row) inherit no Blizzard row template and declare no XML scripts.

## Performance rules

- Zero work while idle: no OnUpdate, no tickers. Exceptions only while the user interacts: minimap drag
  OnUpdate; preview timers/event while a preview plays; the search's per-frame steps while it runs.
- At load: the event frame, the settings category, and `MuteSoundFile` over the cached file list. Class data
  parsed on first need (window, mute change); search data loaded on the first search. Window, minimap button
  (`PLAYER_LOGIN`, if enabled) and What's new window built on first use.
- The window list is **virtual**: uniform `ROW_H`, only on-screen rows exist (searches can list hundreds).
- `ns.FireMutesChanged` is coalesced to one call on the next frame (bulk changes).

## Multi-client design

- **`Compat.lua` is the only file that knows which client it runs on** (`flavor`, `isForever`, `isRetail`,
  `spellRanks`, spell/class/sound helpers, `CreatePanelFrame`). `Compat.flavor` also names the data set.
- Adding a client: interface number on both TOC lines, a `CLIENTS` entry in `tools/make_spelldata.py` (CASC product
  code), a `Data_<Flavor>.lua` in the TOC, a `Search_<Flavor>.lua` in `SpellMuter_Data.toc`, the CI check in `release.yml`, RELEASING.md > Supported clients.
  A client without data shows a chat message instead of the window.

## Files

| File | Responsibility |
|---|---|
| `SpellMuter.toc` | Metadata, SavedVariables, clients, compartment functions, load order (Compat → Core → SpellData → SearchData → Data_Forever → Data_Retail → Muter → Preview → Window → Minimap → ChangelogData → Changelog → Settings.xml → Settings.lua). |
| `Compat.lua` | Per-client differences (see above). No events, no frames at load. |
| `Core.lua` | DB defaults, event bus (`ns.RegisterEvent/UnregisterEvent`), `ns.OnMutesChanged/FireMutesChanged`, `ns.Print`, slash commands (`ns.RunCommand`). Calls `ns.Muter.ApplyAtLoad()` at `ADDON_LOADED`. |
| `SpellData.lua` | `ns.RegisterSpellData`, lazy parse, lookups (`ns.SpellData`: `GetEntry/IsClassKey/AllEntries/Classes/ClassEntries/KitFiles/KitUserKeys/Name/Icon/SortName/ApplyLabels`), phase labels. |
| `SearchData.lua` | `ns.SearchData`: `Load`, `IsLoaded`, `GetEntry`, `KitFiles`, `KitUserKeys`, `Search`/`Cancel` over the search data (global `SpellMuter_RegisterSearchData`). |
| `SpellMuter_Data/` | Load-on-demand addon (`.pkgmeta` `move-folders` makes it a top-level folder in the zip; in dev, `AddOns/SpellMuter_Data` is a junction to it). `Search_Forever.lua` / `Search_Retail.lua` are **GENERATED**. |
| `Data_Forever.lua`, `Data_Retail.lua` | **GENERATED** spell → sound tables (see above). |
| `Muter.lua` | `ns.Muter`: choice → files, cache, state (`EntryState`, `IsKitChosen`, `IsKitSilenced`, `KitMutedBy`, `SharedWith`, `MutedCount`), changes (`SetEntryMuted`, `SetKitMuted`, `ToggleEntry`, `SetMany`, `UnmuteEverything`). |
| `Preview.lua` | `ns.Preview`: `ToggleEntry`, `ToggleSound`, `Stop`, `IsPlaying`, `OnChange`. |
| `Window.lua` | The browse window and the search controller (`ns.ShowWindow(query)`, `ns.ToggleWindow`). |
| `Minimap.lua` | Minimap button (`ns.UpdateMinimapButton`) + `SpellMuter_OnAddonCompartment*` globals. |
| `ChangelogData.lua` | **GENERATED** from `CHANGELOG.md` by `tools/make_changelog.py`. Never edit by hand. |
| `Changelog.lua` | What's new window: one line per change, details (and picture) on click, everything since the player's last version merged after an update; "All versions" is one flat list, newest first; the same file in all of Miauwware's addons except `COMMAND`; after an update it opens once, or one chat line if `showWhatsNew` is off (default on). |
| `README.md` | Short on purpose: what it is, how to start, links. Only changes for a big new feature. Not the place for details. |
| `docs/GUIDE.md` | How every feature, command and setting works **now**. Update it when behavior changes. Not shipped. |
| `Settings.xml` / `Settings.lua` | Row templates, settings category, `ns.OpenSettings`. |
| `tools/casc.py`, `tools/make_spelldata.py` | Data generator (Python 3.8+, no dependencies, reads `D:\World of Warcraft` by default; `--game` for another path). Not shipped. |
| `tools/make_logo.py` | Logo generator (gold cat-eared speaker, red mute cross, sparkles, purple tile). Rerun after editing; never hand-edit outputs. |
| `media/logo.tga` | 64x64 in-game icon. Shipped. `art/` (CurseForge avatar) and `tools/` are not shipped. |

## Saved data

`SpellMuterDB` (account-wide; Forever and Retail have separate WTF folders, so separate data):
- Settings: `showMinimap`, `showWhatsNew` (`keybind`, `showTooltip`, `showHint` are removed at load).
- `muted` (see above), `cache` (`data`, `files`), `searchDefs` (copies of muted non-class spells, see above).
- UI state: `minimapAngle`, `window` (`point`, `relPoint`, `x`, `y`, `width`, `height`, `view` = class ID or
  `"muted"`), `changelogWindow`, `lastSeenVersion`, `whatsNewTurnedOn` (`showWhatsNew` was turned on once for existing players).
- New settings: add to `ns.DEFAULTS` (Core.lua) and a `Proxy(...)` row in Settings.lua.

## Slash commands

`/smute` or `/spellmuter` → window (also `window`) · `search <text>` · `settings` · `changelog` ·
`unmuteall` (`reset`) · `help`.

## Releasing (CurseForge + GitHub)

**Follow [RELEASING.md](RELEASING.md)**. Pushing a release tag publishes to all players: never tag or push a
release, and never push to `main`, without the user's explicit go-ahead for that version. Beta tags (`vX.Y.Z-beta1`)
go to testers only (RELEASING.md > Beta versions for testers) and need the same go-ahead.

Changelog: `CHANGELOG.md` is the single source (CurseForge + in-game What's new via `ChangelogData.lua`),
same subset and rules as BagPlanner. New work goes under `## Unreleased`. Always run
`python tools/make_changelog.py` after editing it.

**Make it look as nice as it can (user requirement, for every note and every release):** every note under New has a fitting icon
in `tools/whats_new_icons.json`, not the same one as its neighbors (`make_changelog.py --check` fails without one). **Before a
release or a beta**, go through all its notes: wherever a player would like to see it, the note gets a picture (the script lists the
New notes without one). Bring the way the screenshots are made up to date first: what to show and how is written down in
RELEASING.md > Update the changelog. Look at every picture before it goes out.

Each note is one line in the window: `- **Name.** One short sentence.` Everything after that sentence, and nested
bullets, show when the player opens the line; end them with `Where: ...`. Pictures are optional:
`media/whats-new/<name-in-lower-case-with-dashes>.jpg`, 512x256 or 1024x512; icons for new features: `tools/whats_new_icons.json`.
The script adds the picture links below the notes in `CHANGELOG.md` itself; never write them by hand, and never move or
rename a released picture in `media/whats-new/` (CurseForge loads them from the main branch).

## Conventions

- Guard APIs that might not exist on this client. Language-server warnings on guarded fallbacks and on
  Blizzard globals are expected.
- No taint: insecure frames and hooks only; `MuteSoundFile`/`PlaySound` are not protected.
- Chat output via `ns.Print`. Only edit inside `SpellMuter/` (the AddOns folder holds third-party addons).
- Testing is manual in game (`/reload`), on **both** clients before a release (RELEASING.md step 3).
