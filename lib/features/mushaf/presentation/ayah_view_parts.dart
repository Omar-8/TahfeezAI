import 'dart:math' as math;

import 'package:flutter/foundation.dart' show kIsWeb, listEquals;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/localization/generated/app_localizations.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/ui/script_direction.dart';
import '../../../core/theme/quran_text_style.dart';
import '../application/mushaf_word_overlay.dart';
import '../../../quran/application/ayah_reading_extras.dart';
import '../../../quran/application/quran_script_code.dart';
import '../../../quran/application/riwayah.dart';
import '../../../quran/application/tafsir_library_controller.dart';
import '../../../quran/application/tafsir_verse_text.dart';
import '../../../quran/domain/models/ayah_models.dart';
import '../../../quran/domain/models/quran_refs.dart';
import '../../../quran/domain/models/tajweed_models.dart';
import '../../../quran/presentation/meaning_resource_names.dart';
import '../../../quran/presentation/translation_block.dart';
import '../../../quran/quran_providers.dart';
import '../application/mushaf_page_translations.dart';
import 'tajweed_palette.dart';
import '../domain/mushaf_appearance.dart';
import '../../../quran/application/meaning_packs.dart';

// What an ayah shows in Ayah mode and in the ayah sheet alike: its words
// (each with its meaning), transliteration, translations and tafsir, as
// [AyahViewPreferences] says.

/// An ayah's canonical words.
final ayahCanonicalWordsProvider = FutureProvider.autoDispose
    .family<List<AyahWord>, int>((ref, ayahId) {
      return ref
          .watch(quranRepositoryProvider)
          .getWordsForAyah(
            ayahId,
            scriptCode: ref.watch(quranScriptCodeProvider),
          );
    });

class AyahWordView extends StatefulWidget {
  const AyahWordView({
    super.key,
    required this.text,
    required this.meaning,
    required this.hidden,
    required this.style,
    required this.colors,
    required this.fontFamily,
    this.mark,
    this.onTap,
    this.onTapAt,
    this.onLongPress,
    this.fade = true,
    this.tajweed = const [],
    this.band,
  });

  /// A band drawn around the word as well as its [style]'s colour (the
  /// next recitation's start on a coloured word — owner, 2026-11-14).
  final Color? band;

  final String fontFamily;
  final String text;

  /// Its letters coloured by their tajweed rules (Ayah mode's "Tajweed
  /// colours"), also over a recitation's mark on the word.
  final List<TajweedSpan> tajweed;
  final String? meaning;
  final bool hidden;
  final ({Color color, bool ink})? style;
  final MushafAppearanceColors colors;

  /// The recitation's mark on it, for its animation as it changes.
  final MushafWordMark? mark;

  /// Whether hiding or revealing it fades (else it changes at once).
  final bool fade;
  final VoidCallback? onTap;

  /// Tapped, where on screen (global) — what is shown beside the word
  /// goes there (its pill, as the printed page's words have).
  final ValueChanged<Offset>? onTapAt;
  final VoidCallback? onLongPress;

  @override
  State<AyahWordView> createState() => _AyahWordViewState();
}

enum _WordEffect { reveal, hide, glow, sway }

/// As the printed page's words do: recited right, a soft glow; a mistake,
/// a sway; revealed, its ink fading in; hidden, fading out.
class _AyahWordViewState extends State<AyahWordView>
    with SingleTickerProviderStateMixin {
  AnimationController? _controller;
  _WordEffect? _effect;

  // The word's tajweed runs, for the text and spans they were split from.
  String? _runsText;
  List<TajweedSpan>? _runsSpans;
  List<(String, TajweedGroup?)> _runs = const [];

  static const _mistakes = {
    MushafWordMark.wrong,
    MushafWordMark.skipped,
    MushafWordMark.tashkeel,
    MushafWordMark.tajweed,
  };

  void _play(_WordEffect effect, int ms) {
    // The phone's "remove animations": none.
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) return;
    final c = _controller ??= AnimationController(vsync: this)
      ..addStatusListener((status) {
        if (status == AnimationStatus.completed && mounted) {
          setState(() => _effect = null);
        }
      });
    _effect = effect;
    c
      ..duration = Duration(milliseconds: ms)
      ..forward(from: 0);
  }

  @override
  void didUpdateWidget(AyahWordView old) {
    super.didUpdateWidget(old);
    if (old.hidden != widget.hidden) {
      if (widget.fade) {
        _play(widget.hidden ? _WordEffect.hide : _WordEffect.reveal, 400);
      } else if (_effect == _WordEffect.hide || _effect == _WordEffect.reveal) {
        _controller?.stop();
        _effect = null;
      }
    } else if (old.mark != widget.mark) {
      if (widget.mark == MushafWordMark.correct) {
        _play(_WordEffect.glow, 650);
      } else if (_mistakes.contains(widget.mark)) {
        _play(_WordEffect.sway, 420);
      }
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    if (controller == null || _effect == null) return _word(context, 0);
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) => _word(context, controller.value),
    );
  }

  Widget _word(BuildContext context, double t) {
    final mark = widget.style;
    final colors = widget.colors;
    final ink = mark != null && mark.ink ? mark.color : colors.text;
    final band = widget.band ?? (mark != null && !mark.ink ? mark.color : null);
    final smooth = t * t * (3 - 2 * t);
    // Hidden: its place kept (the line does not reflow), the word not
    // shown — fading out as it is hidden, in as it is revealed.
    final inkAlpha = switch (_effect) {
      _WordEffect.reveal => smooth,
      _WordEffect.hide => 1 - smooth,
      _ => widget.hidden ? 0.0 : 1.0,
    };
    Color faded(Color c) => inkAlpha == 0
        ? Colors.transparent
        : c.withValues(alpha: c.a * inkAlpha);
    final style = quranTextStyle(
      color: faded(ink),
      fontFamily: widget.fontFamily,
      fontSize: 28,
    );
    // Tajweed colours over everything: a recited word inked by how it
    // went (green, red…) keeps its tajweed letters in their own colours.
    final tajweed = widget.tajweed;
    final Widget word;
    if (tajweed.isEmpty) {
      word = Text(widget.text, textDirection: TextDirection.rtl, style: style);
    } else {
      // Split once per word (not on every frame of its animation).
      if (_runsText != widget.text || !listEquals(_runsSpans, tajweed)) {
        _runsText = widget.text;
        _runsSpans = tajweed;
        _runs = tajweedRuns(widget.text, tajweed);
      }
      final dark = isDarkPage(colors.background);
      word = Text.rich(
        TextSpan(
          children: [
            for (final (text, group) in _runs)
              TextSpan(
                text: text,
                style: group == null
                    ? null
                    : TextStyle(color: faded(tajweedColor(group, dark: dark))),
              ),
          ],
        ),
        textDirection: TextDirection.rtl,
        style: style,
      );
    }
    final glow = _effect == _WordEffect.glow
        ? [
            BoxShadow(
              color: ink.withValues(alpha: 0.45 * (1 - t)),
              blurRadius: 6 + 10 * t,
            ),
          ]
        : null;
    final dx = _effect == _WordEffect.sway
        ? math.sin(t * math.pi * 6) * (1 - t) * 4
        : 0.0;
    final detector = GestureDetector(
      onTap: widget.onTap,
      onTapUp: widget.onTapAt == null
          ? null
          : (details) => widget.onTapAt!(details.globalPosition),
      onLongPress: widget.onLongPress,
      // In a browser, a right-click too (the mouse's long press).
      onSecondaryTap: kIsWeb ? widget.onLongPress : null,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Transform.translate(
            offset: Offset(dx, 0),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 3),
              decoration: BoxDecoration(
                color:
                    band ??
                    (widget.hidden && _effect != _WordEffect.hide
                        ? colors.secondaryText.withValues(alpha: 0.14)
                        : null),
                borderRadius: BorderRadius.circular(6),
                boxShadow: glow,
              ),
              child: word,
            ),
          ),
          if (widget.meaning != null && !widget.hidden)
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 110),
              child: Text(
                widget.meaning!,
                textAlign: TextAlign.center,
                textDirection: meaningDirection(widget.meaning!),
                style: Theme.of(context).textTheme.labelSmall
                    ?.copyWith(color: colors.secondaryText),
              ),
            ),
        ],
      ),
    );
    // In a browser, a word marked with a mistake says it opens: the hand
    // pointer, and its tooltip.
    if (!kIsWeb ||
        !(_mistakes.contains(widget.mark) ||
            widget.mark == MushafWordMark.mistake) ||
        (widget.onTap == null && widget.onTapAt == null)) {
      return detector;
    }
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: Tooltip(
        message: AppLocalizations.of(context).mistakeHover,
        child: detector,
      ),
    );
  }
}

/// [text] in runs: each run's letters under one of [spans]' groups (a
/// later span over an earlier one), or none (the text's own colour). Only
/// the colour changes between runs, so the letters stay joined.
@visibleForTesting
List<(String, TajweedGroup?)> tajweedRuns(
  String text,
  List<TajweedSpan> spans,
) {
  final groups = List<TajweedGroup?>.filled(text.length, null);
  for (final s in spans) {
    for (var i = s.start; i < s.end && i < text.length; i++) {
      groups[i] = s.group;
    }
  }
  final runs = <(String, TajweedGroup?)>[];
  var from = 0;
  for (var i = 1; i <= text.length; i++) {
    if (i == text.length || groups[i] != groups[from]) {
      runs.add((text.substring(from, i), groups[from]));
      from = i;
    }
  }
  return runs;
}

class AyahTransliteration extends ConsumerWidget {
  const AyahTransliteration({
    super.key,
    required this.ayahId,
    required this.colors,
  });

  final int ayahId;
  final MushafAppearanceColors colors;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = ref.watch(ayahTransliterationProvider(ayahId)).value;
    if (text == null) return const SizedBox.shrink();
    return Text(
      text,
      key: ValueKey('ayah-mode-transliteration-$ayahId'),
      textDirection: TextDirection.ltr,
      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
        fontStyle: FontStyle.italic,
        color: colors.secondaryText,
        height: 1.5,
      ),
    );
  }
}

class AyahTranslations extends ConsumerWidget {
  const AyahTranslations({
    super.key,
    required this.ayahId,
    required this.colors,
  });

  final int ayahId;
  final MushafAppearanceColors colors;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final texts = ref.watch(ayahTranslationsProvider(ayahId)).value;
    if (texts == null || texts.isEmpty) return const SizedBox.shrink();
    final books = ref.watch(activeTranslationBooksProvider).value ?? const {};
    return DefaultTextStyle.merge(
      style: TextStyle(color: colors.text),
      child: Column(
        key: ValueKey('ayah-mode-translation-$ayahId'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: TahfeezSpacing.sm,
        children: [
          for (final entry in texts.entries)
            TranslationBlock(
              verseText: entry.value,
              authorName: switch (books[entry.key]) {
                final book? => translationName(
                  AppLocalizations.of(context),
                  book,
                ),
                null => entry.key,
              },
              inlineFootnotes: true,
              textDirection:
                  rtlLanguages.contains(books[entry.key]?.languageCode)
                  ? TextDirection.rtl
                  : TextDirection.ltr,
            ),
        ],
      ),
    );
  }
}

/// The chosen tafsirs' notes on [verse], one after another — each headed
/// by its name when there are several.
class AyahTafsir extends ConsumerWidget {
  const AyahTafsir({super.key, required this.verse, required this.colors});

  final VerseRef verse;
  final MushafAppearanceColors colors;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ids = ref.watch(shownTafsirIdsProvider);
    if (ids.isEmpty) return const SizedBox.shrink();
    if (ids.length == 1) {
      return _OneTafsir(verse: verse, colors: colors, tafsirId: ids.single);
    }
    final l10n = AppLocalizations.of(context);
    final works = {
      for (final t in ref.watch(tafsirLibraryControllerProvider).value ?? [])
        t.work.id: t.work,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: TahfeezSpacing.md,
      children: [
        for (final id in ids)
          _OneTafsir(
            verse: verse,
            colors: colors,
            tafsirId: id,
            name: switch (works[id]) {
              final work? => tafsirName(l10n, work),
              null => null,
            },
          ),
      ],
    );
  }
}

class _OneTafsir extends ConsumerWidget {
  const _OneTafsir({
    required this.verse,
    required this.colors,
    required this.tafsirId,
    this.name,
  });

  final VerseRef verse;
  final MushafAppearanceColors colors;
  final String tafsirId;

  /// Shown above the note (several tafsirs).
  final String? name;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final loaded = ref.watch(
      tafsirVerseTextProvider(
        chapterNo: verse.chapterNo,
        verseNo: verse.verseNo,
        tafsirId: tafsirId,
      ),
    );
    final theme = Theme.of(context);
    if (!loaded.hasValue) return const SizedBox.shrink();
    final text = loaded.value;
    final direction = rtlLanguages.contains(tafsirId.split('-').first)
        ? TextDirection.rtl
        : TextDirection.ltr;
    final Widget body;
    if (text == null) {
      // A tafsir that comments only on some ayahs (Ahsan-ul-Bayan).
      body = Text(
        AppLocalizations.of(context).tafsirNoNote,
        key: ValueKey(
          'ayah-mode-no-tafsir-${verse.chapterNo}:${verse.verseNo}'
          '${name == null ? '' : '-$tafsirId'}',
        ),
        style: theme.textTheme.bodySmall?.copyWith(color: colors.secondaryText),
      );
    } else {
      body = Container(
        key: ValueKey(
          'ayah-mode-tafsir-${verse.chapterNo}:${verse.verseNo}'
          '${name == null ? '' : '-$tafsirId'}',
        ),
        padding: const EdgeInsets.all(TahfeezSpacing.smPlus),
        decoration: BoxDecoration(
          color: colors.secondaryText.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(TahfeezRadii.md),
        ),
        child: Text(
          text.text,
          // Its own language's direction (Al-Muyassar in the English app,
          // Al-Mukhtasar in the Arabic one).
          textDirection: direction,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: colors.text,
            height: 1.6,
          ),
        ),
      );
    }
    if (name == null) return body;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: TahfeezSpacing.xs,
      children: [
        Text(
          name!,
          textDirection: direction,
          style: theme.textTheme.labelMedium?.copyWith(
            color: colors.secondaryText,
          ),
        ),
        body,
      ],
    );
  }
}

/// Languages written right to left (a translation's or tafsir's own).
const rtlLanguages = {'ar', 'ur', 'fa', 'he', 'ps', 'sd', 'ug', 'ckb'};

/// An ayah card's reference in another riwayah (Warsh): its surah and the
/// riwayah's numbers of the ayahs its words are in — Al-Fatihah's basmalah,
/// not counted there, by name.
String riwayahAyahLabel(int surahNo, RiwayahAyah ayah) {
  final last = ayah.ayahOf(ayah.words.length - 1);
  if (last == 0) return '$surahNo · البسملة';
  final first = ayah.first == 0 ? 1 : ayah.first;
  return first == last ? '$surahNo:$last' : '$surahNo:$first–$last';
}

/// Where one of another riwayah's ayahs ends among a card's words: its
/// number, ﴿١٢﴾, in that riwayah's font (Warsh's has no U+06DD sign).
class RiwayahAyahEnd extends StatelessWidget {
  const RiwayahAyahEnd({
    super.key,
    required this.number,
    required this.color,
    required this.fontFamily,
  });

  final int number;
  final Color color;
  final String fontFamily;

  @override
  Widget build(BuildContext context) {
    const digits = '٠١٢٣٤٥٦٧٨٩';
    final n = [for (final d in '$number'.split('')) digits[int.parse(d)]]
        .join();
    return Text(
      '﴿$n﴾',
      key: ValueKey('riwayah-ayah-end-$number'),
      textDirection: TextDirection.rtl,
      style: quranTextStyle(color: color, fontFamily: fontFamily, fontSize: 24),
    );
  }
}
