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

## Built

- **Source:** quran-ws/quran-text (KFGQPC UthmanicWarsh v3.0, vendored in
  `tool/quran_data/sources/quran-ws/`). Its words carry a number shared across
  riwayat; its Hafs words split as the app's Tanzil words do in every ayah but
  15:7, so each app word gets its Warsh word.
- **Assets** (`tool/quran_data/build_warsh.py`, which fails on any
  misalignment):
  - `assets/quran/riwayat/warsh.json`: per app (Hafs) ayah, each word's Warsh
    text (marks re-attached), the Warsh number of the ayah its first word is
    in, and the words after which Warsh ayahs end. Warsh has no word for 40:26
    «أَوْ» and 57:24 «هُوَ» (15:7 «مَا» is in «لَّوۡمَا»).
  - `assets/quran/riwayat/warsh_pages.json`: the 604 Warsh pages' 15 slots
    (surah header, basmalah, lines of words as app word refs with Warsh ayah
    ends) from quran-ws's page breaks (read from the release) and line breaks
    (reconstructed; 6,210/6,214 ayahs agree with KFGQPC's own layout file);
    each app ayah's Warsh page; juz and hizb start pages.
  - The Complex's Warsh font (`assets/fonts/UthmanicWarsh-v-3.0.ttf`, lazy)
    and its Warsh ayah marker and surah-header frame (quran-ws/quran-assets).
- **The choice:** `lib/quran/application/riwayah.dart`, saved, in the Mushaf
  appearance sheet.
- **Printed pages:** no engine (`.qvp`) pages exist for Warsh, so
  `WarshMushafBackend` (`lib/features/mushaf/data/warsh/`) draws each page from
  its lines in the Warsh font (justified; a short last line centred) behind the
  engine's page interface: hide mode, highlights, passages, taps, the word
  pop-up's position. It reports the app's word refs and (Hafs) ayah
  boundaries, so Ayah mode's cards, translations, bookmarks and progress work
  as before.
- **Paging:** `WarshPagedQuranRepository` (active with Warsh) answers which
  page an ayah is on, a page's lines/tokens (its title, its translations), its
  juz and hizbs from the Warsh layout, and serves Warsh's text for every ayah
  (`getWordsForAyah`, `getVerseRangeWithWords`): the ayah sheet, sharing,
  bookmarks, search results, Test me, word sheets. Their font:
  `quranTextFontProvider` (Warsh's under Warsh).
- **Numbers:** Warsh's on the pages, Ayah mode's cards, the ayah sheet, the
  share card and search results.
- **Recitation under Warsh: tracking only** (owner, 2026-12-08;
  `recitationTrackingOnlyProvider`). Recite, Loop and Follow along follow
  the reciter over the app's (Hafs) words, but judge nothing: the applied
  Hifz settings have no mistake marks, alerts, hints or holds (the saved
  ones, Hafs's, untouched); a loop or Follow along turn never stops for a
  mistake; no grades are saved, so no results sheet and no tips. Choosing
  another riwayah ends a running recitation.
- **Off with Warsh:** tajweed colours and transliteration (Hafs's).
- **Hafs whatever the riwayah** (`hafsQuranRepositoryProvider`): the home
  screen's daily ayah and widget, the duas, a reference's quick preview,
  and a word's Arabic gloss (matched against Hafs) — not the reader's, and
  drawn in fonts without Warsh's marks.
- **Tests:** `test/app/riwayah_switch_test.dart` (switching three times in
  both modes; every main screen under Warsh; the Hifz settings kept);
  `TAHFEEZ_CRAWL=1 CRAWL_RIWAYAH=warsh flutter test test/app/crawl_test.dart`
  taps every control under Warsh.

## Still Hafs under Warsh / next

- Search matches the app's (Hafs) normalised text: Warsh spellings such as
  «يُومِنُونَ» are found through their Hafs form only.
- Audio and translations by Hafs ayah; no Warsh reciters yet (everyayah has
  some; timings needed).
- Switching riwayah keeps the page number, not the ayah (pages are close).
- Recitation checking for Warsh (phase 2 below); tracking may hesitate
  where Warsh's words differ most («مَلِكِ», ayah breaks, the three words
  Warsh does not have).

## Plan (original)

1. Ask KFGQPC in writing for permission to bundle the Warsh Uthmanic text,
   font and page layout offline in a free app (the owner sends it). Their
   answer decides source 1/2; otherwise ask the Moroccan Ministry (source 3).
2. Phase 1, after permission: a riwayah setting; Warsh as its own immutable
   dataset behind the Quran repository, with integrity checks; the ayah map;
   Warsh mushaf and Ayah mode; Warsh audio; recitation checking off for
   Warsh ("Hafs only for now").
3. Phase 2: recitation AI for Warsh (phonetic rules, data, model).
