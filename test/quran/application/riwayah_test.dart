import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tahfeez_ai/quran/application/riwayah.dart';

/// The Warsh asset (tool/quran_data/build_warsh.py) over the app's own words.
void main() {
  late RiwayahText warsh;
  late Map<int, int> appWordCounts;

  setUpAll(() {
    warsh = RiwayahText.parse(
      Riwayah.warsh,
      warshFontFamily,
      File('assets/quran/riwayat/warsh.json').readAsStringSync(),
    );
    final app = jsonDecode(
      File('assets/quran/quran_dataset.json').readAsStringSync(),
    ) as Map<String, dynamic>;
    appWordCounts = {};
    for (final w in app['ayahWords'] as List) {
      final id = (w as Map)['ayahId'] as int;
      appWordCounts[id] = (appWordCounts[id] ?? 0) + 1;
    }
  });

  test('every app ayah, word for word', () {
    expect(warsh.ayahs.length, 6236);
    for (final MapEntry(key: id, value: ayah) in warsh.ayahs.entries) {
      expect(ayah.words.length, appWordCounts[id], reason: '$id');
    }
    // Only where Warsh has no such word (15:7's «مَا» is in «لَّوۡمَا»).
    final empty = [
      for (final MapEntry(key: id, value: a) in warsh.ayahs.entries)
        for (var k = 0; k < a.words.length; k++)
          if (a.words[k].isEmpty) '$id:$k',
    ];
    expect(empty, ['15007:1', '40026:12', '57024:9']);
  });

  test("Warsh's own count: 6,214 ayahs, each surah from 1", () {
    expect(warsh.ayahs.values.fold<int>(0, (n, a) => n + a.ends.length), 6214);
    final last = <int, int>{};
    for (final id in warsh.ayahs.keys.toList()..sort()) {
      final a = warsh.ayahs[id]!;
      for (final e in a.ends) {
        final n = a.endAfter(e)!;
        expect(n, (last[id ~/ 1000] ?? 0) + 1, reason: '$id');
        last[id ~/ 1000] = n;
      }
    }
    expect(last[1], 7);
    expect(last[2], 285);
    expect(last[114], 6);
  });

  test("Al-Fatihah: the basmalah not counted, Hafs's last ayah two", () {
    expect(warsh.ayahs[1001]!.first, 0);
    expect(warsh.ayahs[1001]!.ends, isEmpty);
    expect(warsh.ayahs[1006]!.first, 5);
    expect(warsh.ayahs[1007]!.ends, [3, 8]);
    expect(warsh.ayahs[1007]!.endAfter(3), 6);
    expect(warsh.ayahs[1007]!.endAfter(8), 7);
  });

  test('Al-Baqarah: «الٓمٓ» runs into Warsh 2:1', () {
    expect(warsh.ayahs[2001]!.ends, isEmpty);
    expect(warsh.ayahs[2002]!.ayahOf(0), 1);
    expect(warsh.ayahs[2002]!.endAfter(6), 1);
    expect(warsh.ayahs[2003]!.first, 2);
  });
}
