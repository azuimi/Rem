"""Convert ECDICT csv into Rem's memory-mappable dictionary file (.hcd).

Layout (all integers little-endian u32):
  header   magic "HCD1", version=1, count, keysOffset, recsOffset, reserved×3   (32 bytes)
  index    count × (keyOff, recOff)        sorted by key bytes (lowercased UTF-8)
  keys     NUL-terminated keys             (compact: binary search only touches index + keys)
  recs     NUL-terminated records, fields separated by 0x1F:
           word, phonetic, translation("\\n" = newline), exchange, tag, rank, flags, English definition (optional)
             rank  = ECDICT frq, else bnc (0 = unknown)
             flags = "q" if the word is a "real" word (ranked, Collins/Oxford, or exam tag)
Inflected forms listed only in another entry's `exchange` field are added as entries with
empty translation and exchange "0:<lemma>/1:<types>".

usage: python -I build_dict.py ecdict.csv out.hcd
"""
import csv
import struct
import sys

src, out = sys.argv[1], sys.argv[2]

entries = []          # (key_bytes, word, record_bytes)
headwords = set()
forms = {}            # form -> (lemma, set(types))
for r in csv.DictReader(open(src, encoding="utf-8")):
    word = r["word"].strip()
    tr = r["translation"].strip().replace("\\n", "\n").replace("\\r", "")
    if not word or not tr or "\x00" in word or "\x1f" in tr:
        continue
    rank = int(r["frq"] or 0) or int(r["bnc"] or 0)
    q = "q" if (rank or r["collins"].strip() or r["oxford"].strip() or r["tag"].strip()) else ""
    exch = r["exchange"].strip()
    fields = [word, r["phonetic"].strip(), tr, exch, r["tag"].strip(), str(rank), q]
    definition = r["definition"].replace("\\n", "\n").replace("\\r", "").strip()
    if definition and "\x00" not in definition and "\x1f" not in definition:
        fields.append(definition)
    key = word.lower()
    headwords.add(key)
    entries.append((key.encode(), word, "\x1f".join(fields).encode()))
    lemma_self = any(p.startswith("0:") for p in exch.split("/"))
    if not lemma_self:
        for part in exch.split("/"):
            if ":" in part:
                t, f = part.split(":", 1)
                f = f.strip()
                if t in "pdi3rts" and f and f.lower() != key:
                    forms.setdefault(f.lower(), (key, set()))[1].add(t)

added = 0
for f, (lemma, types) in forms.items():
    if f in headwords:
        continue
    fields = [f, "", "", f"0:{lemma}/1:{''.join(sorted(types))}", "", "0", ""]
    entries.append((f.encode(), f, "\x1f".join(fields).encode()))
    added += 1

entries.sort(key=lambda e: (e[0], e[1]))
count = len(entries)
keys_blob, recs_blob, index = bytearray(), bytearray(), bytearray()
for k, _, rec in entries:
    index += struct.pack("<II", len(keys_blob), len(recs_blob))
    keys_blob += k + b"\x00"
    recs_blob += rec + b"\x00"

header_size = 32
keys_off = header_size + len(index)
recs_off = keys_off + len(keys_blob)
with open(out, "wb") as fh:
    fh.write(b"HCD1" + struct.pack("<IIII", 1, count, keys_off, recs_off) + b"\x00" * 12)
    fh.write(index)
    fh.write(keys_blob)
    fh.write(recs_blob)

total = recs_off + len(recs_blob)
print(f"entries {count} (forms added {added})  index {len(index)/1e6:.1f}MB  keys {len(keys_blob)/1e6:.1f}MB  "
      f"records {len(recs_blob)/1e6:.1f}MB  total {total/1e6:.1f}MB")
