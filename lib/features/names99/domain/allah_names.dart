import 'package:flutter/foundation.dart';

/// One of the 99 names of Allah (al-Asmāʾ al-Ḥusnā), in al-Tirmidhi's list
/// as English Wikipedia gives it: its Arabic (vowelled), and its
/// transliteration and meaning from each language's Wikipedia list
/// (tool/names99/build_names99.py).
@immutable
class AllahName {
  const AllahName({
    required this.number,
    required this.arabic,
    required this.transliterations,
    required this.meanings,
  });

  factory AllahName.fromJson(Map<String, Object?> json) => AllahName(
    number: json['n']! as int,
    arabic: json['ar']! as String,
    transliterations: (json['tr']! as Map).cast<String, String>(),
    meanings: (json['meaning']! as Map).cast<String, String>(),
  );

  /// Its place in the list, 1–99.
  final int number;
  final String arabic;

  /// By language code; English always there.
  final Map<String, String> transliterations, meanings;

  /// Languages written in the Arabic script: the name read as written, no
  /// transliteration.
  static const arabicScript = {'ar', 'ur', 'fa', 'ckb', 'ps'};

  /// How it is read, in [language]'s own list, else the English one's —
  /// none in a language written in the Arabic script.
  String? transliterationIn(String language) => arabicScript.contains(language)
      ? null
      : transliterations[language] ?? transliterations['en'];

  /// What it means, in [language]'s own list, else in English — none in
  /// Arabic (the name says it).
  String? meaningIn(String language) =>
      language == 'ar' ? null : meanings[language] ?? meanings['en'];

  /// Whether [language]'s meaning is its own (not the English shown for
  /// it).
  bool hasOwnMeaning(String language) => meanings.containsKey(language);
}

/// The 99 names, in order.
@immutable
class AllahNames {
  const AllahNames(this.names);

  factory AllahNames.fromJson(Map<String, Object?> json) => AllahNames([
    for (final n in json['names']! as List)
      AllahName.fromJson((n as Map).cast<String, Object?>()),
  ]);

  final List<AllahName> names;
}
