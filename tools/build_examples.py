"""Build the example-sentence table (English + Chinese) from Tatoeba, keyed by ECDICT lemma.

Tatoeba (https://tatoeba.org, CC BY 2.0 FR) English↔Mandarin sentence pairs. Each English sentence is
tokenized; every token is mapped to its lemma via ECDICT's inflection data ("networks" → network),
and each lemma keeps its 3 best examples (around 10 words long, distinct). Output uses the same
memory-mappable layout as the dictionary (see build_dict.py) with records
  en1 0x1F zh1 0x1F en2 0x1F zh2 ...

usage: python -I build_examples.py ECDICT_CSV TATOEBA_DIR OUT.hcd [EVAL_WORDS_FILE]
"""
import csv
import re
import struct
import sys
from collections import defaultdict

ecdict_csv, tdir, out = sys.argv[1], sys.argv[2], sys.argv[3]
eval_file = sys.argv[4] if len(sys.argv) > 4 else None

# ---- ECDICT: headwords, lemma map, exam tags ----------------------------------------
headwords, lemma_of, tags = set(), {}, {}
for r in csv.DictReader(open(ecdict_csv, encoding="utf-8")):
    w = r["word"].strip().lower()
    if not w or not r["translation"].strip():
        continue
    headwords.add(w)
    tags[w] = r["tag"]
    for part in r["exchange"].split("/"):
        if ":" not in part:
            continue
        t, f = part.split(":", 1)
        f = f.strip().lower()
        if t == "0":
            lemma_of[w] = f
        elif t in "pdi3rts" and f:
            lemma_of.setdefault(f, w)

# ---- Tatoeba pairs --------------------------------------------------------------------
links = defaultdict(list)
for line in open(f"{tdir}/eng-cmn_links.tsv", encoding="utf-8"):
    a, b = line.rstrip("\n").split("\t")
    links[int(a)].append(int(b))
cmn = {}
for line in open(f"{tdir}/cmn_sentences.tsv", encoding="utf-8"):
    i, _, text = line.rstrip("\n").split("\t", 2)
    cmn[int(i)] = text
pairs = []
for line in open(f"{tdir}/eng_sentences.tsv", encoding="utf-8"):
    i, _, text = line.rstrip("\n").split("\t", 2)
    i = int(i)
    if i in links:
        zh = [cmn[j] for j in links[i] if j in cmn]
        if zh and "\x1f" not in text:
            pairs.append((text, min(zh, key=len)))
print(f"English–Chinese pairs: {len(pairs)}")

# Tatoeba's Mandarin mixes traditional and simplified characters: convert once here (macOS ICU),
# so the app doesn't load a transliterator at runtime.
import os
import subprocess
tool = os.path.join(os.path.dirname(os.path.abspath(__file__)), "hant2hans.swift")
try:
    conv = subprocess.run(["xcrun", "swift", tool], input="\n".join(zh.replace("\n", " ") for _, zh in pairs) + "\n",
                          capture_output=True, text=True, check=True).stdout.split("\n")
    if len(conv) >= len(pairs):
        pairs = [(en, conv[i]) for i, (en, _) in enumerate(pairs)]
        print("converted Chinese to simplified")
except (OSError, subprocess.CalledProcessError) as e:
    print(f"warning: traditional→simplified conversion skipped ({e})")

# ---- index by lemma --------------------------------------------------------------------
tok_re = re.compile(r"[A-Za-z]+(?:-[A-Za-z]+)*")
cands = defaultdict(list)
for en, zh in pairs:
    words = tok_re.findall(en)
    n = len(words)
    if n < 3 or n > 25:
        continue
    score = abs(n - 10) + (5 if n < 5 else 0)
    seen = set()
    for w in words:
        k = w.lower()
        lemma = lemma_of.get(k, k)
        for key in {lemma, k}:
            if key in headwords and key not in seen:
                seen.add(key)
                cands[key].append((score, en, zh))

table = {}
for k, lst in cands.items():
    lst.sort(key=lambda x: (x[0], len(x[1])))
    chosen, prefixes = [], set()
    for _, en, zh in lst:
        p = en[:24].lower()
        if p in prefixes:
            continue
        prefixes.add(p)
        chosen.append((en, zh))
        if len(chosen) == 3:
            break
    table[k] = chosen

# ---- coverage --------------------------------------------------------------------------
def coverage(words, label):
    words = [w for w in words if w in headwords]
    if not words:
        return
    hit = sum(1 for w in words if w in table or lemma_of.get(w, w) in table)
    print(f"  {label:34s} {hit}/{len(words)} = {hit/len(words):.0%}")

print("coverage (has ≥1 example):")
for tag, name in [("cet4", "四级词汇"), ("cet6", "六级词汇"), ("ky", "考研词汇"), ("ielts", "雅思词汇"), ("gre", "GRE 词汇")]:
    coverage([w for w, t in tags.items() if tag in t.split()], name)
if eval_file:
    ws = {lemma_of.get(w, w) for w in tok_re.findall(open(eval_file, encoding="utf-8").read().lower()) if len(w) > 3}
    coverage(sorted(ws), "论文里出现的词（>3 字母）")

# ---- write -----------------------------------------------------------------------------
entries = sorted((k.encode(), "\x1f".join(x for p in v for x in p).encode()) for k, v in table.items())
keys_blob, recs_blob, index = bytearray(), bytearray(), bytearray()
for k, rec in entries:
    index += struct.pack("<II", len(keys_blob), len(recs_blob))
    keys_blob += k + b"\x00"
    recs_blob += rec + b"\x00"
keys_off = 32 + len(index)
recs_off = keys_off + len(keys_blob)
with open(out, "wb") as fh:
    fh.write(b"HCD1" + struct.pack("<IIII", 1, len(entries), keys_off, recs_off) + b"\x00" * 12)
    fh.write(index + keys_blob + recs_blob)
print(f"lemmas with examples: {len(entries)}   file {(recs_off + len(recs_blob))/1e6:.1f} MB")
