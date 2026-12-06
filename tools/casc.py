"""Minimal, dependency-free reader for a local WoW CASC install and its DB2 (WDC3/4/5) tables.

Only what tools/make_spelldata.py needs: open a product's build (wowf = WoW Forever, wow = Retail)
from the local game folder, find a file by its name or FileDataID, decode BLTE, and read DB2 records
as plain lists of field values. No network access, no third-party packages. Python 3.8+.

    from casc import Casc, DB2
    casc = Casc(r"D:\\World of Warcraft", "wowf")
    db = DB2(casc.read_name("DBFilesClient\\SoundKitEntry.db2"))
    for rec in db.records():  # rec.id, rec.fields (list), rec.parent (relationship id or None)
        ...

Formats follow the community documentation (wowdev.wiki: CASC, BLTE, TACT, DB2). Encrypted BLTE chunks
(and so encrypted DB2 sections) are skipped: their records simply don't appear.
"""
import os
import struct
import zlib


# --------------------------------------------------------------------------- Jenkins hash (root name hashes)
def _rot(x, k):
    return ((x << k) | (x >> (32 - k))) & 0xFFFFFFFF


def hashlittle2(data, pc=0, pb=0):
    M = 0xFFFFFFFF
    length = len(data)
    a = b = c = (0xDEADBEEF + length + pc) & M
    c = (c + pb) & M
    if length == 0:
        return c, b
    i = 0
    while length - i > 12:
        a = (a + struct.unpack_from("<I", data, i)[0]) & M
        b = (b + struct.unpack_from("<I", data, i + 4)[0]) & M
        c = (c + struct.unpack_from("<I", data, i + 8)[0]) & M
        a = (a - c) & M; a ^= _rot(c, 4); c = (c + b) & M
        b = (b - a) & M; b ^= _rot(a, 6); a = (a + c) & M
        c = (c - b) & M; c ^= _rot(b, 8); b = (b + a) & M
        a = (a - c) & M; a ^= _rot(c, 16); c = (c + b) & M
        b = (b - a) & M; b ^= _rot(a, 19); a = (a + c) & M
        c = (c - b) & M; c ^= _rot(b, 4); b = (b + a) & M
        i += 12
    tail = data[i:] + b"\0" * (12 - (length - i))
    a = (a + struct.unpack_from("<I", tail, 0)[0]) & M
    b = (b + struct.unpack_from("<I", tail, 4)[0]) & M
    c = (c + struct.unpack_from("<I", tail, 8)[0]) & M
    c ^= b; c = (c - _rot(b, 14)) & M
    a ^= c; a = (a - _rot(c, 11)) & M
    b ^= a; b = (b - _rot(a, 25)) & M
    c ^= b; c = (c - _rot(b, 16)) & M
    a ^= c; a = (a - _rot(c, 4)) & M
    b ^= a; b = (b - _rot(a, 14)) & M
    c ^= b; c = (c - _rot(b, 24)) & M
    return c, b


def name_hash(path):
    c, b = hashlittle2(path.upper().replace("/", "\\").encode("ascii"))
    return (c << 32) | b


# --------------------------------------------------------------------------- BLTE
def blte_decode(buf):
    if buf[:4] != b"BLTE":
        raise ValueError("not a BLTE stream")
    header_size = struct.unpack_from(">I", buf, 4)[0]
    chunks = []
    if header_size == 0:
        chunks.append(buf[8:])
    else:
        count = int.from_bytes(buf[9:12], "big")
        pos = 12
        data_pos = header_size
        for _ in range(count):
            comp, _decomp = struct.unpack_from(">II", buf, pos)
            pos += 24
            chunks.append(buf[data_pos:data_pos + comp])
            data_pos += comp
    out = bytearray()
    for i, chunk in enumerate(chunks):
        mode = chunk[:1]
        if mode == b"N":
            out += chunk[1:]
        elif mode == b"Z":
            out += zlib.decompress(chunk[1:])
        elif mode == b"F":
            out += blte_decode(chunk[1:])
        elif mode == b"E":
            # Encrypted (needs a TACT key we don't have): keep the size, zero the content.
            if header_size:
                _comp, decomp = struct.unpack_from(">II", buf, 12 + i * 24)
                out += b"\0" * decomp
        else:
            raise ValueError("unknown BLTE chunk mode %r" % mode)
    return bytes(out)


# --------------------------------------------------------------------------- CASC
class Casc:
    def __init__(self, game_dir, product):
        self.game_dir = game_dir
        self.data_dir = os.path.join(game_dir, "Data")
        self.product = product
        self.build_config = self._read_build_config()
        self.version = self._version
        self.index = {}  # ekey[:9] -> (archive, offset, size)
        for folder in (os.path.join(self.data_dir, "data"), os.path.join(self.data_dir, product)):
            self._load_indices(folder)
        enc_ekey = bytes.fromhex(self.build_config["encoding"].split()[1])
        self.encoding = self._parse_encoding(self.read_ekey(enc_ekey))
        root_ckey = bytes.fromhex(self.build_config["root"].split()[0])
        self.root_by_fdid, self.root_by_hash = self._parse_root(self.read_ckey(root_ckey))

    # ---- config
    def _read_build_config(self):
        path = os.path.join(self.game_dir, ".build.info")
        with open(path, encoding="utf-8") as f:
            lines = [l.rstrip("\r\n") for l in f if l.strip()]
        header = [h.split("!")[0] for h in lines[0].split("|")]
        build_key = None
        for line in lines[1:]:
            row = dict(zip(header, line.split("|")))
            if row.get("Product") == self.product:
                build_key = row["Build Key"]
                self._version = row.get("Version", "")
                break
        if not build_key:
            raise SystemExit("Product %r is not installed in %s" % (self.product, self.game_dir))
        path = os.path.join(self.data_dir, "config", build_key[0:2], build_key[2:4], build_key)
        config = {}
        with open(path, encoding="utf-8") as f:
            for line in f:
                if "=" in line and not line.startswith("#"):
                    k, v = line.split("=", 1)
                    config[k.strip()] = v.strip()
        return config

    # ---- local indices
    def _load_indices(self, folder):
        if not os.path.isdir(folder):
            return
        newest = {}
        for name in os.listdir(folder):
            if name.endswith(".idx") and len(name) == 14:
                bucket, version = name[:2], int(name[2:10], 16)
                if bucket not in newest or version > newest[bucket][0]:
                    newest[bucket] = (version, name)
        for _, name in newest.values():
            with open(os.path.join(folder, name), "rb") as f:
                buf = f.read()
            size, = struct.unpack_from("<I", buf, 0x20)
            pos = 0x28
            for p in range(pos, pos + size - size % 18, 18):
                ekey = buf[p:p + 9]
                if ekey in self.index:
                    continue
                packed = int.from_bytes(buf[p + 9:p + 14], "big")
                length, = struct.unpack_from("<I", buf, p + 14)
                self.index[ekey] = (packed >> 30, packed & 0x3FFFFFFF, length)

    def read_ekey(self, ekey):
        entry = self.index.get(ekey[:9])
        if not entry:
            raise KeyError("encoded key %s not in the local storage" % ekey.hex())
        archive, offset, size = entry
        with open(os.path.join(self.data_dir, "data", "data.%03d" % archive), "rb") as f:
            f.seek(offset)
            raw = f.read(size)
        return blte_decode(raw[30:])

    def read_ckey(self, ckey):
        for ekey in self.encoding.get(ckey, ()):
            if ekey[:9] in self.index:
                return self.read_ekey(ekey)
        raise KeyError("content key %s not found" % ckey.hex())

    # ---- encoding
    @staticmethod
    def _parse_encoding(buf):
        if buf[:2] != b"EN":
            raise ValueError("bad encoding file")
        ckey_size, ekey_size = buf[3], buf[4]
        ce_page_kb, = struct.unpack_from(">H", buf, 5)
        ce_pages, = struct.unpack_from(">I", buf, 9)
        espec_size, = struct.unpack_from(">I", buf, 18)
        pos = 22 + espec_size + ce_pages * (ckey_size + 16)
        page_size = ce_page_kb * 1024
        table = {}
        for p in range(ce_pages):
            page = pos + p * page_size
            q, end = page, page + page_size
            while q < end:
                n = buf[q]
                if n == 0:
                    break
                ckey = buf[q + 6:q + 6 + ckey_size]
                k = q + 6 + ckey_size
                table[ckey] = [buf[k + i * ekey_size:k + (i + 1) * ekey_size] for i in range(n)]
                q = k + n * ekey_size
        return table

    # ---- root
    @staticmethod
    def _parse_root(buf):
        by_fdid, by_hash = {}, {}
        magic = buf[:4]
        if magic != b"TSFM":
            raise ValueError("unsupported root format (expected MFST)")
        second, = struct.unpack_from("<I", buf, 4)
        if second < 100:  # 10.1.7+: magic, header size, version, total, named
            header_size, version = second, struct.unpack_from("<I", buf, 8)[0]
            pos = header_size
        else:
            version, pos = 1, 12
        named_needed = True
        while pos < len(buf):
            if version >= 2:
                count, locale, f1, f2 = struct.unpack_from("<IIII", buf, pos)
                f3 = buf[pos + 16]
                content = f1 | f2 | (f3 << 17)
                pos += 17
            else:
                count, content, locale = struct.unpack_from("<III", buf, pos)
                pos += 12
            deltas = struct.unpack_from("<%di" % count, buf, pos)
            pos += 4 * count
            ckeys_pos = pos
            pos += 16 * count
            hashes = None
            if not (content & 0x10000000) and named_needed:
                hashes = struct.unpack_from("<%dQ" % count, buf, pos)
                pos += 8 * count
            fdid = -1
            # enUS (0x2) data, no low-violence variants
            wanted = (locale & 0x2) and not (content & 0x80)
            for i in range(count):
                fdid = fdid + 1 + deltas[i]
                if not wanted:
                    continue
                ckey = buf[ckeys_pos + 16 * i:ckeys_pos + 16 * (i + 1)]
                by_fdid.setdefault(fdid, ckey)
                if hashes:
                    by_hash.setdefault(hashes[i], fdid)
        return by_fdid, by_hash

    def fdid_of(self, path):
        return self.root_by_hash.get(name_hash(path))

    def read_fdid(self, fdid):
        return self.read_ckey(self.root_by_fdid[fdid])

    def read_name(self, path):
        fdid = self.fdid_of(path)
        if fdid is None:
            raise KeyError("%s not found in this build" % path)
        return self.read_fdid(fdid)


# --------------------------------------------------------------------------- DB2
class Record:
    __slots__ = ("id", "fields", "parent")

    def __init__(self, rid, fields, parent):
        self.id, self.fields, self.parent = rid, fields, parent

    def __repr__(self):
        return "Record(id=%r, parent=%r, fields=%r)" % (self.id, self.parent, self.fields)


class DB2:
    """WDC3/WDC4/WDC5 reader. Fields come back as ints (or lists of ints for arrays); string fields
    can be resolved with rec_string(rec_index_info, field). Floats are returned as their raw int bits
    (use as_float) since the table layout is not known here."""

    def __init__(self, buf):
        self.buf = buf
        magic = buf[:4]
        if magic not in (b"WDC3", b"WDC4", b"WDC5"):
            raise ValueError("unsupported DB2 format %r" % magic)
        pos = 4
        if magic == b"WDC5":
            pos += 4 + 128  # version + schema string
        (self.record_count, self.field_count, self.record_size, self.string_table_size, self.table_hash,
         self.layout_hash, self.min_id, self.max_id, self.locale) = struct.unpack_from("<9I", buf, pos)
        pos += 36
        self.flags, self.id_index = struct.unpack_from("<HH", buf, pos)
        pos += 4
        (self.total_field_count, self.bitpacked_offset, self.lookup_columns, fsi_size, common_size,
         pallet_size, section_count) = struct.unpack_from("<7I", buf, pos)
        pos += 28
        self.sections = []
        for _ in range(section_count):
            (tact, off, count, st_size, records_end, id_list_size, rel_size, offmap_count,
             copy_count) = struct.unpack_from("<QIIIIIIII", buf, pos)
            pos += 40
            self.sections.append(dict(tact=tact, offset=off, count=count, st_size=st_size,
                                      records_end=records_end, id_list_size=id_list_size, rel_size=rel_size,
                                      offmap_count=offmap_count, copy_count=copy_count))
        self.field_struct = []
        for _ in range(self.field_count):
            size, position = struct.unpack_from("<hH", buf, pos)
            self.field_struct.append((size, position))
            pos += 4
        self.storage = []
        for _ in range(fsi_size // 24):
            self.storage.append(struct.unpack_from("<HHIIIII", buf, pos))
            pos += 24
        pallet_start = pos
        pos += pallet_size
        common_start = pos
        pos += common_size
        # Pallet / common data per field
        self.pallet, self.common = {}, {}
        p_off, c_off = pallet_start, common_start
        for i, (_bo, _bs, add_size, comp, v1, _v2, _v3) in enumerate(self.storage):
            if comp in (3, 4):
                self.pallet[i] = struct.unpack_from("<%dI" % (add_size // 4), buf, p_off)
                p_off += add_size
            elif comp == 2:
                values = {}
                for k in range(add_size // 8):
                    rid, val = struct.unpack_from("<II", buf, c_off + k * 8)
                    values[rid] = val
                self.common[i] = (values, v1)
                c_off += add_size
        if magic != b"WDC3":
            # WDC4+: list of encrypted record ids for each encrypted section
            for s in self.sections:
                if s["tact"]:
                    n, = struct.unpack_from("<I", buf, pos)
                    pos += 4 + 4 * n
        self.sparse = bool(self.flags & 1)
        total_records = sum(s["count"] for s in self.sections) * self.record_size
        self._records_total = total_records

    def _field_values(self, data, base, rid, i):
        bo, bs, _add, comp, v1, v2, v3 = self.storage[i]
        if comp == 0:
            size = self.field_struct[i][0]
            bits = 32 - size
            n = max(1, bs // bits) if bits else 1
            start = base + bo // 8
            width = bits // 8
            vals = [int.from_bytes(data[start + k * width:start + (k + 1) * width], "little") for k in range(n)]
            return vals[0] if n == 1 else vals
        if comp == 2:
            values, default = self.common[i]
            return values.get(rid, default)
        # bit-packed variants
        bit_off = base * 8 + bo
        byte = bit_off >> 3
        raw = int.from_bytes(data[byte:byte + 9], "little") >> (bit_off & 7)
        val = raw & ((1 << v2) - 1) if comp in (1, 5) else raw & ((1 << bs) - 1)
        if comp == 1:
            return val
        if comp == 5:
            if val & (1 << (v2 - 1)):
                val -= 1 << v2
            return val
        if comp == 3:
            return self.pallet[i][val]
        if comp == 4:
            return list(self.pallet[i][val * v3:(val + 1) * v3])
        raise ValueError("unknown compression %d" % comp)

    def records(self, with_strings=()):
        """Yields Record objects. with_strings: field indexes to resolve as strings (non-sparse tables)."""
        buf = self.buf
        prev_records = 0  # bytes of record data in earlier sections
        prev_strings = 0
        for s in self.sections:
            if s["tact"] and not any(buf[s["offset"]:s["offset"] + 64]):
                prev_records += s["count"] * self.record_size
                prev_strings += s["st_size"]
                continue
            pos = s["offset"]
            if self.sparse:
                rec_start = pos
                pos = s["records_end"]
                string_start = None
            else:
                rec_start = pos
                pos += s["count"] * self.record_size
                string_start = pos
                pos += s["st_size"]
            ids = struct.unpack_from("<%dI" % (s["id_list_size"] // 4), buf, pos) if s["id_list_size"] else None
            pos += s["id_list_size"]
            copies = [struct.unpack_from("<II", buf, pos + 8 * k) for k in range(s["copy_count"])]
            pos += 8 * s["copy_count"]
            offmap = [struct.unpack_from("<IH", buf, pos + 6 * k) for k in range(s["offmap_count"])]
            pos += 6 * s["offmap_count"]
            parents = {}
            if s["rel_size"]:
                n, = struct.unpack_from("<I", buf, pos)
                for k in range(n):
                    fid, idx = struct.unpack_from("<II", buf, pos + 12 + 8 * k)
                    parents[idx] = fid
                pos += s["rel_size"]
            sparse_ids = struct.unpack_from("<%dI" % s["offmap_count"], buf, pos) if self.sparse and s["offmap_count"] else None

            out = {}
            count = s["count"] if not self.sparse else s["offmap_count"]
            for r in range(count):
                if self.sparse:
                    off, size = offmap[r]
                    if size == 0:
                        continue
                    base = off
                    rid = sparse_ids[r] if sparse_ids else (ids[r] if ids else None)
                else:
                    base = rec_start + r * self.record_size
                    rid = ids[r] if ids else None
                fields = []
                for i in range(len(self.storage)):
                    if self.sparse:
                        fields.append(None)  # sparse layouts are variable: not needed here
                        continue
                    fields.append(self._field_values(buf, base, rid if rid is not None else 0, i))
                if rid is None:
                    rid = fields[self.id_index]
                for i in with_strings:
                    off = fields[i]
                    if isinstance(off, int) and off:
                        global_pos = prev_records + r * self.record_size + self.storage[i][0] // 8 + off
                        local = global_pos - self._records_total - prev_strings
                        if 0 <= local < s["st_size"]:
                            end = buf.index(b"\0", string_start + local)
                            fields[i] = buf[string_start + local:end].decode("utf-8", "replace")
                        else:
                            fields[i] = ""
                    else:
                        fields[i] = ""
                rec = Record(rid, fields, parents.get(r))
                out[rid] = rec
                yield rec
            for new_id, src_id in copies:
                src = out.get(src_id)
                if src:
                    yield Record(new_id, list(src.fields), src.parent)
            prev_records += s["count"] * self.record_size
            prev_strings += s["st_size"]


def as_float(bits):
    return struct.unpack("<f", struct.pack("<I", bits & 0xFFFFFFFF))[0]
