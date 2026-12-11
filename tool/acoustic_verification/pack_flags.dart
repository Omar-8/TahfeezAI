// Every pack's words flagged at the app's settings (balanced, streaming
// model, tajweed on), written one per line, to compare two versions of the
// verifier (run each, diff the outputs):
//
//   dart run tool/acoustic_verification/pack_flags.dart <tag> <pack>... > out
//   (results/<pack>_<tag>.json/.f32; one ayah's words per clip)
//
// Per pack: correct words flagged in clean clips, target words caught in
// clips with mistakes; then each flagged word.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:tahfeez_ai/ai/acoustic/quran_acoustic_model.dart';
import 'package:tahfeez_ai/ai/acoustic/quran_acoustic_verifier.dart';
import 'package:tahfeez_ai/ai/acoustic/quran_phonetic_reference.dart';

const _results = 'tool/acoustic_verification/model_work/artifacts/results';

// AcousticVerificationController.learnerSounds, by name (a group an older
// verifier lacks is left out).
const _margins = {
  'shadda': SoundMargins(uncertain: 2),
  'relativeLam': SoundMargins(error: 4, uncertain: 2),
  'reducedVowel': SoundMargins(error: 0, uncertain: 2),
  'sukunIntoWeak': SoundMargins(error: 1.5),
  'sukunBeforeHeavy': SoundMargins(error: 2),
  'glideVowel': SoundMargins(error: 1, uncertain: 2),
  'finalVowel': SoundMargins(error: 1, uncertain: 2),
  'qalqala': SoundMargins(error: 2, uncertain: 4),
  'nasal': SoundMargins(uncertain: 2),
  'hiddenNasal': SoundMargins(error: -1),
  'throat': SoundMargins(uncertain: 2),
  'similarLetter': SoundMargins(error: 4),
  'phoneWeak': SoundMargins(error: 2, uncertain: 2),
  'wordFinalVowel': SoundMargins(error: -2.6),
  'fathaBeforeLip': SoundMargins(error: 3, uncertain: 5),
  'fathaHeavy': SoundMargins(error: 0.5, uncertain: 5),
  'allahEnding': SoundMargins(error: -2.6),
  'allahLam': SoundMargins(error: 3, uncertain: 2),
  'stopInFlow': SoundMargins(error: 1),
};

// FATHA_HEAVY=<margin>: [SoundGroup.fathaHeavy]'s error margin tried.
final _heavyMargin = double.tryParse(Platform.environment['FATHA_HEAVY'] ?? '');

// ALLAH_ENDING=<margin>: [SoundGroup.allahEnding]'s error margin tried.
final _allahMargin = double.tryParse(
  Platform.environment['ALLAH_ENDING'] ?? '',
);

// ALLAH_LAM=<margin>: [SoundGroup.allahLam]'s error margin tried.
final _allahLamMargin = double.tryParse(
  Platform.environment['ALLAH_LAM'] ?? '',
);

void main(List<String> args) {
  final tag = args[0];
  final verifier = QuranAcousticVerifier(
    thresholds: AcousticThresholds(
      error: 3.6,
      letterError: 4.1,
      shaddaError: 3.6,
      sukunError: 3,
      missingVowelError: 3,
      correct: -1,
      pauseFrames: 4,
      sounds: {
        for (final g in SoundGroup.values)
          if (_margins.containsKey(g.name))
            g: g.name == 'fathaHeavy' && _heavyMargin != null
                ? SoundMargins(error: _heavyMargin!, uncertain: 5)
                : g.name == 'allahLam' && _allahLamMargin != null
                ? SoundMargins(error: _allahLamMargin!, uncertain: 2)
                : g.name == 'allahEnding' && _allahMargin != null
                ? SoundMargins(error: _allahMargin!, uncertain: 5)
                : _margins[g.name]!,
      },
      qalqalaError: -1.5,
      qalqalaInWord:
          double.tryParse(Platform.environment['QALQALA_IN_WORD'] ?? '') ?? 3,
      ghunnahHold: 1.5,
    ),
  );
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
    var words = 0, flagged = 0, targets = 0, caught = 0;
    final lines = <String>[];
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
      final ayahId = c['ayahId']! as int;
      final expected = reference.words(
        ayahId,
        c['firstWord']! as int,
        c['lastWord']! as int,
      );
      final units = {for (final t in expected) t.unit};
      final vs = verifier.verify(
        frames,
        expected,
        pauses: {
          for (final e in reference.pauseForms(ayahId).entries)
            if (units.contains(e.key)) e.key: e.value,
        },
        openStart: c['openStart'] == true,
        openEnd: c['openEnd'] == true,
      );
      final byWord = <int, List<String>>{};
      for (final v in vs) {
        if (v.type.isError) {
          (byWord[v.token.word.wordIndex] ??= []).add(v.type.name);
        }
      }
      if (clean) {
        words += {for (final t in expected) t.word}.length;
        flagged += byWord.length;
      } else {
        targets += ts.length;
        caught += ts.where(byWord.containsKey).length;
      }
      for (final MapEntry(key: w, value: types) in byWord.entries) {
        lines.add(
          '${c['name']} ${ayahId ~/ 1000}:${ayahId % 1000}:${w + 1}'
          '${ts.contains(w) ? ' TARGET' : ''} ${types.toSet().join(',')}',
        );
      }
    }
    stdout.writeln(
      '$pack: correct words flagged $flagged of $words; '
      'mistaken words caught $caught of $targets',
    );
    for (final l in lines..sort()) {
      stdout.writeln('  $l');
    }
  }
}
