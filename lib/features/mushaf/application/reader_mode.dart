import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/storage/storage_providers.dart';
import '../../../core/theme/lazy_fonts.dart';
import '../../../core/theme/quran_text_style.dart';
import '../../../quran/application/riwayah.dart';
import '../../../quran/domain/models/quran_refs.dart' show WordRef;

/// How the Mushaf's pages are shown: as printed, or ayah by ayah with
/// their translation, transliteration, tafsir and word meanings (Ayah
/// mode). Both serve the same pages, bar and modes.
enum ReaderMode { mushaf, ayah }

/// How Ayah mode moves through the Quran.
enum AyahLayout {
  /// The Mushaf's pages, swiped (or Previous / Next page).
  paged,

  /// One continuous scroll.
  continuous,
}

/// Ayah mode's view: its layout, and what each ayah shows under its
/// Arabic.
@immutable
class AyahViewPreferences {
  const AyahViewPreferences({
    this.layout = AyahLayout.paged,
    this.showTranslation = true,
    this.showTransliteration = false,
    this.showTafsir = false,
    this.showWordMeanings = false,
    this.showTajweed = true,
    this.showTopics = true,
    this.showSimilar = true,
    this.quranFont = QuranFont.scheherazade,
  });

  /// The ayah sheet's topics (the Quran tab's Topics it is in); on until
  /// turned off (owner, 2026-11-15).
  final bool showTopics;

  /// The ayah sheet's similar ayahs (easily mixed up when reciting); on
  /// until turned off (owner, 2026-11-16).
  final bool showSimilar;

  final AyahLayout layout;
  final bool showTranslation, showTransliteration, showTafsir;
  final bool showWordMeanings;

  /// The Arabic coloured by its tajweed rules ([TajweedGroup]); on until
  /// turned off.
  final bool showTajweed;

  /// The Quran text's font.
  final QuranFont quranFont;

  AyahViewPreferences copyWith({
    AyahLayout? layout,
    bool? showTranslation,
    bool? showTransliteration,
    bool? showTafsir,
    bool? showWordMeanings,
    bool? showTajweed,
    bool? showTopics,
    bool? showSimilar,
    QuranFont? quranFont,
  }) => AyahViewPreferences(
    layout: layout ?? this.layout,
    showTranslation: showTranslation ?? this.showTranslation,
    showTransliteration: showTransliteration ?? this.showTransliteration,
    showTafsir: showTafsir ?? this.showTafsir,
    showWordMeanings: showWordMeanings ?? this.showWordMeanings,
    showTajweed: showTajweed ?? this.showTajweed,
    showTopics: showTopics ?? this.showTopics,
    showSimilar: showSimilar ?? this.showSimilar,
    quranFont: quranFont ?? this.quranFont,
  );
}

/// The reader's mode, saved.
class ReaderModeController extends Notifier<ReaderMode> {
  static const _key = 'reader.mode';

  @override
  ReaderMode build() {
    _restore();
    return ReaderMode.mushaf;
  }

  /// Set since this started: the saved value, read back after, is older.
  var _set = false;

  Future<void> _restore() async {
    final stored = await ref.read(browserStorageProvider).getString(_key);
    final mode = ReaderMode.values.asNameMap()[stored];
    if (mode != null && ref.mounted && !_set) state = mode;
  }

  Future<void> set(ReaderMode mode) async {
    _set = true;
    state = mode;
    await ref.read(browserStorageProvider).setString(_key, mode.name);
  }

  Future<void> toggle() =>
      set(state == ReaderMode.mushaf ? ReaderMode.ayah : ReaderMode.mushaf);
}

final readerModeProvider = NotifierProvider<ReaderModeController, ReaderMode>(
  ReaderModeController.new,
);

/// Ayah mode's view, saved with every change.
class AyahViewPreferencesController extends Notifier<AyahViewPreferences> {
  static const _prefix = 'reader.ayah.';

  @override
  AyahViewPreferences build() {
    _restore();
    return const AyahViewPreferences();
  }

  Future<void> _restore() async {
    final s = ref.read(browserStorageProvider);
    final layout = await s.getString('${_prefix}layout');
    final translation = await s.getBool('${_prefix}translation');
    final transliteration = await s.getBool('${_prefix}transliteration');
    final tafsir = await s.getBool('${_prefix}tafsir');
    final meanings = await s.getBool('${_prefix}meanings');
    final tajweed = await s.getBool('${_prefix}tajweed');
    final topics = await s.getBool('${_prefix}topics');
    final similar = await s.getBool('${_prefix}similar');
    final font = await s.getString('${_prefix}font');
    // (Changed meanwhile: the saved view is older.)
    if (!ref.mounted || _set) return;
    state = state.copyWith(
      layout: AyahLayout.values.asNameMap()[layout],
      showTranslation: translation,
      showTransliteration: transliteration,
      showTafsir: tafsir,
      showWordMeanings: meanings,
      showTajweed: tajweed,
      showTopics: topics,
      showSimilar: similar,
      quranFont: QuranFont.values.asNameMap()[font],
    );
  }

  /// Set since this started: the saved view, read back after, is older.
  var _set = false;

  Future<void> set(AyahViewPreferences value) async {
    _set = true;
    state = value;
    final s = ref.read(browserStorageProvider);
    await s.setString('${_prefix}layout', value.layout.name);
    await s.setBool('${_prefix}translation', value.showTranslation);
    await s.setBool('${_prefix}transliteration', value.showTransliteration);
    await s.setBool('${_prefix}tafsir', value.showTafsir);
    await s.setBool('${_prefix}meanings', value.showWordMeanings);
    await s.setBool('${_prefix}tajweed', value.showTajweed);
    await s.setBool('${_prefix}topics', value.showTopics);
    await s.setBool('${_prefix}similar', value.showSimilar);
    await s.setString('${_prefix}font', value.quranFont.name);
  }
}

final ayahViewPreferencesProvider =
    NotifierProvider<AyahViewPreferencesController, AyahViewPreferences>(
      AyahViewPreferencesController.new,
    );

/// An ayah Ayah mode should bring into view (the ayah sheet's "More", a
/// word's "Read full tafsir"); cleared once shown.
class AyahModeTarget extends Notifier<int?> {
  @override
  int? build() => null;

  /// Whether, in hide mode, the ayahs before it on its page are shown
  /// (recited from it) — not for an ayah only looked at (the ayah sheet
  /// going from ayah to ayah).
  var revealBefore = true;

  /// A word of it to bring into view (the word sheet going from word to
  /// word, or mistake to mistake): the ayah's card, or — the word further
  /// down a long ayah — the word itself.
  WordRef? word;

  void show(int ayahId, {bool revealBefore = true, WordRef? word}) {
    this.revealBefore = revealBefore;
    this.word = word;
    // (The same ayah again — another word in it: told again.)
    if (state == ayahId) state = null;
    state = ayahId;
  }

  void done() {
    // (Also called as a reader closes — maybe with the whole scope.)
    if (ref.mounted) state = null;
  }
}

final ayahModeTargetProvider = NotifierProvider<AyahModeTarget, int?>(
  AyahModeTarget.new,
);

/// The font Quran text is drawn in outside the printed pages: Warsh's own
/// with Warsh chosen (its letters and marks need it), else Ayah mode's
/// choice.
final quranTextFontProvider = Provider<String>((ref) {
  if (ref.watch(riwayahProvider) == Riwayah.warsh) {
    ensureFontFamily(warshFontFamily);
    return warshFontFamily;
  }
  return ref
      .watch(ayahViewPreferencesProvider.select((v) => v.quranFont))
      .family;
});
