import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tahfeez_ai/features/names99/domain/allah_names.dart';

/// The bundled 99 names (tool/names99/build_names99.py): each once, in
/// order, English for every one, and what each language is shown.
void main() {
  final names = AllahNames.fromJson(
    jsonDecode(
      utf8.decode(
        gzip.decode(File('assets/names99/names99.json.gz').readAsBytesSync()),
      ),
    ) as Map<String, Object?>,
  ).names;

  test('99 names, numbered 1–99, none twice, English for each', () {
    expect(names, hasLength(99));
    expect([for (final n in names) n.number], List.generate(99, (i) => i + 1));
    expect({for (final n in names) n.arabic}, hasLength(99));
    for (final n in names) {
      expect(n.transliterations['en'], isNotEmpty, reason: '${n.number}');
      expect(n.meanings['en'], isNotEmpty, reason: '${n.number}');
    }
  });

  test('the first and the last as al-Tirmidhi lists them', () {
    expect(names.first.arabic, 'الرَّحْمَـٰنُ');
    expect(names.first.transliterationIn('en'), 'ar-Raḥmān');
    expect(names.last.arabic, 'الصَّبُورُ');
  });

  test('each language: its own list, else English; Arabic alone', () {
    final malik = names[2];
    expect(malik.meaningIn('de'), 'der König');
    expect(malik.hasOwnMeaning('de'), isTrue);
    // No Danish list: the English.
    expect(malik.meaningIn('da'), malik.meanings['en']);
    expect(malik.hasOwnMeaning('da'), isFalse);
    expect(malik.transliterationIn('da'), malik.transliterations['en']);
    // Russian's own transliteration, in Cyrillic.
    expect(malik.transliterationIn('ru'), contains('Ма'));
    // Arabic-script languages: no transliteration; Arabic: no meaning.
    for (final l in ['ar', 'ur', 'fa', 'ckb', 'ps']) {
      expect(malik.transliterationIn(l), isNull, reason: l);
    }
    expect(malik.meaningIn('ar'), isNull);
    expect(malik.meaningIn('fa'), isNotEmpty);
  });

  test('Chinese in simplified characters', () {
    final all = [for (final n in names) ?n.meanings['zh']].join();
    expect(all, isNot(contains('證')));
    expect(all, isNot(contains('權')));
  });
}
