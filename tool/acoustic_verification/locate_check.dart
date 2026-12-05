// Where the verifier locates a piece of a replayed session among candidate
// words, and each token's aligned frames:
//
//   dart run tool/acoustic_verification/locate_check.dart <pack_tag> \
//       <ayahId> <firstWord> <lastWord> <fromFrame> <toFrame>
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:tahfeez_ai/ai/acoustic/ctc.dart';
import 'package:tahfeez_ai/ai/acoustic/quran_acoustic_model.dart';
import 'package:tahfeez_ai/ai/acoustic/quran_acoustic_verifier.dart';
import 'package:tahfeez_ai/ai/acoustic/quran_phonetic_reference.dart';

const _results = 'tool/acoustic_verification/model_work/artifacts/results';

void main(List<String> args) {
  final tag = args[0];
  final ayahId = int.parse(args[1]);
  final w0 = int.parse(args[2]), w1 = int.parse(args[3]);
  final f0 = int.parse(args[4]), f1 = int.parse(args[5]);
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
  final ts = reference.words(ayahId, w0, w1);
  stdout.writeln(
    'located: ${const QuranAcousticVerifier().locate(frames, ts)}',
  );
  final startAt = <int>{}, endAt = <int>{};
  for (var k = 0; k < ts.length; k++) {
    if (k == 0 || ts[k - 1].unit != ts[k].unit) startAt.add(k);
    if (k + 1 == ts.length || ts[k + 1].unit != ts[k].unit) endAt.add(k);
  }
  final a = ctcForcedAlign(
    frames,
    [for (final t in ts) t.token],
    optional: [for (final t in ts) t.optional || t.unitFinalVowel],
    startAt: startAt,
    endAt: endAt,
  );
  for (var k = 0; k < ts.length; k++) {
    final s = a.spans[k];
    stdout.writeln(
      'w${ts[k].word.wordIndex + 1} u${ts[k].unit} ${ts[k].symbol} '
      '${s == null ? '-' : '${s.start + f0}..${s.end + f0}'}',
    );
  }
}
