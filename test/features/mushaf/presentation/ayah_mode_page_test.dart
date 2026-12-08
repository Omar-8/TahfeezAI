import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tahfeez_ai/core/localization/generated/app_localizations.dart';
import 'package:tahfeez_ai/core/core_providers.dart';
import 'package:tahfeez_ai/features/listen/application/quran_audio_player.dart';
import 'package:tahfeez_ai/features/mushaf/application/mushaf_focus_ayah.dart';
import 'package:tahfeez_ai/features/mushaf/application/mushaf_hide_mode.dart';
import 'package:tahfeez_ai/features/quran/application/quran_index_providers.dart';
import 'package:tahfeez_ai/quran/application/recent_quran_location.dart';
import 'package:tahfeez_ai/quran/domain/models/quran_location.dart';
import 'package:tahfeez_ai/features/mushaf/application/mushaf_passages.dart';
import 'package:tahfeez_ai/features/mushaf/application/mushaf_quran_engine_providers.dart';
import 'package:tahfeez_ai/features/mushaf/application/mushaf_word_overlay.dart';
import 'package:tahfeez_ai/features/mushaf/application/reader_mode.dart';
import 'package:tahfeez_ai/features/mushaf/domain/quran_engine/quran_engine_mushaf_backend.dart';
import 'package:tahfeez_ai/features/mushaf/presentation/mushaf_page_view.dart';
import 'package:tahfeez_ai/features/mushaf/presentation/mushaf_token_hit_rect.dart';
import 'package:tahfeez_ai/features/mushaf/presentation/reader_mode_toggle.dart';
import 'package:tahfeez_ai/core/theme/quran_text_style.dart';
import 'package:tahfeez_ai/quran/application/quran_script_code.dart';
import 'package:tahfeez_ai/quran/application/riwayah.dart';
import 'package:tahfeez_ai/quran/application/tafsir_selection_controller.dart';
import 'package:tahfeez_ai/quran/data/import/quran_dataset_importer.dart';
import 'package:tahfeez_ai/quran/data/quran_database.dart';
import 'package:tahfeez_ai/quran/domain/models/quran_refs.dart';
import 'package:tahfeez_ai/quran/quran_providers.dart';

import '../../../quran/quran_test_fixtures.dart';
import '../../../test_helpers/fake_audio_controller.dart';

/// Page 2: ayahs 1:2 and 1:3, two words each (the synthetic dataset's).
class _Page implements QuranEngineMushafPage {
  _Page(this.pageNumber);

  @override
  final int pageNumber;

  @override
  int get wordCount => 4;
  @override
  List<int> get ayahWordBoundaries => const [2, 4];
  @override
  ({VerseRef first, VerseRef last})? get verseSpan =>
      (first: (chapterNo: 1, verseNo: 2), last: (chapterNo: 1, verseNo: 3));
  @override
  List<WordRef> get wordRefs => const [
    (ayahId: 1002, wordIndex: 0),
    (ayahId: 1002, wordIndex: 1),
    (ayahId: 1003, wordIndex: 0),
    (ayahId: 1003, wordIndex: 1),
  ];
  @override
  double get aspectRatio => 0.6;

  @override
  Widget buildView({
    required Color ink,
    required Color paper,
    ValueChanged<MushafTokenHitRect>? onWordHit,
    ValueChanged<MushafTokenHitRect>? onDecorationHit,
    VoidCallback? onEmptyHit,
    ValueChanged<MushafTokenHitRect>? onWordLongHit,
    String? Function(WordRef word)? hoverHint,
  }) => const SizedBox.expand(key: ValueKey('printed-page'));

  @override
  void setWordHighlights(
    List<({int word, Color color, bool ink})> highlights, {
    List<PageBand> bands = const [],
  }) {}
  @override
  void setHiddenWords(Set<int> hidden) {}
  @override
  int highlightWordAt(int wordIndex, {required Color color}) => 0;
  @override
  void setMemorizationMask({required bool hidden, int revealedWords = 0}) {}
  @override
  int highlightWord(WordRef target, {String mode = 'band'}) => 0;
  @override
  int highlightAyah(VerseRef target, {String mode = 'band'}) => 0;
  @override
  void clearHighlights() {}
  @override
  void maskWord(WordRef target, {String mode = 'hide'}) {}
  @override
  void maskAyah(VerseRef target, {String mode = 'hide'}) {}
  @override
  void revealNext([int count = 1]) {}
  @override
  void unmask() {}
  @override
  void dispose() {}
}

class _Backend implements QuranEngineMushafBackend {
  @override
  Future<String> initialize() async => 'fake';
  @override
  Future<QuranEngineMushafPage> loadPage(int pageNumber) async =>
      _Page(pageNumber);
  @override
  void disposePage(QuranEngineMushafPage page) {}
  @override
  Future<void> preloadAround(int pageNumber, {int radius = 1}) async {}
}

/// Only the Arabic under test (no translation database needed).
class _PlainView extends AyahViewPreferencesController {
  @override
  AyahViewPreferences build() =>
      AyahViewPreferences(showTranslation: false, quranFont: _font);
}

var _font = QuranFont.scheherazade;

class _Warsh extends RiwayahController {
  @override
  Riwayah build() => Riwayah.warsh;
}

/// Warsh over the page: 1:2 runs into the next ayah (one Warsh ayah over
/// both), which ends after 1:3's first word; 1:3's last word starts the
/// next.
const _warsh = RiwayahText(
  riwayah: Riwayah.warsh,
  fontFamily: warshFontFamily,
  ayahs: {
    1002: RiwayahAyah(words: ['وَرْشٌ', 'أَوَّلُ'], first: 1, ends: []),
    1003: RiwayahAyah(words: ['ثَانٍ', 'ثَالِثٌ'], first: 1, ends: [0, 1]),
  },
);

class _PassagesOn extends MushafPassagesController {
  @override
  bool build() => true;
}

void main() {
  late ProviderContainer container;

  Future<void> pump(
    WidgetTester tester, {
    ReaderMode mode = ReaderMode.mushaf,
    Color? tint,
    bool current = false,
    FakeAudioController? audio,
    int? focus,
    bool settle = true,
    QuranFont quranFont = QuranFont.scheherazade,
    bool warsh = false,
  }) async {
    _font = quranFont;
    final db = QuranDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    await const QuranDatasetImporter().import(db, buildValidSyntheticPayload());
    container = ProviderContainer(
      overrides: [
        mushafQuranEngineBackendProvider.overrideWith(
          (ref) async => _Backend(),
        ),
        quranDatabaseProvider.overrideWith((ref) => db),
        quranScriptCodeProvider.overrideWith((ref) => testScriptCode),
        ayahViewPreferencesProvider.overrideWith(_PlainView.new),
        if (warsh) ...[
          riwayahProvider.overrideWith(_Warsh.new),
          riwayahTextProvider.overrideWith((ref) async => _warsh),
        ],
        if (audio != null) ...[
          audioControllerProvider.overrideWithValue(audio),
          defaultMushafProvider.overrideWith((ref) async => null),
        ],
        if (tint != null) ...[
          mushafPassagesProvider.overrideWith(_PassagesOn.new),
          passageColorsProvider.overrideWith((ref) async => {1002: tint}),
        ],
      ],
    );
    addTearDown(container.dispose);
    container.read(readerModeProvider);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    // Saved between tests: each sets its own.
    await container.read(readerModeProvider.notifier).set(mode);
    if (focus != null) {
      container.read(mushafFocusAyahProvider.notifier).focus('test', focus);
    }
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            appBar: AppBar(actions: const [ReaderModeToggle()]),
            body: MushafPageView(
              mushafId: 1,
              pageNumber: 2,
              isCurrentPage: current,
            ),
          ),
        ),
      ),
    );
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    if (settle) {
      await tester.pumpAndSettle();
    } else {
      await tester.pump();
      await tester.pump();
    }
  }

  String? inkFamily(WidgetTester tester, int ayahId, int wordIndex) {
    final text = tester.widget<Text>(
      find
          .descendant(
            of: find.byKey(ValueKey('ayah-word-$ayahId:$wordIndex')),
            matching: find.byType(Text),
          )
          .first,
    );
    return text.style?.fontFamily;
  }

  Color? inkOf(WidgetTester tester, int ayahId, int wordIndex) {
    final text = tester.widget<Text>(
      find.descendant(
        of: find.byKey(ValueKey('ayah-word-$ayahId:$wordIndex')),
        matching: find.byType(Text),
      ),
    );
    return text.style?.color;
  }

  testWidgets('Ayah mode: the page ayah by ayah, its words reported as the '
      'printed page reports them', (tester) async {
    await pump(tester, mode: ReaderMode.ayah);
    expect(find.byKey(const ValueKey('printed-page')), findsNothing);
    expect(find.byKey(const ValueKey('ayah-mode-1002')), findsOneWidget);
    expect(find.byKey(const ValueKey('ayah-mode-1003')), findsOneWidget);
    expect(find.text('lafz'), findsNWidgets(2));
    final hide = container.read(mushafHideModeProvider);
    expect(hide.wordCounts[2], 4);
    expect(hide.ayahBoundaries[2], [2, 4]);
  });

  testWidgets('hide mode: the words not yet revealed hidden, in place', (
    tester,
  ) async {
    await pump(tester, mode: ReaderMode.ayah);
    final hide = container.read(mushafHideModeProvider.notifier);
    hide.toggle();
    await tester.pumpAndSettle();
    expect(inkOf(tester, 1002, 0), Colors.transparent);
    hide.revealNextWord(2);
    await tester.pumpAndSettle();
    expect(inkOf(tester, 1002, 0), isNot(Colors.transparent));
    expect(inkOf(tester, 1002, 1), Colors.transparent);
  });

  testWidgets('many words hidden at once change at once; one revealed fades', (
    tester,
  ) async {
    await pump(tester, mode: ReaderMode.ayah);
    final hide = container.read(mushafHideModeProvider.notifier);
    hide.toggle();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(
      inkOf(tester, 1002, 0),
      Colors.transparent,
      reason: 'the whole page hidden: no fade',
    );
    await tester.pumpAndSettle();
    hide.revealNextWord(2);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    final midway = inkOf(tester, 1002, 0)!;
    expect(midway.a, greaterThan(0), reason: 'fading in');
    expect(midway.a, lessThan(1));
    await tester.pumpAndSettle();
  });

  testWidgets("a recitation's marks: recited words inked by how they went", (
    tester,
  ) async {
    await pump(tester, mode: ReaderMode.ayah);
    container
        .read(mushafWordOverlayProvider.notifier)
        .set(
          const MushafWordOverlay(
            first: (ayahId: 1002, wordIndex: 0),
            last: (ayahId: 1003, wordIndex: 1),
            revealed: {
              (ayahId: 1002, wordIndex: 0),
              (ayahId: 1002, wordIndex: 1),
            },
            marks: {
              (ayahId: 1002, wordIndex: 0): MushafWordMark.correct,
              (ayahId: 1002, wordIndex: 1): MushafWordMark.wrong,
            },
          ),
        );
    await tester.pumpAndSettle();
    expect(inkOf(tester, 1002, 0), const Color(0xFF43A047));
    expect(inkOf(tester, 1002, 1), const Color(0xFFD32F2F));
    expect(inkOf(tester, 1003, 0), Colors.transparent, reason: 'not reached');
  });

  testWidgets('the top bar toggles the printed page and Ayah mode', (
    tester,
  ) async {
    await pump(tester);
    expect(find.byKey(const ValueKey('printed-page')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('reader-mode-toggle')));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('ayah-mode-1002')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('reader-mode-toggle')));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('printed-page')), findsOneWidget);
  });

  testWidgets('passage tints: the ayah tinted, not while words of it are '
      'hidden', (tester) async {
    const tint = Color(0x5543A047);
    await pump(tester, mode: ReaderMode.ayah, tint: tint);
    Color? colorOf(int ayahId) {
      final box = tester.widget<AnimatedContainer>(
        find.byKey(ValueKey('ayah-mode-$ayahId')),
      );
      return (box.decoration as BoxDecoration?)?.color;
    }

    expect(colorOf(1002), tint);
    expect(colorOf(1003), Colors.transparent, reason: 'no tint of its own');
    container.read(mushafHideModeProvider.notifier).toggle();
    await tester.pumpAndSettle();
    expect(colorOf(1002), Colors.transparent);
  });

  testWidgets('revealing scrolls to the word shown, even off screen', (
    tester,
  ) async {
    // A short screen: the page's second ayah starts below it.
    tester.view.physicalSize = const Size(400, 260);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await pump(tester, mode: ReaderMode.ayah);
    final hide = container.read(mushafHideModeProvider.notifier);
    hide.toggle();
    await tester.pumpAndSettle();
    final scrollable = tester.state<ScrollableState>(
      find.byType(Scrollable).first,
    );
    expect(scrollable.position.pixels, 0);
    for (var i = 0; i < 4; i++) {
      hide.revealNextWord(2);
      await tester.pumpAndSettle();
    }
    expect(
      scrollable.position.pixels,
      greaterThan(0),
      reason: "scrolled down to 1:3's last word",
    );
    final word = tester.getRect(find.byKey(const ValueKey('ayah-word-1003:1')));
    expect(word.top, greaterThanOrEqualTo(0));
    expect(word.bottom, lessThanOrEqualTo(260));
  });

  void shortScreen(WidgetTester tester) {
    tester.view.physicalSize = const Size(400, 260);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  /// Whether 1:3 is wholly in view, down to its last word.
  bool onScreen(WidgetTester tester, String key) {
    final rect = tester.getRect(find.byKey(ValueKey(key)));
    final last = tester.getRect(find.byKey(const ValueKey('ayah-word-1003:1')));
    return rect.top >= 0 && last.bottom <= 260;
  }

  testWidgets("listening: the reciter's ayah scrolled into view", (
    tester,
  ) async {
    shortScreen(tester);
    final audio = FakeAudioController();
    await pump(tester, mode: ReaderMode.ayah, current: true, audio: audio);
    expect(onScreen(tester, 'ayah-mode-1003'), isFalse);
    unawaited(
      container.read(quranAudioPlayerProvider.notifier).playAyahs([1003]),
    );
    await tester.pump();
    await tester.pumpAndSettle();
    expect(onScreen(tester, 'ayah-mode-1003'), isTrue);
  });

  testWidgets('opened at an ayah, then listening at once: the reciter '
      "followed, not held at the ayah opened at", (tester) async {
    shortScreen(tester);
    final audio = FakeAudioController();
    await pump(
      tester,
      mode: ReaderMode.ayah,
      current: true,
      audio: audio,
      focus: 1002,
      settle: false,
    );
    unawaited(
      container.read(quranAudioPlayerProvider.notifier).playAyahs([1003]),
    );
    await tester.pump();
    await tester.pumpAndSettle();
    expect(onScreen(tester, 'ayah-mode-1003'), isTrue);
  });

  testWidgets('Warsh: its words, font and ayah numbers over the same cards; '
      'Ayah mode only', (tester) async {
    await pump(tester, mode: ReaderMode.mushaf, warsh: true);
    expect(container.read(readerModeProvider), ReaderMode.ayah);
    expect(find.byKey(const ValueKey('printed-page')), findsNothing);
    expect(find.byKey(const ValueKey('reader-mode-toggle')), findsNothing);
    expect(find.text('وَرْشٌ'), findsOneWidget);
    expect(find.text('ثَالِثٌ'), findsOneWidget);
    expect(find.text('lafz'), findsNothing);
    expect(inkFamily(tester, 1002, 0), warshFontFamily);
    // Its own numbers: the end of Warsh 1:1 after 1:3's first word, 1:2
    // after its last; each card's reference by them.
    expect(find.text('\uFD3F١\uFD3E'), findsOneWidget);
    expect(find.text('\uFD3F٢\uFD3E'), findsOneWidget);
    expect(find.text('1:1'), findsOneWidget);
    expect(find.text('1:1–2'), findsOneWidget);
  });

  testWidgets('the Quran font chosen: the words drawn in it', (tester) async {
    await pump(tester, mode: ReaderMode.ayah, quranFont: QuranFont.amiri);
    expect(inkFamily(tester, 1002, 0), 'Amiri Quran');
  });

  testWidgets("Ayah mode's text size: everything in it larger", (tester) async {
    await pump(tester, mode: ReaderMode.ayah);
    final word = find.byKey(const ValueKey('ayah-word-1002:0'));
    final before = tester.getSize(word);
    await container
        .read(tafsirTextScaleControllerProvider.notifier)
        .setScale(1.5);
    await tester.pumpAndSettle();
    final after = tester.getSize(word);
    expect(after.height, greaterThan(before.height * 1.3));
    // Saved between tests: back to the base size.
    await container
        .read(tafsirTextScaleControllerProvider.notifier)
        .setScale(1);
  });

  testWidgets('opened at an ayah taller than the screen: its top in view, '
      'not lifted above it', (tester) async {
    tester.view.physicalSize = const Size(400, 80);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await pump(tester, mode: ReaderMode.ayah, current: true, focus: 1003);
    final card = tester.getRect(find.byKey(const ValueKey('ayah-mode-1003')));
    expect(card.height, greaterThan(80), reason: 'taller than the screen');
    final list = tester.getTopLeft(find.byType(SingleChildScrollView)).dy;
    expect(card.top - list, inInclusiveRange(0, 20));
  });

  testWidgets('opened at an ayah (Daily ayah): scrolled to it', (tester) async {
    shortScreen(tester);
    await pump(tester, mode: ReaderMode.ayah, current: true, focus: 1003);
    expect(onScreen(tester, 'ayah-mode-1003'), isTrue);
  });

  testWidgets('where the reader stops is saved for Continue reading', (
    tester,
  ) async {
    shortScreen(tester);
    await pump(tester, mode: ReaderMode.ayah, current: true);
    await tester.drag(
      find.byType(SingleChildScrollView),
      const Offset(0, -400),
    );
    await tester.pumpAndSettle();
    expect(
      container.read(recentQuranLocationControllerProvider),
      const QuranLocation.ayah(1, 3),
    );
  });
}
