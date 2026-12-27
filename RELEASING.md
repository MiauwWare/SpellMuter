# Releasing SpellMuter

The steps are the same for all of Miauwware's addons: the `wow-addon-release` skill. This file has what is special about
SpellMuter.

| | |
|---|---|
| Repository | https://github.com/MiauwWare/SpellMuter |
| CurseForge project | 1856728 |
| Games | WoW Forever and Retail, one zip with two addons in it: `SpellMuter` and `SpellMuter_Data` |

## Test in the game

On top of the checks for every addon, which are in the skill:

- [ ] `/smute`: your class is selected, every class is listed with its icon, spells have icons and names.
- [ ] Tick a spell, cast it (or have someone cast it): silent. Untick: sound is back.
- [ ] Expand a spell: its sounds are listed; mute only one (grey check on the spell); preview each sound
      (also a muted one); preview the whole spell, and stop it.
- [ ] Hover a shared sound: tooltip lists the other spells; mute it, open one of those: *muted through ...*.
- [ ] Search by name and by spell ID: class spells at once, then *Searching every spell...* and item / mount /
      other spells below (e.g. a mount's name, a boss spell, "hearthstone"); the frame rate stays smooth while it
      searches. A short query like "a" stops at the result limit with the footer note.
- [ ] Mute a non-class spell, `/reload`: still muted, listed in the Muted view, and the search data is not
      loaded (`/dump C_AddOns.IsAddOnLoaded("SpellMuter_Data")` is false) until you search.
- [ ] Search "fire": exact and "Fire..." names first, `[DNT]`-style names last; two letters only search class
      spells (footer hint).
- [ ] Disable *SpellMuter (search data)* in the AddOns list: searching shows class spells and the message.
- [ ] The Muted view; *Mute all listed* / *Unmute all listed* (confirmation).
- [ ] Log out completely and back in: muted spells are still silent.
- [ ] Minimap button: left-click window, right-click settings, Shift-click what's new, drag; addons menu entry.
- [ ] Options: searching "mute" finds the settings.

## Game data

The tables from spells to sounds come from the **installed** games, so GitHub can't make them. Run this after every patch
that is out for Retail or Forever, when the launcher has finished updating:

```sh
python tools/make_spelldata.py --stats     # both games; or: forever / retail
```

It reads `D:\World of Warcraft` (`--game "<path>"` for another folder) and writes four files. The first line of each names the
build it came from.

| Game | Class spells | Every other spell with sounds, for the search |
|---|---|---|
| Forever | `Data_Forever.lua` | `SpellMuter_Data/Search_Forever.lua`, about 200 KB |
| Retail | `Data_Retail.lua` | `SpellMuter_Data/Search_Retail.lua`, about 4 MB |

Good is: every class is there, with about as many spells as last time, and the files are about as big. Commit all four, and
say in the changelog what the player gets: "New and changed spell sounds of patch X."

If it stops with *"layout ... is unknown to this script"*, the patch changed a game table: look up the table's new `LAYOUT`
block in [WoWDBDefs](https://github.com/wowdev/WoWDBDefs/tree/master/definitions) and update `LAYOUTS` in
`tools/make_spelldata.py` (field positions count inline fields only; `$noninline` fields are not counted, `relation` fields
come from the relationship map).

If the release stops at "Check spell data", one of the four files is missing or empty: make them again and commit.

## Pictures

How each picture in the What's new window was made, so that the next one is quick:

*(none yet)*
