import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tahfeez_ai/features/mushaf/data/warsh/warsh_mushaf_backend.dart';
import 'package:tahfeez_ai/features/mushaf/presentation/mushaf_token_hit_rect.dart';
import 'package:tahfeez_ai/quran/application/riwayah.dart';
import 'package:tahfeez_ai/quran/application/warsh_pages.dart';
import 'package:tahfeez_ai/quran/data/import/quran_dataset_importer.dart';
import 'package:tahfeez_ai/quran/data/quran_database.dart';
import 'package:tahfeez_ai/quran/data/repositories/warsh_paged_quran_repository.dart';
import 'package:tahfeez_ai/quran/domain/models/mushaf_models.dart';

import '../../../quran/quran_test_fixtures.dart';

/// The Warsh pages (assets/quran/riwayat/warsh_pages.json), drawn and paged.
void main() {
  late WarshPages pages;

  setUpAll(() {
    pages = WarshPages.parse(
      File('assets/quran/riwayat/warsh_pages.json').readAsStringSync(),
    );
  });

  test(
    "604 pages; each app ayah's page, juz and hizb as Warsh breaks them",
    () {
      expect(pages.pageCount, 604);
      expect(pages.ayahPages.length, 6236);
      expect(pages.ayahPages[2001], 2);
      expect(pages.ayahPages[2006], 3);
      expect(pages.ayahPages[3001], 50);
      expect(pages.juzOf(21), 1);
      expect(pages.juzOf(22), 2);
      expect(pages.hizbsOf(11), [2]);
    },
  );

  test("page 1: Al-Fatihah's header, then its words; the page's ayahs "
      'reported as the app numbers them', () {
    final page = WarshMushafPage(1, pages);
    expect(page.slots.first, isA<WarshSurahHeader>());
    expect(page.slots.whereType<WarshBasmalah>(), isEmpty);
    expect(page.wordRefs.first, (ayahId: 1001, wordIndex: 0));
    // 1:1 (the basmalah) and 1:2: four words each.
    expect(page.ayahWordBoundaries.take(2), [4, 8]);
    expect(page.ayahWordBoundaries.last, page.wordCount);
    expect(page.verseSpan!.last, (chapterNo: 1, verseNo: 7));
    // Warsh's numbers: not the basmalah; 1 after «ٱلْعَٰلَمِينَ».
    expect(page.words[3].ayahEnd, isNull);
    expect(page.words[7].ayahEnd, 1);
    page.dispose();
  });

  testWidgets('drawn: hidden words, taps on words and on the header', (
    tester,
  ) async {
    final page = WarshMushafPage(604, pages);
    addTearDown(page.dispose);
    MushafTokenHitRect? word, header;
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: SizedBox(
            width: 400,
            height: 700,
            child: page.buildView(
              ink: Colors.black,
              paper: Colors.white,
              onWordHit: (hit) => word = hit,
              onDecorationHit: (hit) => header = hit,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byKey(const ValueKey('warsh-header-112')), findsOneWidget);
    expect(find.byKey(const ValueKey('warsh-header-114')), findsOneWidget);
    expect(find.byKey(const ValueKey('warsh-ayah-end-114:6')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('warsh-word-0')));
    expect(word?.canonicalAyahId, 112001);
    expect(word?.canonicalWordIndex, 0);
    await tester.tap(find.byKey(const ValueKey('warsh-header-113')));
    expect(header?.surahBanner, 113);

    Color? inkOf(int i) => tester
        .widget<Text>(
          find.descendant(
            of: find.byKey(ValueKey('warsh-word-$i')),
            matching: find.byType(Text),
          ),
        )
        .style
        ?.color;
    page.setMemorizationMask(hidden: true, revealedWords: 2);
    await tester.pump();
    expect(inkOf(1), Colors.black);
    expect(inkOf(2), Colors.transparent);
    page.setWordHighlights([(word: 1, color: Colors.red, ink: true)]);
    await tester.pump();
    expect(inkOf(1), Colors.red);
    expect(page.wordRectOnScreen(page.wordRefs[0]), isNotNull);
  });

  test('the repository: Warsh pages, their lines and tokens', () async {
    final db = QuranDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final repository = WarshPagedQuranRepository(db, () async => pages);
    expect(await repository.getPageForAyah(mushafId: 1, ayahId: 2006), 3);
    expect(await repository.getJuzForPage(mushafId: 1, pageNumber: 22), 2);
    final lines = await repository.getPageLines(mushafId: 1, pageNumber: 2);
    expect(lines.length, 8);
    expect(lines[0].lineType, MushafLineType.surahHeader);
    expect(lines[0].surahNo, 2);
    expect(lines[1].lineType, MushafLineType.bismillah);
    final tokens = await repository.getPageTokens(mushafId: 1, pageNumber: 2);
    expect(tokens.first.canonicalAyahId, 2001);
    expect(tokens.first.sourceTokenId, lines[2].firstTokenId);
    expect(tokens.last.sourceTokenId, lines.last.lastTokenId);
  });

  test("the repository: an ayah's words in Warsh's text, without the words "
      'Warsh does not have', () async {
    final db = QuranDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    await const QuranDatasetImporter().import(db, buildValidSyntheticPayload());
    final repository = WarshPagedQuranRepository(
      db,
      () async => pages,
      text: () async => const RiwayahText(
        riwayah: Riwayah.warsh,
        fontFamily: warshFontFamily,
        ayahs: {
          1002: RiwayahAyah(words: ['وَرْشٌ', ''], first: 1, ends: [0]),
        },
      ),
    );
    final words = await repository.getWordsForAyah(
      1002,
      scriptCode: testScriptCode,
    );
    expect([for (final w in words) (w.wordIndex, w.text)], [(0, 'وَرْشٌ')]);
  });
}
