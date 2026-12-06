#!/usr/bin/env python3
"""Generate SpellMuter's spell -> sound tables from the LOCAL World of Warcraft install.

    python tools/make_spelldata.py                      # both clients (Forever + Retail)
    python tools/make_spelldata.py forever              # one client
    python tools/make_spelldata.py --game "E:\\Games\\World of Warcraft"
    python tools/make_spelldata.py --stats              # also print per-class counts

Writes Data_Forever.lua / Data_Retail.lua. Run it after a game patch (with the launcher's update
finished) and commit the result. No network access and no third-party packages: tools/casc.py reads
the game's local CASC storage directly. Python 3.8+.

How a spell's sounds are found (all from the client's own DB2 tables):
    class spells:  SkillLine (category 7 = class/pet lines) + SkillRaceClassInfo (which class)
                   + SkillLineAbility (spells on those lines); talents: TraitDefinition -> TraitNodeEntry
                   -> TraitNodeXTraitNodeEntry -> TraitNode -> SkillLineXTraitTree (the class line);
                   specializations: SpecializationSpells -> ChrSpecialization (class)
    spell visuals: SpellXSpellVisual (spell -> visual), following SpellVisual's caster/hostile variants,
                   plus spells the spell triggers (SpellEffect.EffectTriggerSpell, one level deep)
    sound kits:    SpellVisualEvent (visual -> kit, at a phase: precast, cast, impact, aura, ...)
                   SpellVisualKitEffect type 5 (kit -> sound kit), SpellVisual.AnimEventSoundID,
                   SpellVisual.StateKit, SpellVisualMissile.SoundEntriesID (missile travel)
    sound files:   SoundKitEntry (sound kit -> FileDataIDs; these are what MuteSoundFile takes)

Ranks of a spell (same name, same class) are merged into one entry. Spells without sounds are left out.

Output format (a Lua long string, parsed in game only when needed; see SpellData.lua):
    K<soundKitID>=<fileID>,<fileID>,...
    S<classID>|<spellID>,<spellID>,...|<phase>.<soundKitID>,...|<flags>
    flags: "p" = pet ability
"""
import argparse
import collections
import os
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from casc import Casc, DB2  # noqa: E402

ROOT = Path(__file__).resolve().parent.parent

CLIENTS = {
    "forever": ("wowf", "Forever"),
    "retail": ("wow", "Retail"),
}

# DB2 FileDataIDs (stable across builds; from WoWDBDefs manifest.json) and their table hashes, which
# are checked so a wrong file can't be read silently.
TABLES = {
    "SoundKitEntry": (1237435, 0xC2B150C7),
    "SpellVisualKitEffect": (1140480, 0x4666ED42),
    "SpellXSpellVisual": (1101657, 0x27B7A01A),
    "SpellVisualEvent": (1685317, 0xCC284D0F),
    "SpellName": (1990283, 0x46C66698),
    "SkillLine": (1240935, 0xB53DC9D6),
    "SkillLineAbility": (1266278, 0xFF4446F6),
    "SkillRaceClassInfo": (1240406, 0x06ADE420),
    "SpellVisual": (897952, 0xF72496D9),
    "SpellVisualMissile": (897954, 0x51A28350),
    "SpellEffect": (1140088, 0xF04238A5),
    "SpecializationSpells": (1240335, 0x4FBA0E5C),
    "ChrSpecialization": (1343390, 0xA00F8E60),
    "TraitDefinition": (4420327, 0xB292AC80),
    "TraitNodeEntry": (4420298, 0x82E8D5D6),
    "TraitNodeXTraitNodeEntry": (4420304, 0xA4379E4E),
    "TraitNode": (4420297, 0xE1432D63),
    "SkillLineXTraitTree": (4505477, 0xA6E64E40),
    "ItemEffect": (969941, 0x4002A5B1),
    "Mount": (921760, 0x96737A41),
}

# Field positions (inline fields only) for the layouts these builds use. Layout hashes are checked: a
# patch that changes a table's layout stops the script with a clear message instead of reading garbage.
# Source: WoWDBDefs definitions/<Table>.dbd. To support a new layout, look up its LAYOUT block there.
LAYOUTS = {
    "SoundKitEntry": (0x8F82FF7D, dict(SoundKitID=0, FileDataID=1)),
    "SpellVisualKitEffect": (0xE3206CA2, dict(EffectType=0, Effect=1)),           # parent = kit
    "SpellXSpellVisual": (0x7994A890, dict(SpellVisualID=2)),                      # parent = spell
    "SpellVisualEvent": (0x865F512E, dict(StartEvent=0, SpellVisualKitID=7)),      # parent = visual
    "SpellName": (0x782EE721, dict(Name=0)),
    "SkillLine": (0x6763217C, dict(DisplayName=0, CategoryID=6)),
    "SkillLineAbility": (0x224F7EA0, dict(SkillLine=3, Spell=4, ClassMask=6)),
    "SkillRaceClassInfo": (0x24277B48, dict(SkillID=0, ClassMask=1)),
    "SpellVisual": (0x4B85C90F, dict(StateKit=2, AnimEventSoundID=3, HostileSpellVisualID=10,
                                     CasterSpellVisualID=11, SpellVisualMissileSetID=12)),
    "SpellVisualMissile": (0xEC765EB2, dict(SoundEntriesID=4)),
    "SpellEffect": (0x5362E3D4, dict(EffectTriggerSpell=15)),                     # parent = spell
    "SpecializationSpells": (0xFA4367B5, dict(SpecID=2, SpellID=3)),
    "ChrSpecialization": (0xDAB4CA4B, dict(ID=3, ClassID=4)),
    "TraitDefinition": (0x060A9F4C, dict(ID=3, SpellID=4, VisibleSpellID=7)),
    "TraitNodeEntry": (0x733B015D, dict(ID=0, TraitDefinitionID=1)),
    "TraitNodeXTraitNodeEntry": (0x802ED455, dict(TraitNodeID=1, TraitNodeEntryID=2)),
    "TraitNode": (0xA01A518A, dict(ID=0, TraitTreeID=1)),
    "SkillLineXTraitTree": (0x853B88D6, dict(SkillLineID=0, TraitTreeID=1)),
    "ItemEffect": (0x4CA77678, dict(SpellID=6)),
    "Mount": (0xE4B71B79, dict(SourceSpellID=7)),
}

KIT_EFFECT_SOUND = 5  # SpellVisualKitEffect.EffectType: sound kit
SKILL_CATEGORY_CLASS = 7

# Phases shown in game (SpellData.lua has the labels). SpellVisualEvent.StartEvent -> phase.
PRECAST, CAST, MISSILE, IMPACT, AURA, GROUND, CHANNEL, OTHER = 1, 2, 3, 4, 5, 6, 7, 8
START_EVENT_PHASE = {1: PRECAST, 2: PRECAST, 3: CAST, 4: MISSILE, 5: MISSILE, 6: IMPACT, 7: AURA,
                     8: AURA, 9: GROUND, 10: GROUND, 11: CHANNEL, 12: CHANNEL}

# Pet skill lines ("Pet - <family>") belong to the class that owns that pet. Names are the client's
# English names (the enUS data). Anything not listed is a hunter pet.
PET_CLASS_BY_NAME = {
    "Imp": 9, "Voidwalker": 9, "Succubus": 9, "Incubus": 9, "Felhunter": 9, "Felguard": 9,
    "Infernal": 9, "Doomguard": 9, "Wrathguard": 9, "Observer": 9, "Shivarra": 9, "Fel Imp": 9,
    "Voidlord": 9, "Terrorguard": 9, "Abyssal": 9, "Darkglare": 9, "Dreadstalker": 9,
    "Ghoul": 6, "Abomination": 6, "Gargoyle": 6, "Army of the Dead": 6,
    "Water Elemental": 8,
    "Treant": 11,
    "Spirit Wolf": 7, "Fire Elemental": 7, "Earth Elemental": 7, "Storm Elemental": 7,
}
# Class lines that are not one class's own spells.
SKIP_LINES = {"Mounts", "Companions", "Runes"}


def load(casc, name):
    fdid, table_hash = TABLES[name]
    db = DB2(casc.read_fdid(fdid))
    if db.table_hash != table_hash:
        raise SystemExit("%s: FileDataID %d is not this table (hash %08X)" % (name, fdid, db.table_hash))
    layout_hash, fields = LAYOUTS[name]
    if db.layout_hash != layout_hash:
        raise SystemExit("%s: layout %08X is unknown to this script (expected %08X). The game patch changed "
                         "the table: update LAYOUTS from WoWDBDefs definitions/%s.dbd." %
                         (name, db.layout_hash, layout_hash, name))
    strings = tuple(i for k, i in fields.items() if k in ("Name", "DisplayName"))
    return db, fields, strings


def rows(casc, name):
    db, fields, strings = load(casc, name)
    return list(db.records(with_strings=strings)), fields


def single_class(mask):
    """classID for a one-class mask, else None."""
    mask &= 0xFFFFFFFF
    if mask and mask & (mask - 1) == 0 and mask < (1 << 31):
        return mask.bit_length()
    return None


def build(casc, stats=False):
    # ---- sound kits -> files
    kit_files = collections.defaultdict(list)
    recs, f = rows(casc, "SoundKitEntry")
    for r in recs:
        fid = r.fields[f["FileDataID"]]
        if fid:
            kit_files[r.fields[f["SoundKitID"]]].append(fid)

    # ---- visual kits -> sound kits
    kit_sounds = collections.defaultdict(list)
    recs, f = rows(casc, "SpellVisualKitEffect")
    for r in recs:
        if r.fields[f["EffectType"]] == KIT_EFFECT_SOUND and r.fields[f["Effect"]] in kit_files:
            kit_sounds[r.parent].append(r.fields[f["Effect"]])

    # ---- visuals
    visual_events = collections.defaultdict(list)  # visual -> [(phase, visualKit)]
    recs, f = rows(casc, "SpellVisualEvent")
    for r in recs:
        phase = START_EVENT_PHASE.get(r.fields[f["StartEvent"]], OTHER)
        visual_events[r.parent].append((phase, r.fields[f["SpellVisualKitID"]]))

    missile_sounds = collections.defaultdict(list)  # missile set -> sound kits
    recs, f = rows(casc, "SpellVisualMissile")
    for r in recs:
        sk = r.fields[f["SoundEntriesID"]]
        if sk in kit_files and r.parent:
            missile_sounds[r.parent].append(sk)

    visuals = {}
    recs, f = rows(casc, "SpellVisual")
    for r in recs:
        visuals[r.id] = r.fields
    vf = f

    spell_visuals = collections.defaultdict(set)
    recs, f = rows(casc, "SpellXSpellVisual")
    for r in recs:
        if r.parent:
            spell_visuals[r.parent].add(r.fields[f["SpellVisualID"]])

    triggers = collections.defaultdict(set)
    recs, f = rows(casc, "SpellEffect")
    for r in recs:
        t = r.fields[f["EffectTriggerSpell"]]
        if r.parent and t and t != r.parent:
            triggers[r.parent].add(t)

    names = {}
    recs, f = rows(casc, "SpellName")
    for r in recs:
        names[r.id] = r.fields[f["Name"]]

    def visual_sounds(visual, out, seen):
        if not visual or visual in seen:
            return
        seen.add(visual)
        for phase, vkit in visual_events.get(visual, ()):
            for sk in kit_sounds.get(vkit, ()):
                out.append((phase, sk))
        v = visuals.get(visual)
        if v:
            for sk in kit_sounds.get(v[vf["StateKit"]], ()):
                out.append((AURA, sk))
            if v[vf["AnimEventSoundID"]] in kit_files:
                out.append((CAST, v[vf["AnimEventSoundID"]]))
            for sk in missile_sounds.get(v[vf["SpellVisualMissileSetID"]], ()):
                out.append((MISSILE, sk))
            visual_sounds(v[vf["CasterSpellVisualID"]], out, seen)
            visual_sounds(v[vf["HostileSpellVisualID"]], out, seen)

    def spell_sounds(spell):
        out, seen = [], set()
        for visual in spell_visuals.get(spell, ()):
            visual_sounds(visual, out, seen)
        for t in triggers.get(spell, ()):
            for visual in spell_visuals.get(t, ()):
                visual_sounds(visual, out, seen)
        return out

    # ---- class spells
    line_class, line_name = {}, {}
    recs, f = rows(casc, "SkillRaceClassInfo")
    line_mask = collections.defaultdict(int)
    for r in recs:
        line_mask[r.fields[f["SkillID"]]] |= r.fields[f["ClassMask"]] & 0xFFFFFFFF
    recs, f = rows(casc, "SkillLine")
    pet_lines = set()
    for r in recs:
        if r.fields[f["CategoryID"]] != SKILL_CATEGORY_CLASS:
            continue
        name = r.fields[f["DisplayName"]]
        if name in SKIP_LINES:
            continue
        line_name[r.id] = name
        if name.startswith("Pet - "):
            pet_lines.add(r.id)
            line_class[r.id] = PET_CLASS_BY_NAME.get(name[6:], 3)
        else:
            line_class[r.id] = single_class(line_mask.get(r.id, 0))  # None = decided per ability

    by_class_name = {}  # (class, name) -> {"ids": set, "sounds": {(phase, kit)}, "pet": bool}

    def add(cls, spell, pet=False):
        name = names.get(spell)
        if not cls or not name:
            return
        sounds = spell_sounds(spell)
        if not sounds:
            return
        key = (cls, name)
        e = by_class_name.get(key)
        if not e:
            e = by_class_name[key] = {"ids": set(), "sounds": set(), "pet": pet}
        e["ids"].add(spell)
        e["sounds"].update(sounds)

    recs, f = rows(casc, "SkillLineAbility")
    for r in recs:
        line = r.fields[f["SkillLine"]]
        if line in line_name:
            cls = single_class(r.fields[f["ClassMask"]]) or line_class.get(line)
            add(cls, r.fields[f["Spell"]], line in pet_lines)

    # Talent trees (Retail; a few on Forever): every spell a class tree's nodes can grant.
    tree_class = {}
    recs, f = rows(casc, "SkillLineXTraitTree")
    for r in recs:
        cls = line_class.get(r.fields[f["SkillLineID"]])
        if cls:
            tree_class[r.fields[f["TraitTreeID"]]] = cls
    node_tree = {}
    recs, f = rows(casc, "TraitNode")
    for r in recs:
        node_tree[r.fields[f["ID"]]] = r.fields[f["TraitTreeID"]]
    entry_node = {}
    recs, f = rows(casc, "TraitNodeXTraitNodeEntry")
    for r in recs:
        entry_node.setdefault(r.fields[f["TraitNodeEntryID"]], r.fields[f["TraitNodeID"]])
    def_class = {}
    recs, f = rows(casc, "TraitNodeEntry")
    for r in recs:
        cls = tree_class.get(node_tree.get(entry_node.get(r.fields[f["ID"]])))
        if cls:
            def_class[r.fields[f["TraitDefinitionID"]]] = cls
    recs, f = rows(casc, "TraitDefinition")
    for r in recs:
        cls = def_class.get(r.fields[f["ID"]])
        if cls:
            add(cls, r.fields[f["SpellID"]])
            if r.fields[f["VisibleSpellID"]]:
                add(cls, r.fields[f["VisibleSpellID"]])

    # Specialization spells (Retail).
    spec_class = {}
    recs, f = rows(casc, "ChrSpecialization")
    for r in recs:
        spec_class[r.fields[f["ID"]]] = r.fields[f["ClassID"]]
    recs, f = rows(casc, "SpecializationSpells")
    for r in recs:
        add(spec_class.get(r.fields[f["SpecID"]]), r.fields[f["SpellID"]])

    # ---- output
    entries = []
    used_kits = set()
    for (cls, name), e in by_class_name.items():
        best = {}
        for phase, kit in e["sounds"]:
            if kit not in best or phase < best[kit]:
                best[kit] = phase  # a kit in several phases is listed once, at its earliest
        sounds = sorted(((p, k) for k, p in best.items()))
        used_kits.update(best)
        entries.append((cls, sorted(e["ids"]), sounds, e["pet"], name))
    entries.sort(key=lambda x: (x[0], x[4].lower(), x[1][0]))

    if stats:
        per = collections.Counter(e[0] for e in entries)
        print("  entries per class:", dict(sorted(per.items())))
        print("  sound kits: %d, files: %d" % (len(used_kits), len({fid for k in used_kits for fid in kit_files[k]})))
    ctx = dict(spell_sounds=spell_sounds, names=names, kit_files=kit_files,
               candidates=set(spell_visuals) | set(triggers),
               class_ids={i for e in entries for i in e[1]})
    return entries, {k: sorted(set(kit_files[k])) for k in used_kits}, ctx


def best_phases(sounds):
    """[(phase, kit)] -> sorted, each kit once at its earliest phase."""
    best = {}
    for phase, kit in sounds:
        if kit not in best or phase < best[kit]:
            best[kit] = phase
    return tuple(sorted((p, k) for k, p in best.items()))


def build_all(casc, ctx, stats=False):
    """Every other spell with sounds (enemy / NPC / item / mount / world effects), for the search.
    Spells already in the class data are left out (the class entry covers them). Spells with the same
    name and exactly the same sounds are merged into one group."""
    item_spells, mount_spells = set(), set()
    recs, f = rows(casc, "ItemEffect")
    for r in recs:
        if r.fields[f["SpellID"]]:
            item_spells.add(r.fields[f["SpellID"]])
    recs, f = rows(casc, "Mount")
    for r in recs:
        if r.fields[f["SourceSpellID"]]:
            mount_spells.add(r.fields[f["SourceSpellID"]])
    names, class_ids = ctx["names"], ctx["class_ids"]
    groups = {}
    for spell in ctx["candidates"]:
        name = names.get(spell)
        if not name or spell in class_ids:
            continue
        sounds = ctx["spell_sounds"](spell)
        if not sounds:
            continue
        groups.setdefault((name, best_phases(sounds)), []).append(spell)
    out = []
    for (name, sounds), ids in groups.items():
        ids.sort()
        tags = ("m" if any(i in mount_spells for i in ids) else "") + ("i" if any(i in item_spells for i in ids) else "")
        out.append((ids, sounds, tags))
    out.sort(key=lambda g: g[0][0])
    kits = {k for _, sounds, _ in out for _, k in sounds}
    if stats:
        print("  other spells: %d groups (%d spells), %d sound kits" % (len(out), sum(len(g[0]) for g in out), len(kits)))
    return out, {k: sorted(set(ctx["kit_files"][k])) for k in kits}


def b36(n):
    digits = "0123456789abcdefghijklmnopqrstuvwxyz"
    if n == 0:
        return "0"
    out = ""
    while n:
        n, r = divmod(n, 36)
        out = digits[r] + out
    return out


def render_all(flavor, version, groups, kits):
    """Compact text for the load-on-demand search data (SearchData.lua reads it):
        K<kit>=<file>,<+delta>,...                   sound kit -> files (ascending, deltas like ids)
        Z<n>=<phase>.<kit>,...                       a sound set shared by several groups
        <id>,<+delta>,...|<sounds or @n>|<tags>      one group: ids ascending, each after the first as the
                                                     difference to the previous; tags m = mount, i = item
    All numbers are base 36 (lowercase), so a group line never starts with K or Z."""
    def files_text(files):  # ascending; each after the first as the difference to the previous
        return ",".join([b36(files[0])] + [b36(files[i] - files[i - 1]) for i in range(1, len(files))])
    lines = ["K%s=%s" % (b36(k), files_text(kits[k])) for k in sorted(kits) if kits[k]]
    set_text = [",".join("%d.%s" % (p, b36(k)) for p, k in sounds) for _, sounds, _ in groups]
    set_ids = {}
    for text, n in collections.Counter(set_text).most_common():
        if n >= 2 and len(text) > 4:
            set_ids[text] = len(set_ids)
            lines.append("Z%s=%s" % (b36(set_ids[text]), text))
    for (ids, _sounds, tags), text in zip(groups, set_text):
        deltas = [b36(ids[0])] + [b36(ids[i] - ids[i - 1]) for i in range(1, len(ids))]
        ref = ("@" + b36(set_ids[text])) if text in set_ids else text
        lines.append("%s|%s|%s" % (",".join(deltas), ref, tags))
    body = "\n".join(lines)
    level = "="
    while ("]" + level + "]") in body:
        level += "="
    return (
        "-- GENERATED by tools/make_spelldata.py from the local WoW %s client data (build %s).\n"
        "-- Do not edit by hand: rerun `python tools/make_spelldata.py %s` after a game patch.\n"
        "-- Every non-class spell with sounds: %d groups, %d sound kits. Part of the load-on-demand\n"
        "-- SpellMuter_Data addon: loaded the first time the player searches every spell.\n"
        # Lua skips the newline right after "[=[", so the string is "\n" .. lines .. "\n": SearchData.lua
        # uses it as is (every line, the first too, starts after a "\n") instead of copying 4 MB to add them.
        "SpellMuter_RegisterSearchData(%r, %r, [%s[\n\n%s\n]%s])\n"
        % (flavor, version, flavor.lower(), len(groups), len(kits), flavor, version, level, body, level)
    )


def render(flavor, version, entries, kits):
    lines = []
    for k in sorted(kits):
        lines.append("K%d=%s" % (k, ",".join(map(str, kits[k]))))
    for cls, ids, sounds, pet, _name in entries:
        lines.append("S%d|%s|%s|%s" % (cls, ",".join(map(str, ids)),
                                       ",".join("%d.%d" % (p, k) for p, k in sounds), "p" if pet else ""))
    body = "\n".join(lines)
    level = "="
    while ("]" + level + "]") in body:
        level += "="
    return (
        "-- GENERATED by tools/make_spelldata.py from the local WoW %s client data (build %s).\n"
        "-- Do not edit by hand: rerun `python tools/make_spelldata.py %s` after a game patch.\n"
        "-- %d spells, %d sound kits. Kept as one string so loading the addon costs almost nothing;\n"
        "-- SpellData.lua parses it the first time it is needed, and only on the matching client.\n"
        "local _, ns = ...\n"
        "ns.RegisterSpellData(%r, %r, [%s[\n%s\n]%s])\n"
        % (flavor, version, flavor.lower(), len(entries), len(kits), flavor, version, level, body, level)
    )


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("clients", nargs="*", help="forever and/or retail (default: both)")
    ap.add_argument("--game", default=r"D:\World of Warcraft", help="World of Warcraft folder (holds .build.info)")
    ap.add_argument("--stats", action="store_true", help="print counts per class")
    args = ap.parse_args()
    clients = args.clients or list(CLIENTS)
    for c in clients:
        if c not in CLIENTS:
            ap.error("unknown client %r (use: %s)" % (c, ", ".join(CLIENTS)))
    if not os.path.isfile(os.path.join(args.game, ".build.info")):
        ap.error("%s is not a World of Warcraft folder (no .build.info); use --game" % args.game)

    for c in clients:
        product, flavor = CLIENTS[c]
        casc = Casc(args.game, product)
        print("%s (%s %s)..." % (flavor, product, casc.version))
        entries, kits, ctx = build(casc, args.stats)
        out = ROOT / ("Data_%s.lua" % flavor)
        text = render(flavor, casc.version, entries, kits)
        out.write_text(text, encoding="utf-8", newline="\n")
        print("  wrote %s: %d spells, %d sound kits, %.0f KB" % (out.name, len(entries), len(kits), len(text) / 1024))
        groups, all_kits = build_all(casc, ctx, args.stats)
        out = ROOT / "SpellMuter_Data" / ("Search_%s.lua" % flavor)
        out.parent.mkdir(exist_ok=True)
        text = render_all(flavor, casc.version, groups, all_kits)
        out.write_text(text, encoding="utf-8", newline="\n")
        print("  wrote SpellMuter_Data/%s: %d groups, %.0f KB" % (out.name, len(groups), len(text) / 1024))
    return 0


if __name__ == "__main__":
    sys.exit(main())
