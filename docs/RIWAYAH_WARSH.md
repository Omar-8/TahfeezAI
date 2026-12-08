# Adding Warsh 'an Nafi' — sources and plan

Status (2026-12-08, branch `riwayah-warsh`): phase 1 in Ayah mode. Rights:
the owner chose to use the best available source while KFGQPC's own
confirmation is outstanding (recorded in `THIRD_PARTY_RESOURCES.md`).

## What a second riwayah touches

| Layer | Hafs today | Warsh needs |
|---|---|---|
| Text | Tanzil Uthmani (verified at import) | A verified Warsh text; Tanzil has none |
| Numbering | 6,236 ayahs | 6,214 (Madani counting); a Hafs↔Warsh ayah map for translations, tafsir, wbw, bookmarks, progress, khatmah |
| Mushaf pages | `assets/quran/mushaf/kfgqpc_v2.json`, 604 | Its own layout (KFGQPC Warsh: 604 pages, 15 lines; Moroccan Muhammadi: 638) and a font with Warsh marks (Arabic Extended-B) |
| Audio | Hafs reciters + timings | Warsh reciters, rights, timings |
| Tajweed colours | `tajweed.json` (Hafs) | Warsh rules (badal, taqlil, imalah, tashil, silat al-mim) or off |
| Recitation AI | `phonetic_reference_hafs.json`, v3.7 Hafs-only | Warsh phonetic reference; model sounds (taqlil, imalah, eased hamza); Warsh training data |

## Candidate sources (checked 2026-12-08)

None clearly allows offline redistribution inside the app on its own terms.

1. **KFGQPC Warsh text + font** (King Fahd Complex; mirrored in
   github.com/thetruetruth/quran-data-kfgqpc, v10, and used by
   github.com/quran-ws/quran-text `data/mushaf/warsh.json`, UthmanicWarsh v3.0).
   The Complex's copyright page (dm.qurancomplex.gov.sa/copyright-2/) is read
   by others as allowing free use in websites and software; quran-ws's
   maintainer says they have no separate confirmation about redistribution
   (issue #58). The mirror repo states no licence. The Hafs font was not
   added in 2026-10 because its notice forbids reproduction without written
   approval — the Warsh font's notice needs the same check.
2. **QUL (Tarteel) Warsh word-by-word script (resource 582) + Warsh V4
   layout** — layout requested in TarteelAI/quranic-universal-library#1014,
   open, no maintainer answer; QUL resources list no copyright information.
   A commenter published the 604 pages' first words (pages 86, 318, 355, 356
   start mid-ayah), matching quran-meta's Warsh page list.
3. **Moroccan Muhammadi mushaf** (github.com/smartmaker-devs/nuralhifz-data):
   verse JSON CC BY 4.0, 638 pages, 6,214 ayahs, Ministry of Habous text;
   page images not licensed ("contact mushaf.ma for commercial licensing").
   The Ministry's own rights over the text are not addressed.
4. **risan/quran-json Warsh** (mirrored by iptvchecker/content-quran-json):
   CC BY-SA 4.0 for the packaging, KFGQPC editions underneath, upstream
   terms left to the publisher; has `number_in_hafs` mappings.

## Built (phase 1)

- **Source:** quran-ws/quran-text (KFGQPC UthmanicWarsh v3.0, vendored in
  `tool/quran_data/sources/quran-ws/`). Its words carry a number shared across
  riwayat; its Hafs words split as the app's Tanzil words do in every ayah but
  15:7, so each app word gets its Warsh word.
- **Asset:** `tool/quran_data/build_warsh.py` → `assets/quran/riwayat/warsh.json`:
  per app (Hafs) ayah, each word's Warsh text (marks re-attached), the Warsh
  number of the ayah its first word is in, and the words after which Warsh
  ayahs end. Warsh has no word for 40:26 «أَوْ» and 57:24 «هُوَ» (15:7 «مَا» is
  in «لَّوۡمَا»). Font `assets/fonts/UthmanicWarsh-v-3.0.ttf`, loaded lazily.
- **App:** `lib/quran/application/riwayah.dart` (the choice, saved; the text).
  Chosen in the Mushaf appearance sheet. With Warsh: the reader stays in Ayah
  mode (the printed pages are Hafs's; the mode toggle is hidden); each card
  shows the Warsh words in the Warsh font, ﴿n﴾ where a Warsh ayah ends, and
  its Warsh reference ("2:1", "1:6–7"); tajweed colours and transliteration
  (Hafs's) are not shown; recitation checking is off
  (`liveRecognitionEnabledProvider`).
- **Still Hafs under Warsh:** the ayah sheet, share, search, word sheets,
  Daily ayah, audio, translations (by Hafs ayah), bookmarks and progress
  (keyed by Hafs ayah).

## Next

- Warsh in the ayah sheet and share; Warsh reciters (everyayah) with timings.
- Warsh printed pages: quran-ws has pages and lines (604, 15 lines,
  reconstructed; 6,210/6,214 ayahs agree with KFGQPC's own layout file) — a
  text renderer, since the engine's pages are Hafs vectors.
- Recitation checking for Warsh (phase 2 below).

## Plan (original)

1. Ask KFGQPC in writing for permission to bundle the Warsh Uthmanic text,
   font and page layout offline in a free app (the owner sends it). Their
   answer decides source 1/2; otherwise ask the Moroccan Ministry (source 3).
2. Phase 1, after permission: a riwayah setting; Warsh as its own immutable
   dataset behind the Quran repository, with integrity checks; the ayah map;
   Warsh mushaf and Ayah mode; Warsh audio; recitation checking off for
   Warsh ("Hafs only for now").
3. Phase 2: recitation AI for Warsh (phonetic rules, data, model).
