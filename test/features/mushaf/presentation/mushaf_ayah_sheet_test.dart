import 'dart:io';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tahfeez_ai/quran/domain/quran_topics.dart';
import 'package:tahfeez_ai/quran/application/quran_topics_provider.dart';
import 'package:tahfeez_ai/core/localization/generated/app_localizations.dart';
import 'package:tahfeez_ai/core/theme/quran_text_style.dart';
import 'package:tahfeez_ai/features/mushaf/application/mushaf_page_translations.dart';
import 'package:tahfeez_ai/features/mushaf/application/reader_mode.dart';
import 'package:tahfeez_ai/features/mushaf/presentation/ayah_view_parts.dart';
import 'package:tahfeez_ai/features/mushaf/presentation/mushaf_ayah_sheet.dart';
import 'package:tahfeez_ai/quran/application/ayah_reading_extras.dart';
import 'package:tahfeez_ai/core/downloads/resource_download_status.dart';
import 'package:tahfeez_ai/quran/application/tafsir_library_controller.dart';
import 'package:tahfeez_ai/quran/application/tafsir_selection_controller.dart';
import 'package:tahfeez_ai/quran/application/tafsir_verse_text.dart';
import 'package:tahfeez_ai/quran/domain/models/ayah_models.dart';
import 'package:tahfeez_ai/quran/domain/models/tafsir_models.dart';
import 'package:tahfeez_ai/quran/domain/models/translation_models.dart';
import 'package:tahfeez_ai/quran/application/similar_ayahs_provider.dart';
import 'package:tahfeez_ai/quran/domain/similar_ayahs.dart';

import '../../../test_helpers/widget_test_overrides.dart';

void main() {
  const book = TranslationBook(
    slug: 'en-rowwad',
    displayName: 'Rowwad',
    languageCode: 'en',
    author: 'Rowwad Translation Center',
    version: 1,
    source: 'test',
    license: 'test',
    checksum: 'x',
  );
  const words = ['قُلۡ', 'هُوَ', 'ٱللَّهُ', 'أَحَدٌ'];
  final allTopics = QuranTopics.fromJson(
    jsonDecode(File('assets/quran/topics.json').readAsStringSync())
        as Map<String, Object?>,
  );

  Widget app({
    AyahViewPreferences view = const AyahViewPreferences(
      showTranslation: true,
      showTafsir: true,
    ),
    String? tafsirId = 'ar-muyassar',
    List<String>? tafsirIds,
    List<SimilarAyah> similar = const [],
    Map<int, List<TopicRef>> topics = const {},
  }) => ProviderScope(
    overrides: [
      ...tahfeezWidgetTestOverrides(),
      quranTopicsProvider.overrideWith((ref) async => allTopics),
      topicsByAyahProvider.overrideWithValue(topics),
      ayahLookAlikesProvider.overrideWith((ref, _) => similar),
      ayahViewPreferencesProvider.overrideWithBuild((ref, _) => view),
      tafsirSelectionControllerProvider.overrideWithBuild(
        (ref, _) => tafsirIds ?? [?tafsirId],
      ),
      ayahCanonicalWordsProvider.overrideWith(
        (ref, ayahId) async => [
          for (var i = 0; i < words.length; i++)
            AyahWord(
              ayahId: ayahId,
              scriptId: 1,
              wordIndex: i + 1,
              text: words[i],
            ),
        ],
      ),
      ayahWordMeaningsProvider.overrideWith(
        (ref, _) async => const {1: 'Say', 2: 'He', 3: 'Allah', 4: 'One'},
      ),
      ayahTransliterationProvider.overrideWith(
        (ref, _) async => 'qul huwa allahu ahadun',
      ),
      activeTranslationBooksProvider.overrideWith(
        (ref) async => {'en-rowwad': book},
      ),
      ayahTranslationsProvider.overrideWith(
        (ref, _) async => {
          'en-rowwad': const TranslationVerseText(
            slug: 'en-rowwad',
            chapterNo: 112,
            verseNo: 1,
            text: 'Say: He is Allah, the One.[1]',
            footnotes: [TranslationFootnote(marker: 1, text: 'He is Alone.')],
          ),
        },
      ),
      tafsirVerseTextProvider.overrideWith(
        (ref, args) async => args.tafsirId == 'en-mukhtasar'
            ? const TafsirVerseText(
                tafsirId: 'en-mukhtasar',
                chapterNo: 112,
                verseNo: 1,
                text: 'Say, O Messenger: He is Allah, the One.',
              )
            : const TafsirVerseText(
                tafsirId: 'ar-muyassar',
                chapterNo: 112,
                verseNo: 1,
                text: 'قل -أيها الرسول-: هو الله المتفرد بالألوهية.',
              ),
      ),
      tafsirLibraryControllerProvider.overrideWith(_Library.new),
    ],
    child: MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () => showAyahDetailSheet(context, ayahId: 112001),
          child: const Text('open'),
        ),
      ),
    ),
  );

  Future<void> open(WidgetTester tester, Widget app) async {
    await tester.pumpWidget(app);
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  testWidgets('as Ayah mode shows it: words, translation, tafsir', (
    tester,
  ) async {
    await open(tester, app());
    for (final w in words) {
      expect(find.text(w), findsOneWidget);
    }
    expect(find.textContaining('Say: He is Allah, the One.'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('ayah-sheet-tafsir-text')),
      findsOneWidget,
    );
    // The whole tafsir, here: no "Read more".
    expect(find.text('Read more'), findsNothing);
    // The translator's note, listed under the translation.
    expect(find.byKey(const ValueKey('footnote-1')), findsOneWidget);
    expect(find.textContaining('He is Alone.'), findsOneWidget);
    // Off by default: word meanings and transliteration.
    expect(find.text('Allah'), findsNothing);
    expect(find.text('qul huwa allahu ahadun'), findsNothing);
  });

  testWidgets('word meanings, transliteration and the Quran font', (
    tester,
  ) async {
    await open(
      tester,
      app(
        view: const AyahViewPreferences(
          showTranslation: false,
          showWordMeanings: true,
          showTransliteration: true,
          quranFont: QuranFont.amiri,
        ),
      ),
    );
    expect(find.text('Allah'), findsOneWidget);
    expect(find.text('qul huwa allahu ahadun'), findsOneWidget);
    expect(find.textContaining('Say: He is Allah, the One.'), findsNothing);
    expect(find.byKey(const ValueKey('ayah-sheet-tafsir-text')), findsNothing);
    expect(
      tester.widget<Text>(find.text('ٱللَّهُ')).style?.fontFamily,
      QuranFont.amiri.family,
    );
  });

  testWidgets('its settings: Ayah mode\'s own, changed from here', (
    tester,
  ) async {
    await open(tester, app());
    await tester.tap(find.byKey(const ValueKey('ayah-sheet-view-options')));
    await tester.pumpAndSettle();
    // Not Ayah mode's layout.
    expect(find.byKey(const ValueKey('ayah-view-layout')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('ayah-view-meanings')));
    await tester.pumpAndSettle();
    expect(find.text('Allah'), findsOneWidget);
  });

  testWidgets('its topics, shown — and hidden when turned off in its '
      'settings (owner, 2026-11-15)', (tester) async {
    final prophets = allTopics.groups.first;
    final musa = allTopics.concepts['musa']!;
    await open(
      tester,
      app(
        topics: {
          112001: [(group: prophets, concept: musa)],
        },
      ),
    );
    expect(find.byKey(const ValueKey('ayah-topic-musa')), findsOne);
    await tester.tap(find.byKey(const ValueKey('ayah-sheet-view-options')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('ayah-view-topics')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('ayah-topics')), findsNothing);
  });

  testWidgets('several tafsirs: each one\'s note, headed by its name '
      '(owner, 2026-12-05)', (tester) async {
    await open(tester, app(tafsirIds: ['en-mukhtasar', 'ar-muyassar']));
    final mukhtasar = find.text('Say, O Messenger: He is Allah, the One.');
    final muyassar = find.text('قل -أيها الرسول-: هو الله المتفرد بالألوهية.');
    expect(mukhtasar, findsOneWidget);
    expect(muyassar, findsOneWidget);
    // In the order chosen.
    expect(
      tester.getTopLeft(mukhtasar).dy,
      lessThan(tester.getTopLeft(muyassar).dy),
    );
    final l10n = await AppLocalizations.delegate.load(const Locale('en'));
    expect(find.text(l10n.tafsirMukhtasar), findsOneWidget);
    expect(find.text(l10n.tafsirMuyassar), findsOneWidget);
  });

  testWidgets('one tafsir: no name over it', (tester) async {
    await open(tester, app());
    final l10n = await AppLocalizations.delegate.load(const Locale('en'));
    expect(find.text(l10n.tafsirMuyassar), findsNothing);
  });

  testWidgets('no tafsir chosen: where to choose one', (tester) async {
    await open(tester, app(tafsirId: null));
    expect(
      find.text(
        'No tafsir chosen. Choose one in Settings → Translation & tafsir.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('its look-alikes under its words; none, nothing', (tester) async {
    await open(
      tester,
      app(
        similar: [
          SimilarAyah(
            ayahId: 113001,
            score: 75,
            differ: const {2},
            otherDiffer: const {2},
          ),
        ],
      ),
    );
    expect(find.byKey(const ValueKey('similar-ayahs')), findsOne);
    expect(find.byKey(const ValueKey('similar-ayah-113001')), findsOne);
    expect(
      tester.getTopLeft(find.byKey(const ValueKey('similar-ayahs'))).dy,
      greaterThan(
        tester.getTopLeft(find.byKey(const ValueKey('ayah-sheet-words'))).dy,
      ),
    );
    await tester.tapAt(const Offset(5, 5)); // closed
    await tester.pumpAndSettle();
    await open(tester, app());
    expect(find.byKey(const ValueKey('similar-ayahs')), findsNothing);
  });
}

/// The two tafsirs on the device.
class _Library extends TafsirLibraryController {
  @override
  Future<List<TafsirStatus>> build() async => [
    for (final (id, language) in [
      ('ar-muyassar', 'ar'),
      ('en-mukhtasar', 'en'),
    ])
      (
        work: TafsirWork(
          id: id,
          displayName: id,
          languageCode: language,
          author: '',
          version: 1,
          source: '',
          license: '',
          checksum: '',
        ),
        state: ResourceDownloadState.completed,
      ),
  ];
}
