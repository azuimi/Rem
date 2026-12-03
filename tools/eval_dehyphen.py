"""Evaluate rules for re-joining words that Edge splits at line ends (Edge deletes the hyphen).

Ground truth comes from the PDF text layer itself:
  H pair: line ends with "xxx-" and next line starts lowercase  -> a word split by hyphenation
          (if both halves are words and the joined form is not, it's a compound like "well-known")
  N pair: line ends with a letter (no hyphen) and next starts lowercase -> a normal space
Edge gives us both cases as "xxx\\r\\nyyy", so the rule must decide join vs space.

usage: python -I eval_dehyphen.py ECDICT_CSV PDF [PDF ...]
"""
import csv
import re
import sys
from collections import Counter

import pymupdf

csv_path, pdfs = sys.argv[1], sys.argv[2:]

# ---- lexicon from ECDICT -------------------------------------------------------------
words: dict[str, int] = {}          # lowercase single word -> rank (0 = unknown)
lemma_of: dict[str, str] = {}
quality: set[str] = set()
for r in csv.DictReader(open(csv_path, encoding="utf-8")):
    w = r["word"].strip()
    if not w.isascii() or not w.replace("'", "").isalpha() or not r["translation"].strip():
        continue
    k = w.lower()
    rank = int(r["frq"] or 0) or int(r["bnc"] or 0)
    words[k] = max(words.get(k, 0), rank) if words.get(k, 0) and rank else (rank or words.get(k, 0))
    if rank or r["collins"] or r["oxford"] or r["tag"]:
        quality.add(k)
    for part in r["exchange"].split("/"):
        if ":" not in part:
            continue
        t, f = part.split(":", 1)
        f = f.strip().lower()
        if t == "0":
            lemma_of[k] = f
        elif f.isalpha():
            words.setdefault(f, 0)
            lemma_of.setdefault(f, k)


def is_word(w: str) -> bool:
    return w.lower() in words


def is_quality(w: str) -> bool:
    k = w.lower()
    return k in quality or lemma_of.get(k, "") in quality


# ---- candidate rules -----------------------------------------------------------------
def r0(a, b):  # dictionary only (what we tested with the macOS spell checker)
    return len(a) >= 2 and len(b) >= 3 and (is_word(a + b) or (not is_word(a) and not is_word(b)))


def r1(a, b):  # if both halves are words, the joined word must be a "real" (ranked/tagged) word
    if len(a) < 2 or len(b) < 3:
        return False
    j = a + b
    if is_word(a) and is_word(b):
        return is_word(j) and is_quality(j)
    return is_word(j) or (not is_word(a) and not is_word(b))


def r2(a, b):  # r1, but junk half-words (no rank/tag) don't count as words
    if len(a) < 2 or len(b) < 3:
        return False
    j = a + b
    qa, qb = is_quality(a), is_quality(b)
    if qa and qb:
        return is_word(j) and is_quality(j)
    return is_word(j) or (not qa and not qb)


PREFIXES = {"pre", "multi", "sub", "super", "non", "un", "re", "dis", "inter", "over", "under", "semi",
            "anti", "micro", "macro", "meta", "hyper", "auto", "post", "mis", "out", "co", "de", "intra", "poly"}


def r3(a, b):  # r1 + common prefixes: "pre|conditioner" joins when the joined form is in the dictionary
    if len(a) >= 2 and len(b) >= 3 and a.lower() in PREFIXES and is_word(a + b):
        return True
    return r1(a, b)


RULES = {"R3 词典+词频+前缀": r3, "R0 词典": r0, "R1 词典+词频": r1, "R2 词典+词频(半词也看词频)": r2}

# ---- collect line pairs from PDFs ----------------------------------------------------
pairs = []  # (kind, a, b, paper)
used = 0
for path in pdfs:
    try:
        doc = pymupdf.open(path)
    except Exception:
        continue
    text_sample = "".join(doc[i].get_text() for i in range(min(3, doc.page_count)))
    if not text_sample or sum(c.isascii() for c in text_sample) / len(text_sample) < 0.97:
        continue  # not an English document
    local = []
    for page in list(doc)[:20]:
        for blk in page.get_text("dict")["blocks"]:
            lines = ["".join(s["text"] for s in l["spans"]).rstrip() for l in blk.get("lines", [])]
            for a, c in zip(lines, lines[1:]):
                m2 = re.match(r"([a-z]+)", c.lstrip())
                if not m2:
                    continue
                m1 = re.search(r"(?<![A-Za-z])([A-Za-z]+)-$", a)
                if m1:
                    local.append(("H", m1.group(1), m2.group(1)))
                    continue
                m1 = re.search(r"(?<![A-Za-z\-])([A-Za-z]+)$", a)
                if m1:
                    local.append(("N", m1.group(1), m2.group(1)))
    if sum(1 for p in local if p[0] == "H") < 20:
        continue  # few hyphenated line ends: probably not a justified paper layout
    used += 1
    pairs += [(k, a, b, used) for k, a, b in local]

print(f"papers used: {used}   H pairs: {sum(p[0]=='H' for p in pairs)}   N pairs: {sum(p[0]=='N' for p in pairs)}")

for name, rule in RULES.items():
    c = Counter()
    ex = {"split_missed": Counter(), "false_join": Counter()}
    for kind, a, b, _ in pairs:
        join = rule(a, b)
        if kind == "H":
            compound = (not is_word(a + b)) and is_word(a) and is_word(b)
            if compound:
                c["H compound (space is fine)"] += 1
            elif join:
                c["H split ✓ joined"] += 1
            else:
                c["H split ✗ left apart"] += 1
                ex["split_missed"][f"{a}|{b}"] += 1
        else:
            if join:
                c["N ✗ wrongly joined"] += 1
                ex["false_join"][f"{a}|{b}"] += 1
            else:
                c["N ✓ space"] += 1
    total_err = c["H split ✗ left apart"] + c["N ✗ wrongly joined"]
    print(f"\n== {name}: errors {total_err} / {len(pairs)} = {total_err/len(pairs):.2%}")
    for k in sorted(c):
        print(f"   {k:28s} {c[k]}")
    for k, v in ex.items():
        print(f"   {k}: " + "  ".join(f"{w}×{n}" if n > 1 else w for w, n in v.most_common(18)))
