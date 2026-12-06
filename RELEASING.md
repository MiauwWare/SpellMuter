# Releasing SpellMuter

How to publish a new version to CurseForge (and GitHub Releases). Written for both humans and AI
assistants: follow the steps in order.

Publishing is automatic once a version tag is pushed: the GitHub Action in
`.github/workflows/release.yml` checks the changelog, the TOC and the spell data, then runs the
[BigWigsMods packager](https://github.com/BigWigsMods/packager), which zips the addon, uploads it to
CurseForge for **WoW Forever and Retail** (one file, tagged with every client on the TOC's
`## Interface:` line) and creates a GitHub release.

- Repository: https://github.com/MiauwWare/SpellMuter
- CurseForge project id: **1856728** (`## X-Curse-Project-ID` in `SpellMuter.toc`). A version tag uploads there.

> **AI assistants:** pushing a tag publishes to every player. Never create or push a release tag, and never
> push to `main`, without the user's explicit go-ahead for that specific version. Prepare everything (steps
> 1–5), show the user what will be released, and ask before step 6.

---

## Quick reference

```sh
# on main, everything for the release merged and tested
python tools/make_spelldata.py            # only if the game patched since the last data update
#  CHANGELOG.md: rename "## Unreleased" to "## v1.0.0 (2026-12-24)"
python tools/make_changelog.py            # regenerate ChangelogData.lua
python tools/make_changelog.py --check    # must print nothing and exit 0
git add -A
git commit -m "Release v1.0.0"
git tag -a v1.0.0 -m "v1.0.0"
git push origin main
git push origin v1.0.0                    # this starts the release
```

---

## 1. Pick the version number

Tags look like `vMAJOR.MINOR.PATCH`, e.g. `v1.2.0`. The tag becomes the version players see in game
(`## Version: @project-version@` is filled in from the tag when the addon is packaged).

| Change | Bump | Example |
|---|---|---|
| Bug fixes, spell data update | PATCH | `v1.1.0` → `v1.1.1` |
| New features, nothing removed | MINOR | `v1.1.1` → `v1.2.0` |
| Breaking change (saved mutes reset, removed feature) | MAJOR | `v1.2.0` → `v2.0.0` |

Never reuse a version that was already published. Existing tags: `git tag`.

**Test builds:** a tag containing `beta` (e.g. `v1.2.0-beta1`) is uploaded to CurseForge as a *beta*
file. Tags containing `-alpha` are **not** published (the workflow skips them).

## 2. Get the code onto `main`

```sh
git checkout main
git pull
git merge <feature-branch>
```

## 3. Update the spell data (after a game patch)

The spell → sound tables are generated from the **local** game install, so they can't be built in CI.
Let the Battle.net launcher finish updating both games, then:

```sh
python tools/make_spelldata.py --stats     # both clients; or: forever / retail
```

It reads `D:\World of Warcraft` (use `--game "<path>"` for another folder) and rewrites `Data_Forever.lua`,
`Data_Retail.lua` (class spells) and `SpellMuter_Data/Search_Forever.lua`, `SpellMuter_Data/Search_Retail.lua`
(every other spell with sounds, for the search). The first line of each file names the build it came from.
Check the counts look sane (every class present, similar numbers and file sizes to the last run: about
200 KB for Forever's search data, 4 MB for Retail's) and commit all four files.

If it stops with *"layout ... is unknown to this script"*, the patch changed a game table: look up the table's
new `LAYOUT` block in [WoWDBDefs](https://github.com/wowdev/WoWDBDefs/tree/master/definitions) and update
`LAYOUTS` in `tools/make_spelldata.py` (field positions count inline fields only; `$noninline` fields are not
counted, `relation` fields come from the relationship map).

## 4. Test in game

Test on **both** clients: `_forever_/Interface/AddOns/SpellMuter` and `_retail_/Interface/AddOns/SpellMuter`
(on Forever: `switch-addons.ps1 -Mode Dev`; on Retail copy or link the folder: `mklink /J`). The search data
must sit next to it as its own folder, like in the release zip: `AddOns/SpellMuter_Data` is a junction to
`SpellMuter/SpellMuter_Data` (`mklink /J`). `/smute help`
prints which client the addon thinks it is on. `/reload`, and check at least:

- [ ] No Lua errors on login or `/reload` (turn on `/console scriptErrors 1`).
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
- [ ] Esc > Options > AddOns > SpellMuter opens; searching "mute" finds the settings; typing in the search box
      works (no key swallowing).
- [ ] `/smute changelog` shows the new notes correctly.
- [ ] Anything specific to the changes in this release.

## 5. Update the changelog

`CHANGELOG.md` is the **only** place release notes are written. It is shown on CurseForge *and* in the
in-game What's new window (through the generated `ChangelogData.lua`).

1. Rename the `## Unreleased` heading to the version and today's date: `## v1.2.0 (2026-12-24)`. It must
   match the tag **exactly** (including the `v`, and `-beta1` for a beta).
2. Write for players: short, what changed for *them*, under `### New`, `### Improved`, `### Fixed` or
   `### Removed`. Supported formatting: `-` bullets (indent 2 spaces to nest), paragraphs, `**bold**`, `` `code` ``.
   Mention spell data updates ("Updated for patch X: new and changed spell sounds").
3. Regenerate and verify:

   ```sh
   python tools/make_changelog.py
   python tools/make_changelog.py --check
   ```

4. Commit (`git commit -m "Release v1.2.0"`).

## 6. Tag and push (this publishes)

```sh
git tag -a v1.2.0 -m "v1.2.0"
git push origin main
git push origin v1.2.0
```

Push the tag by name. `git push --follow-tags` only pushes *annotated* tags, so a plain `git tag v1.2.0`
would never reach GitHub, and nothing would be published.

## 7. Check that it went out

1. GitHub → **Actions** → the *Release* run for the tag must be green (`gh run watch`).
2. CurseForge project → **Files**: the new file, with game versions for **both** WoW Forever and Retail.
3. GitHub → **Releases**: a release for the tag with the zip.

After the release, new work goes under a fresh `## Unreleased` heading at the top of `CHANGELOG.md`.

---

## Troubleshooting

**"Check in-game changelog" failed.** *ChangelogData.lua is out of date*: run `python tools/make_changelog.py`,
commit. *newest heading is ... but the release tag is ...*: fix the heading, regenerate, commit. Then move the
tag to the fixed commit (nothing was published, so this is safe):

```sh
git tag -d v1.2.0
git push origin :refs/tags/v1.2.0
git tag -a v1.2.0 -m "v1.2.0"
git push origin main
git push origin v1.2.0
```

**"Check spell data" failed.** A `Data_*.lua` or `SpellMuter_Data/Search_*.lua` file is missing or empty: run
`python tools/make_spelldata.py` and commit.

**"Check supported clients in TOC" failed.** The `## Interface:` line lost its Forever (16xxx) or Retail
(12xxxx) number. Put it back.

**Packager failed uploading to CurseForge.** Usually the API token: create a new one and update the repository
secret `CF_API_KEY`, then re-run the failed job.

**A broken version went out.** Don't delete or reuse the version: fix it and release the next patch version.

---

## Supported clients

One TOC, one zip. `SpellMuter.toc` lists every client on one line:

```
## Interface: 120107, 120105, 16001
```

| Number | Client | CASC product | Data files |
|---|---|---|---|
| `12xxxx` | Retail (Midnight) | `wow` | `Data_Retail.lua`, `SpellMuter_Data/Search_Retail.lua` |
| `16xxx` | WoW Forever | `wowf` | `Data_Forever.lua`, `SpellMuter_Data/Search_Forever.lua` |

The `## Interface:` line of `SpellMuter_Data/SpellMuter_Data.toc` must match the main TOC's.

**When a client patches**, its interface number changes and players there see the addon as *out of date*
until a release carries the new number (`/dump select(4, GetBuildInfo())` in game). Add it to the line, update
the spell data (step 3), test, and release a patch version.

## One-time setup

Done (project 1856728, secret `CF_API_KEY` set). Kept for reference, e.g. when the token expires:

1. Create the CurseForge project (World of Warcraft → Addons, category *Audio & Video*; avatar: `art/logo.png`;
   description: the README). Put its id in `SpellMuter.toc`: `## X-Curse-Project-ID: <id>`.
2. Create a CurseForge API token: https://legacy.curseforge.com/account/api-tokens
3. In the GitHub repository: Settings → Secrets and variables → Actions → new secret `CF_API_KEY` with that token.
4. `.pkgmeta` controls the zip: files in its `ignore` list (docs, `tools/`, `art/`, `.github/`) are not shipped.
