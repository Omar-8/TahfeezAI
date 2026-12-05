// A word's last fatha heard as a damma before a lip sound (ب م و:
// SoundGroup.fathaBeforeLip): what judging it more strictly changes, at the
// app's own settings, against judging it as any other case ending:
//
//   dart run tool/acoustic_verification/lip_vowels.dart <tag> <pack>...
//   (results/<pack>_<tag>.json/.f32, e.g. `app quranmb retasy sessions`;
//   one ayah's words per clip — a whole session: the replay)
//
// Per pack: words flagged in clips said correctly, and target words caught
// in clips with mistakes, before (the case ending's -2.6) and after (the
// app's margins); every word whose verdict changed is listed.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:tahfeez_ai/ai/acoustic/quran_acoustic_model.dart';
import 'package:tahfeez_ai/ai/acoustic/quran_acoustic_verifier.dart';
import 'package:tahfeez_ai/ai/acoustic/quran_phonetic_reference.dart';

const _results = 'tool/acoustic_verification/model_work/artifacts/results';

// AcousticVerificationController.learnerSounds (2026-12-05).
const learnerSounds = {
  SoundGroup.shadda: SoundMargins(uncertain: 2),
  SoundGroup.relativeLam: SoundMargins(error: 4, uncertain: 2),
  SoundGroup.reducedVowel: SoundMargins(error: 0, uncertain: 2),
  SoundGroup.finalVowel: SoundMargins(error: 1, uncertain: 2),
  SoundGroup.qalqala: SoundMargins(error: 2, uncertain: 4),
  SoundGroup.nasal: SoundMargins(uncertain: 2),
  SoundGroup.hiddenNasal: SoundMargins(error: -1),
  SoundGroup.throat: SoundMargins(uncertain: 2),
  SoundGroup.similarLetter: SoundMargins(error: 4),
  SoundGroup.phoneWeak: SoundMargins(error: 2, uncertain: 2),
  SoundGroup.wordFinalVowel: SoundMargins(error: -2.6),
  SoundGroup.fathaBeforeLip: SoundMargins(error: 3, uncertain: 5),
  SoundGroup.fathaHeavy: SoundMargins(uncertain: 5),
  SoundGroup.stopInFlow: SoundMargins(error: 1),
};

QuranAcousticVerifier _verifier(SoundMargins lip) => QuranAcousticVerifier(
  thresholds: AcousticThresholds(
    error: 3.6,
    letterError: 4.1,
    shaddaError: 3.6,
    sukunError: 3,
    missingVowelError: 3,
    correct: -1,
    pauseFrames: 4,
    sounds: {...learnerSounds, SoundGroup.fathaBeforeLip: lip},
    qalqalaError: -1.5,
    ghunnahHold: 1.5,
  ),
);

void main(List<String> args) {
  final tag = args[0];
  final before = _verifier(learnerSounds[SoundGroup.wordFinalVowel]!);
  final after = _verifier(learnerSounds[SoundGroup.fathaBeforeLip]!);
  final reference = QuranPhoneticReference.fromJson(
    jsonDecode(
      File('assets/quran/recitation/phonetic_reference_hafs.json')
          .readAsStringSync(),
    ) as Map<String, Object?>,
  );
  for (final pack in args.skip(1)) {
    final cases = (jsonDecode(
      File('$_results/${pack}_$tag.json').readAsStringSync(),
    ) as List).cast<Map<String, Object?>>();
    final b = File('$_results/${pack}_$tag.f32').readAsBytesSync();
    final all = b.buffer.asFloat32List(0, b.length ~/ 4);
    var words = 0, flaggedBefore = 0, flaggedAfter = 0;
    var targets = 0, caughtBefore = 0, caughtAfter = 0;
    final changed = <String>[];
    for (final c in cases) {
      final clean = c['kind'] == 'clean';
      final ts = (c['targetWords'] as List? ?? const []).cast<int>();
      if (!clean && ts.isEmpty) continue;
      final at = c['main']! as Map;
      final n = at['frames'] as int, off = at['offset'] as int;
      final frames = AcousticFrames(
        frames: n,
        classes: 43,
        logProbs: Float32List.sublistView(all, off, off + n * 43),
        frameDuration: const Duration(milliseconds: 40),
      );
      {
        final ayahId = c['ayahId']! as int;
        final expected = reference.words(
          ayahId,
          c['firstWord']! as int,
          c['lastWord']! as int,
        );
        final units = {for (final t in expected) t.unit};
        Set<int> flagged(QuranAcousticVerifier v) => {
          for (final x in v.verify(
            frames,
            expected,
            pauses: {
              for (final e in reference.pauseForms(ayahId).entries)
                if (units.contains(e.key)) e.key: e.value,
            },
            openStart: c['openStart'] == true,
            openEnd: c['openEnd'] == true,
          ))
            if (x.type.isError) x.token.word.wordIndex,
        };
        final fb = flagged(before), fa = flagged(after);
        if (clean) {
          words += {for (final t in expected) t.word}.length;
          flaggedBefore += fb.length;
          flaggedAfter += fa.length;
        } else {
          targets += ts.length;
          caughtBefore += ts.where(fb.contains).length;
          caughtAfter += ts.where(fa.contains).length;
        }
        for (final w in fb.difference(fa)) {
          final target = ts.contains(w) ? ' (A MISTAKE THERE)' : '';
          changed.add(
            '${c['name']} ${ayahId ~/ 1000}:${ayahId % 1000}:'
            '${w + 1} no longer flagged$target',
          );
        }
        for (final w in fa.difference(fb)) {
          changed.add(
            '${c['name']} ${ayahId ~/ 1000}:${ayahId % 1000}:'
            '${w + 1} newly flagged',
          );
        }
      }
    }
    stdout.writeln(
      '$pack: correct words flagged $flaggedBefore -> $flaggedAfter of '
      '$words; mistaken words caught $caughtBefore -> $caughtAfter of '
      '$targets',
    );
    for (final l in changed) {
      stdout.writeln('  $l');
    }
  }
}
