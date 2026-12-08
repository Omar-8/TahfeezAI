import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/storage/storage_providers.dart';
import '../../core/theme/lazy_fonts.dart';

/// The riwayah the Quran is read in. Hafs 'an 'Asim is the app's own text
/// (Tanzil) and what everything else — translations, audio, recitation
/// checking, the printed pages — is built on; Warsh 'an Nafi' is shown over
/// the same words (docs/RIWAYAH_WARSH.md).
enum Riwayah {
  hafs('حفص عن عاصم'),
  warsh('ورش عن نافع');

  const Riwayah(this.arabicName);

  /// Its name, in Arabic.
  final String arabicName;
}

/// The chosen riwayah, saved.
class RiwayahController extends Notifier<Riwayah> {
  static const _key = 'quran.riwayah';

  @override
  Riwayah build() {
    _restore();
    return Riwayah.hafs;
  }

  /// Set since this started: the saved value, read back after, is older.
  var _set = false;

  Future<void> _restore() async {
    final stored = await ref.read(browserStorageProvider).getString(_key);
    final riwayah = Riwayah.values.asNameMap()[stored];
    if (riwayah != null && ref.mounted && !_set) state = riwayah;
  }

  Future<void> set(Riwayah riwayah) async {
    _set = true;
    state = riwayah;
    await ref.read(browserStorageProvider).setString(_key, riwayah.name);
  }
}

final riwayahProvider = NotifierProvider<RiwayahController, Riwayah>(
  RiwayahController.new,
);

/// One of the app's (Hafs) ayahs in another riwayah: each of its words'
/// text there, and that riwayah's own ayah numbering over them.
class RiwayahAyah {
  const RiwayahAyah({
    required this.words,
    required this.first,
    required this.ends,
  });

  /// By the app's word index; empty where the riwayah has no such word
  /// (Warsh: 40:26 «أَوْ», 57:24 «هُوَ»; 15:7's «مَا» is in «لَّوۡمَا»).
  final List<String> words;

  /// The riwayah's number of the ayah its first word is in (0: Al-Fatihah's
  /// basmalah, not counted in Warsh).
  final int first;

  /// The word indexes after which one of the riwayah's ayahs ends.
  final List<int> ends;

  /// The riwayah's number of the ayah word [k] is in.
  int ayahOf(int k) {
    var n = first;
    for (final e in ends) {
      if (e < k) n = n == 0 ? 1 : n + 1;
    }
    return n;
  }

  /// The number of the riwayah's ayah ending after word [k], if one does.
  int? endAfter(int k) => ends.contains(k) ? ayahOf(k) : null;

  /// Its reference in the riwayah: its surah and the numbers of the ayahs
  /// its words are in ("2:1", "1:6–7") — Al-Fatihah's basmalah, not counted
  /// in Warsh, by name ("1 · البسملة").
  String label(int surahNo) => ayahOf(words.length - 1) == 0
      ? '$surahNo · ${numbers()}'
      : '$surahNo:${numbers()}';

  /// The riwayah's number(s) of the ayahs its words are in: "5", "6–7";
  /// "البسملة" for Al-Fatihah's basmalah, not counted in Warsh.
  String numbers() {
    final last = ayahOf(words.length - 1);
    if (last == 0) return 'البسملة';
    final from = first == 0 ? 1 : first;
    return from == last ? '$last' : '$from–$last';
  }
}

/// A riwayah's text over the app's ayahs, by ayah id.
class RiwayahText {
  const RiwayahText({
    required this.riwayah,
    required this.fontFamily,
    required this.ayahs,
  });

  final Riwayah riwayah;

  /// The font that draws it (its marks need it).
  final String fontFamily;
  final Map<int, RiwayahAyah> ayahs;

  /// Read from its asset (tool/quran_data/build_warsh.py's output).
  static RiwayahText parse(Riwayah riwayah, String fontFamily, String json) {
    final data = jsonDecode(json) as Map<String, dynamic>;
    return RiwayahText(
      riwayah: riwayah,
      fontFamily: fontFamily,
      ayahs: {
        for (final a in data['ayahs'] as List)
          (a as Map)['id'] as int: RiwayahAyah(
            words: [for (final w in a['w'] as List) w as String],
            first: a['first'] as int,
            ends: [for (final e in a['ends'] as List) e as int],
          ),
      },
    );
  }
}

const warshFontFamily = 'KFGQPC Warsh Uthmanic Script';

/// The chosen riwayah's text over the app's words, or `null` for Hafs (the
/// app's own text). Loaded once chosen, with its font.
final riwayahTextProvider = FutureProvider<RiwayahText?>((ref) async {
  if (ref.watch(riwayahProvider) != Riwayah.warsh) return null;
  return _warsh ??= () async {
    final json = await rootBundle.loadString('assets/quran/riwayat/warsh.json');
    await ensureFontFamily(warshFontFamily);
    return RiwayahText.parse(Riwayah.warsh, warshFontFamily, json);
  }();
});

Future<RiwayahText>? _warsh;
