import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/models/quran_refs.dart';

/// One of a Warsh page's 15 slots.
sealed class WarshSlot {
  const WarshSlot();
}

/// A surah's header (its name in a frame).
class WarshSurahHeader extends WarshSlot {
  const WarshSurahHeader(this.surahNo);
  final int surahNo;
}

/// The basmalah over a surah (not Al-Fatihah's — a line of its words — nor
/// At-Tawbah's, which has none).
class WarshBasmalah extends WarshSlot {
  const WarshBasmalah();
}

/// A line of words, each followed by the Warsh ayah number ending there.
class WarshLine extends WarshSlot {
  const WarshLine(this.words);
  final List<WarshWord> words;
}

/// A word of a Warsh page: the app word it stands on, its Warsh text, and
/// the Warsh ayah ending after it, if one does.
class WarshWord {
  const WarshWord(this.ref, this.text, {this.ayahEnd});
  final WordRef ref;
  final String text;
  final int? ayahEnd;
}

/// The Warsh printed pages (tool/quran_data/build_warsh.py:
/// assets/quran/riwayat/warsh_pages.json): 604 pages of 15 slots, as the
/// King Fahd Complex's Warsh mushaf breaks them; each app (Hafs) ayah's page
/// (its first word's); the pages each juz and hizb start on.
class WarshPages {
  WarshPages({
    required this.pages,
    required this.ayahPages,
    required this.juzPages,
    required this.hizbPages,
  });

  final List<List<WarshSlot>> pages;
  final Map<int, int> ayahPages;
  final List<int> juzPages, hizbPages;

  int get pageCount => pages.length;

  /// Page [pageNumber]'s slots (1-based).
  List<WarshSlot> page(int pageNumber) => pages[pageNumber - 1];

  /// The page's words, in reading order.
  List<WarshWord> wordsOn(int pageNumber) => [
    for (final slot in page(pageNumber))
      if (slot is WarshLine) ...slot.words,
  ];

  /// The juz the page is in (the last to start on or before it).
  int juzOf(int pageNumber) => _unitOf(juzPages, pageNumber);

  /// The hizbs starting on or running through the page.
  List<int> hizbsOf(int pageNumber) {
    final first = _unitOf(hizbPages, pageNumber);
    return [
      first,
      for (var h = first + 1; h <= hizbPages.length; h++)
        if (hizbPages[h - 1] == pageNumber) h,
    ];
  }

  static int _unitOf(List<int> starts, int pageNumber) {
    var unit = 1;
    for (var i = 0; i < starts.length; i++) {
      if (starts[i] <= pageNumber) unit = i + 1;
    }
    return unit;
  }

  static WarshPages parse(String json) {
    final data = jsonDecode(json) as Map<String, dynamic>;
    WarshSlot slot(List<dynamic> s) => switch (s[0] as String) {
      'h' => WarshSurahHeader(s[1] as int),
      'b' => const WarshBasmalah(),
      _ => WarshLine(_words(s[1] as List<dynamic>)),
    };
    return WarshPages(
      pages: [
        for (final p in data['pages'] as List)
          [for (final s in p as List) slot(s as List<dynamic>)],
      ],
      ayahPages: {
        for (final MapEntry(:key, :value)
            in (data['ayahPage'] as Map<String, dynamic>).entries)
          int.parse(key): value as int,
      },
      juzPages: [for (final p in data['juzPages'] as List) p as int],
      hizbPages: [for (final p in data['hizbPages'] as List) p as int],
    );
  }

  /// A line's items: words ([ayahId, word index, text]) and, after a word,
  /// the number of the Warsh ayah ending there.
  static List<WarshWord> _words(List<dynamic> items) {
    final out = <WarshWord>[];
    for (final item in items) {
      if (item is int) {
        final last = out.removeLast();
        out.add(WarshWord(last.ref, last.text, ayahEnd: item));
      } else {
        final w = item as List<dynamic>;
        out.add(
          WarshWord((
            ayahId: w[0] as int,
            wordIndex: w[1] as int,
          ), w[2] as String),
        );
      }
    }
    return out;
  }
}

/// The Warsh pages, loaded once asked for.
final warshPagesProvider = FutureProvider<WarshPages>((ref) async {
  ref.keepAlive();
  return WarshPages.parse(
    await rootBundle.loadString('assets/quran/riwayat/warsh_pages.json'),
  );
});
