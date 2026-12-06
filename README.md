# SpellMuter

Tired of hearing the same spell over and over? Mute the sounds of any spell: class spells, item
effects, mounts, creature and boss spells. Pick the spell, listen to it, tick the box.

Works on **WoW Forever** and **Retail** (same download).

*Made with love by Miauwware.*

## Usage

Type `/smute` (or left-click the minimap button) to open SpellMuter.

1. Pick a class on the left. Your own class is selected the first time.
2. Tick a spell to mute **all its sounds**.
3. Or click the spell to see its sounds: *Casting* (the loop while you cast), *Cast*, *Projectile*,
   *Impact*, *Aura*, ... Tick only the ones that bother you.
4. Click **[>]** to listen to a spell (or a single sound) before you mute it. Muted sounds still play
   for the preview.

Use the search box to find **any spell in the game** by name or spell ID. Class spells show up at once.
From 3 letters on, item effects, mounts, creature and boss spells and other effects follow after a moment,
best matches first, marked *Item*, *Mount* or *Other*. The **Muted** entry at the top lists everything you muted.

## Good to know

- **A muted sound is silent for everyone.** The game mutes sound files, not spells, so when you mute
  Fireball, nobody's Fireball makes that sound for you.
- **Some sounds are shared.** Many spells of a school share a sound: priest spells often have the same
  casting sound, for example. SpellMuter marks those sounds with *shared with N spells* (hover it to see which).
  Muting a shared sound silences it in all of them; *muted through ...* means another spell you muted
  already silenced it. To keep the other spells' sounds, mute only the sounds that are unique to the spell.
- Spells with ranks (Forever) are one entry: muting Fireball mutes every rank.
- Your mutes are saved for your whole account and come back by themselves every time you log in.
- Spells outside the classes that share a name and their sounds (an effect with many versions) are one
  entry, too.
- It is lightweight: nothing runs in the background. Login only re-applies your mutes. The list of every
  other spell (the *SpellMuter (search data)* entry in your AddOns list) is loaded only when you search;
  your mutes don't need it. Keep it enabled: without it, only class spells can be searched.

## Settings

Esc → Options → AddOns → **SpellMuter**, or type `/smute settings`. Every option also shows up in the
Options search box.

- Button to open SpellMuter
- Minimap button (SpellMuter is also in the addons menu next to the minimap)
- Button to unmute everything
- What's new window after an update (off by default: a chat line instead)

## Commands

| Command | Effect |
|---|---|
| `/smute` | Open SpellMuter (or left-click the minimap button) |
| `/smute search <spell>` | Open SpellMuter and search for a spell, e.g. `/smute search fireball` |
| `/smute settings` | Open the settings (or right-click the minimap button) |
| `/smute changelog` | Show what's new (or Shift-click the minimap button) |
| `/smute unmuteall` | Make every spell sound play again |

`/spellmuter` works too.

## Bugs, feedback and ideas

Found a bug, have feedback, or want a new feature? Open an issue on GitHub:

- [Report a bug](https://github.com/MiauwWare/SpellMuter/issues/new?template=bug_report.yml)
- [Request a feature](https://github.com/MiauwWare/SpellMuter/issues/new?template=feature_request.yml)
- [Give feedback](https://github.com/MiauwWare/SpellMuter/issues/new?template=feedback.yml)

Please check the [open issues](https://github.com/MiauwWare/SpellMuter/issues) first. If your idea is
already there, add a 👍 to it.
