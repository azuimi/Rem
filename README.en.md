<div align="center">

<img src="docs/images/icon.png" width="128" alt="Rem">

# Rem

**Select English text. Press ⌘D.**
Words come from an offline dictionary, sentences from DeepSeek, and whole papers become bilingual PDFs.

Native macOS menu-bar app · ~15 MB resident memory · popup in under 0.1 s, first translated token in 0.2–0.5 s

[![Release](https://img.shields.io/github/v/release/azuimi/Rem)](https://github.com/azuimi/Rem/releases/latest)
![macOS 13+](https://img.shields.io/badge/macOS-13%2B-black?logo=apple)
![Swift](https://img.shields.io/badge/Swift-5.10-F05138?logo=swift&logoColor=white)
![Apple silicon & Intel](https://img.shields.io/badge/Apple%20silicon%20%26%20Intel-universal-6E56CF)
![License: AGPL-3.0](https://img.shields.io/badge/License-AGPL--3.0-blue)

[Download](https://github.com/azuimi/Rem/releases/latest) · [Build from source](#build-from-source) · [Architecture](#architecture)

[中文](README.md) · **English**

</div>

---

> Rem is made for Chinese speakers reading English: translations, dictionary definitions and the app's interface are in Simplified Chinese.

## The problem it solves

Open a paper as a PDF in a browser (especially Microsoft Edge), select a paragraph and copy it. What you actually get is this:

```
The rising cost of computational and engineering expen⏎
ditures associated with training massive Deep Neural Net⏎
works (DNN) models has reached unprecedented levels⏎
[17,53,55,56]. …
```

Every line ends with a hard break, **the hyphens at line ends are gone** (`expen⏎ditures`, `Net⏎works`), and citation numbers sit in the middle of the sentence. Most selection translators send this straight to the model, and the translation suffers.

Rem repairs the text first: it joins the lines, uses the dictionary to decide whether two fragments were one word, and removes citation markers. The word-rejoining rule was evaluated on 32,000 line breaks from 74 papers: **0.59% error rate**.

## Features

<table>
<tr>
<td width="50%"><img src="docs/images/popup-sentence.png" alt="Translating a sentence"></td>
<td width="50%"><img src="docs/images/popup-word.png" alt="Looking up a word"></td>
</tr>
<tr>
<td><b>Sentences and paragraphs</b>: cleaned, then translated by DeepSeek and shown as it streams. One click explains the paragraph's <b>technical terms</b>.</td>
<td><b>Single words</b>: instant and free from the offline dictionary, with Chinese and English definitions, phonetics, pronunciation, parts of speech, word forms, exam tags and real example sentences.</td>
</tr>
</table>

<img src="docs/images/click-word.png" width="520" alt="Clicking a word in the original text">

**Click any word in the original**: while a sentence is translated, every English word in the original text is clickable and opens its dictionary entry. Both cards show English definitions below the Chinese meanings when available. Hover over a word in a definition to underline it, click to look it up, and use the back arrow to return to the previous word.

- **Global hotkey**: ⌘D by default, configurable. Works in any app: Edge, Chrome, Preview, Zotero, Terminal…
- **Popup**: native Liquid Glass on macOS 26+ (frosted blur on older systems). It never takes focus away from the app you're reading in, so your selection stays. Esc or a click elsewhere closes it; 📌 pins it.
- **Whole-PDF translation**: drop in a paper. Formulas, figures and tables stay as they are, and you get a side-by-side bilingual version and a translation-only version. Real progress and a cost estimate are shown, and it runs in the background.
- **Editable prompts**: the system prompt, temperature and output length of each of the three tasks (translation, term explanation, AI examples) can be changed. You can preview the exact request and try it out directly.
- **Transparent cost**: today's and total spending, computed from DeepSeek's official prices (peak and off-peak).

<table>
<tr>
<td width="50%"><img src="docs/images/panel-general.png" alt="Main panel: General"></td>
<td width="50%"><img src="docs/images/panel-prompts.png" alt="Main panel: Prompts"></td>
</tr>
<tr>
<td width="50%"><img src="docs/images/panel-pdf.png" alt="Main panel: PDF translation"></td>
<td width="50%"><img src="docs/images/panel-about.png" alt="Main panel: About"></td>
</tr>
</table>

## Install

**Upgrading**: Quit Rem, download the latest DMG, replace Rem in its original location, then reopen it.

1. Download `Rem-x.y.z.dmg` from [Releases](https://github.com/azuimi/Rem/releases/latest), open it and drag Rem into Applications. One build runs on both Apple silicon and Intel Macs.
2. **First launch**: Rem is a personal open-source project and isn't notarized by Apple (that needs a paid developer account), so macOS blocks the first launch once:
   - double-click Rem and click "Done" when macOS says it can't be opened;
   - open System Settings → Privacy & Security, click "Open Anyway" next to Rem at the bottom, and confirm with your password;
   - or, in Terminal: `xattr -dr com.apple.quarantine /Applications/Rem.app`
3. **Allow Accessibility**: when prompted, enable Rem in System Settings → Privacy & Security → Accessibility. Rem needs it to read the selected text.
4. **Add your DeepSeek API key**: create one at [platform.deepseek.com](https://platform.deepseek.com/api_keys) and paste it into the main panel's General page. The key is stored only in your macOS keychain.
5. (Optional) **PDF translation engine**:

   ```bash
   brew install uv               # if you don't have uv yet
   uv tool install pdf2zh-next
   ```

   The first PDF translation downloads about 340 MB of layout-detection models and fonts.

## Usage

| You select | Rem does | Cost |
|---|---|---|
| One English word | Offline dictionary + example sentences; "AI 翻译" / "AI 例句" on demand | free |
| A 2–4 word phrase | The dictionary entry if there is one, plus a model translation | ~¥0.0003 |
| A sentence or paragraph | Cleaned and translated by the model; "术语解释" (terms) on demand | ~¥0.0003–0.001 each |
| A whole PDF | Main panel → PDF 翻译 | ~¥0.25 for an 18-page paper (with glossary) / ¥0.14 without |

> Off-peak prices for DeepSeek V4.1 Flash with thinking off (¥1 ≈ US$0.14). Peak hours (weekdays 09–12 and 14–18 Beijing time) cost twice as much.

Click the cat in the menu bar → "打开主面板" (main panel):

- **通用 (General)**: hotkey, model (V4.1 Flash / V4 Pro), deep thinking, API key, selection options, launch at login
- **提示词 (Prompts)**: edit system prompts and parameters, preview the request, run a test
- **PDF 翻译 (PDF)**: drop a file, choose pages and output, watch progress, open recent results
- **关于 (About)**: recognition rules, text-cleaning rules, a sandbox to try them, runtime status

## Privacy

- Selected text is sent **only to DeepSeek** (api.deepseek.com) to be translated. Rem has no server and no analytics.
- The API key lives in the macOS keychain and only Rem can read it. For PDF translation it is passed to the engine through an environment variable, never on a command line.
- Reading the selection may simulate ⌘C. Rem backs up the clipboard first (every item and format, images included) and restores it right after.
- The debug log is off by default. When on, it records timings and token counts only, never your text.

## Build from source

Requirements: macOS 13+, Xcode 16+ (Swift 5.10+), Python 3.

```bash
git clone https://github.com/azuimi/Rem.git
cd Rem
scripts/fetch-data.sh        # download the ECDICT dictionary and Tatoeba sentences (~90 MB)
scripts/setup-signing.sh     # once: a local self-signed code-signing identity in its own keychain
scripts/build-app.sh         # build, install to ~/Applications and launch
swift test                   # 17 unit tests
```

Signing every build with the same self-signed identity lets macOS recognize rebuilt versions as the same app, so the Accessibility permission and keychain access survive rebuilds. `scripts/package-release.sh` builds the universal (Apple silicon + Intel) DMG installer; it needs `uv` to run dmgbuild.

## Architecture

```
                 ┌──────────────── Rem.app (Swift, ~15 MB resident) ───────────────┐
 select + ⌘D ──▶ │ hotkey → read selection → clean → word / phrase / sentence?      │
                 │              ├─ word     → memory-mapped dictionary + examples   │
                 │              └─ sentence → DeepSeek (streaming) → glass popup    │
 menu bar ─────▶ │ SwiftUI main panel (built when opened, released when closed)     │
                 └──────────────────────────┬──────────────────────────────────────┘
                                            │ only while translating a PDF
                                            ▼
                       Python subprocess: pdf2zh_next / BabelDOC
               (layout detection + DeepSeek; progress as JSON lines; exits when done)
```

| Part | Technology |
|---|---|
| Popup | AppKit non-activating panel; the system `NSGlassEffectView` (Liquid Glass), created at runtime |
| Main panel | SwiftUI |
| Global hotkey | Carbon `RegisterEventHotKey`: no extra permission, zero CPU while idle |
| Reading the selection | Accessibility (`AXSelectedText`) first; apps that don't expose it (e.g. Edge's PDF viewer) get a simulated ⌘C with a full clipboard backup and restore |
| Text cleaning | Join line breaks, rejoin split words (dictionary + word frequency + common prefixes), normalize special characters, strip citation markers |
| Dictionary | ECDICT, 770k entries, in a custom binary format: memory-mapped, binary search, ~7 µs per lookup |
| Examples | 73k English–Chinese sentence pairs from Tatoeba, indexed by lemma (3.4 MB) |
| Networking | Own HTTPS and streaming parser on Network.framework: tries each DeepSeek server address with full certificate checks, starts connecting the moment the hotkey is pressed (in parallel with reading the selection), and reuses connections |
| PDF | [pdf2zh_next](https://github.com/PDFMathTranslate/PDFMathTranslate-next) (BabelDOC) as an external engine, driven by a small Python bridge that reports progress as JSON |

```
Sources/RemCore/   pure logic with unit tests: TextCleaner, EcDict (dictionary / examples), HTTP + streaming parsers, pricing, prompts and rules
Sources/Rem/       the app: AppDelegate, SelectionGrabber, DeepSeekClient, ResultPanel, WordTextView, MainPanel, PDFTranslator …
Resources/         icons, Info.plist, PDF bridge (pdfbridge/), third-party notices
tools/             data and icon generators, word-rejoining evaluation (eval_dehyphen.py)
scripts/           fetch-data / setup-signing / build-app / package-release
```

## Performance

Measured on an M1 MacBook Air (8 GB RAM):

| Metric | Result |
|---|---|
| Resident memory | ~12–20 MB (before / after warm-up) |
| Hotkey → popup visible | 0.05–0.15 s |
| Hotkey → first translated token | 0.2–0.5 s |
| One dictionary lookup | ~7 µs |
| Executable / whole app | ~1.8 MB / 83 MB (76 MB for the dictionary) |

## TODO

- [ ] Windows version
- [ ] Text recognition for scanned PDFs
- [ ] More model providers
- [ ] Apple notarization (needs an Apple Developer account)

## Credits and license

- Dictionary: [ECDICT](https://github.com/skywind3000/ECDICT) (MIT)
- Example sentences: [Tatoeba](https://tatoeba.org) (CC BY 2.0 FR), Chinese converted to simplified characters
- PDF engine: [PDFMathTranslate-next](https://github.com/PDFMathTranslate/PDFMathTranslate-next) / [BabelDOC](https://github.com/funstory-ai/BabelDOC) (AGPL-3.0, installed separately, not distributed with Rem)
- Translation model: [DeepSeek](https://www.deepseek.com)

Rem is open source under the [GNU AGPL-3.0](LICENSE). Third-party data licenses are listed in [`Resources/THIRD_PARTY_NOTICES.txt`](Resources/THIRD_PARTY_NOTICES.txt).
