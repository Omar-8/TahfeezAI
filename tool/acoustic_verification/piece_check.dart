// One piece of a replayed session judged alone, at the app's settings with
// the pause threshold changed — to see what a verdict hangs on:
//
//   dart run tool/acoustic_verification/piece_check.dart <pack_tag> \
//       <ayahId> <firstWord> <lastWord> <fromFrame> <toFrame> [pauseFrames...]
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:tahfeez_ai/ai/acoustic/quran_acoustic_model.dart';
import 'package:tahfeez_ai/ai/acoustic/quran_acoustic_verifier.dart';
import 'package:tahfeez_ai/ai/acoustic/quran_phonetic_reference.dart';

import 'lip_vowels.dart' show learnerSounds;

const _results = 'tool/acoustic_verification/model_work/artifacts/results';

void main(List<String> args) {
  final tag = args[0];
  final ayahId = int.parse(args[1]);
  final w0 = int.parse(args[2]), w1 = int.parse(args[3]);
  final f0 = int.parse(args[4]), f1 = int.parse(args[5]);
  final pauses = args.length > 6
      ? args.skip(6).map(int.parse).toList()
      : const [4];
  final c =
      (jsonDecode(File('$_results/$tag.json').readAsStringSync()) as List)[0]
          as Map<String, Object?>;
  final b = File('$_results/$tag.f32').readAsBytesSync();
  final all = b.buffer.asFloat32List(0, b.length ~/ 4);
  final off = (c['main']! as Map)['offset'] as int;
  final frames = AcousticFrames(
    frames: f1 - f0,
    classes: 43,
    logProbs: Float32List.sublistView(all, off + f0 * 43, off + f1 * 43),
    frameDuration: const Duration(milliseconds: 40),
  );
  final reference = QuranPhoneticReference.fromJson(
    jsonDecode(
      File('assets/quran/recitation/phonetic_reference_hafs.json')
          .readAsStringSync(),
    ) as Map<String, Object?>,
  );
  final expected = reference.words(ayahId, w0, w1);
  final units = {for (final t in expected) t.unit};
  for (final p in pauses) {
    final v = QuranAcousticVerifier(
      thresholds: AcousticThresholds(
        error: 3.6,
        letterError: 4.1,
        shaddaError: 3.6,
        sukunError: 3,
        missingVowelError: 3,
        correct: -1,
        pauseFrames: p,
        sounds: learnerSounds,
        qalqalaError: -1.5,
        ghunnahHold: 1.5,
      ),
    );
    final vs = v.verify(
      frames,
      expected,
      pauses: {
        for (final e in reference.pauseForms(ayahId).entries)
          if (units.contains(e.key)) e.key: e.value,
      },
      openStart: true,
      openEnd: true,
    );
    stdout.writeln('pauseFrames $p:');
    for (final x in vs) {
      if (x.type.isError) {
        stdout.writeln(
          '  ${x.type.name} w${x.token.word.wordIndex + 1} l${x.token.letter + 1} ${x.token.symbol} heard ${x.observed} llr ${x.likelihoodRatio.toStringAsFixed(2)}',
        );
      }
    }
  }
}
