#!/bin/bash
# Download the dictionary and example-sentence data into data-raw/ (≈ 90 MB download, 200 MB unpacked).
# build-app.sh turns them into the compact files the app ships with (build/dict/*.hcd).
# Behind a proxy? export https_proxy=http://127.0.0.1:7890 (curl honours it).
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p data-raw/tatoeba

fetch() {  # url dest
  if [ -s "$2" ]; then echo "✓ $2"; return; fi
  echo "↓ $1"
  curl -fL --retry 5 --retry-delay 3 --progress-bar -o "$2.part" "$1"
  mv "$2.part" "$2"
}

# ECDICT — English→Chinese dictionary (MIT), https://github.com/skywind3000/ECDICT
fetch https://raw.githubusercontent.com/skywind3000/ECDICT/master/ecdict.csv data-raw/ecdict.csv
fetch https://raw.githubusercontent.com/skywind3000/ECDICT/master/LICENSE data-raw/LICENSE.ECDICT

# Tatoeba — English/Mandarin sentence pairs (CC BY 2.0 FR), https://tatoeba.org
T=https://downloads.tatoeba.org/exports/per_language
fetch $T/eng/eng_sentences.tsv.bz2 data-raw/tatoeba/eng_sentences.tsv.bz2
fetch $T/cmn/cmn_sentences.tsv.bz2 data-raw/tatoeba/cmn_sentences.tsv.bz2
fetch $T/eng/eng-cmn_links.tsv.bz2 data-raw/tatoeba/eng-cmn_links.tsv.bz2
for f in data-raw/tatoeba/*.bz2; do [ -s "${f%.bz2}" ] || bunzip2 -kf "$f"; done

echo "done — now run scripts/build-app.sh"
