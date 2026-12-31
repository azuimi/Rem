#!/bin/bash
# Build Rem.app (release) and sign it with a stable local identity (see setup-signing.sh).
#   scripts/build-app.sh               build, install to ~/Applications, (re)launch
#   scripts/build-app.sh --no-run      build + install, don't launch
#   scripts/build-app.sh --no-install  only build build/Rem.app
#   add --universal                    Apple silicon + Intel in one binary (used for releases)
set -euo pipefail
cd "$(dirname "$0")/.."

IDENTITY="Rem Local Dev"
APP=build/Rem.app
DEST="$HOME/Applications/Rem.app"
RUN=1; INSTALL=1; ARCHS=()
for a in "$@"; do
  case "$a" in
    --no-run) RUN=0 ;;
    --no-install) INSTALL=0; RUN=0 ;;
    --universal) ARCHS=(--arch arm64 --arch x86_64) ;;
    *) echo "unknown option $a"; exit 2 ;;
  esac
done

# dictionary + example sentences (from data-raw/, see fetch-data.sh)
if [ tools/build_dict.py -nt build/dict/ecdict.hcd ] || [ data-raw/ecdict.csv -nt build/dict/ecdict.hcd ] || [ ! -f build/dict/examples.hcd ]; then
  [ -f data-raw/ecdict.csv ] && [ -d data-raw/tatoeba ] || { echo "missing data: run scripts/fetch-data.sh first"; exit 1; }
  mkdir -p build/dict
  if [ tools/build_dict.py -nt build/dict/ecdict.hcd ] || [ data-raw/ecdict.csv -nt build/dict/ecdict.hcd ]; then
    python3 -I tools/build_dict.py data-raw/ecdict.csv build/dict/ecdict.hcd.tmp
    mv build/dict/ecdict.hcd.tmp build/dict/ecdict.hcd
  fi
  [ -f build/dict/examples.hcd ] || python3 -I tools/build_examples.py data-raw/ecdict.csv data-raw/tatoeba build/dict/examples.hcd
fi

swift build -c release --product Rem ${ARCHS[@]+"${ARCHS[@]}"}
BIN="$(swift build -c release --show-bin-path ${ARCHS[@]+"${ARCHS[@]}"})/Rem"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/pdfbridge"
cp "$BIN" "$APP/Contents/MacOS/Rem"
strip -x "$APP/Contents/MacOS/Rem"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp build/dict/ecdict.hcd build/dict/examples.hcd "$APP/Contents/Resources/"
cp Resources/THIRD_PARTY_NOTICES.txt Resources/AppIcon.icns Resources/StatusIcon.png Resources/StatusIcon@2x.png \
   "$APP/Contents/Resources/"
cp Resources/pdfbridge/rem_pdf.py Resources/pdfbridge/sitecustomize.py Resources/pdfbridge/LICENSE \
   "$APP/Contents/Resources/pdfbridge/" 2>/dev/null || \
cp Resources/pdfbridge/rem_pdf.py Resources/pdfbridge/sitecustomize.py "$APP/Contents/Resources/pdfbridge/"

security unlock-keychain -p rem-dev rem-dev.keychain 2>/dev/null || scripts/setup-signing.sh >/dev/null
codesign --force --sign "$IDENTITY" --timestamp=none "$APP"
codesign --verify --strict "$APP"
echo "built $APP ($(du -sh "$APP" | cut -f1); $(lipo -archs "$APP/Contents/MacOS/Rem"))"

if [ $INSTALL = 1 ]; then
  pkill -x Rem 2>/dev/null && sleep 0.5 || true
  mkdir -p "$HOME/Applications"
  rm -rf "$DEST"
  ditto "$APP" "$DEST"
  echo "installed $DEST"
  if [ $RUN = 1 ]; then open "$DEST"; fi
fi
