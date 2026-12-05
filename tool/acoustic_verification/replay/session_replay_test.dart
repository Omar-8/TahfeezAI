// Replays recorded phone sessions through the app's whole on-device
// pipeline — the inference controller (its chunks and pauses), the position
// tracker, the Hifz test and the pronunciation checks — with the session's
// audio as the microphone and, as the model, the frames a stateful run of
// the streaming model computed over it offline (model_work/bench_run.py
// with STREAM_CFG, pack `sessions`). Writes each session's verdicts and the
// pipeline's log to model_work/artifacts/results/replay_<tag>/.
//
//   REPLAY_TAG=sessions_v34s flutter test \
//     tool/acoustic_verification/replay/session_replay_test.dart
//
// Recordings and results stay on this machine (artifacts/ is not in git).
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../../test/ai/matching/corpus_fixture.dart';
import 'session_replay.dart';

const _art = 'tool/acoustic_verification/model_work/artifacts';

void main() {
  final tag = Platform.environment['REPLAY_TAG'] ?? 'sessions_v34s';
  final only = Platform.environment['REPLAY_ONLY'];
  final meta = (jsonDecode(
    File('$_art/results/$tag.json').readAsStringSync(),
  ) as List).cast<Map<String, Object?>>();
  final bytes = File('$_art/results/$tag.f32').readAsBytesSync();
  final all = bytes.buffer.asFloat32List(0, bytes.length ~/ 4);
  final out = Directory('$_art/results/replay_$tag')..createSync();
  final corpus = loadTestCorpus();

  for (final m in meta) {
    final name = m['name']! as String;
    if (only != null && !name.contains(only)) continue;
    test(name, () async {
      final r = await replaySession(
        m,
        all,
        corpus,
        // REPLAY_FREE=1: no range, as reciting from the open page (the
        // start is located, not trusted).
        free: Platform.environment['REPLAY_FREE'] == '1',
      );
      File('${out.path}/$name.json').writeAsStringSync(
        const JsonEncoder.withIndent(' ').convert({
          'session': name,
          'ayahs': m['ayahs'],
          'counts': r.counts,
          'words': [
            for (final MapEntry(key: w, value: v) in r.words.entries)
              {
                'word': '${w.ayahId}:${w.wordIndex}',
                'type': v.type.name,
                'provisional': v.provisional,
                'errors': [for (final e in v.errors) '$e'],
              },
          ],
        }),
      );
      File('${out.path}/$name.log').writeAsStringSync(r.log.join('\n'));
      File(
        '${out.path}/$name.latency.json',
      ).writeAsStringSync(const JsonEncoder.withIndent(' ').convert(r.latency));
      File(
        '${out.path}/$name.early.json',
      ).writeAsStringSync(const JsonEncoder.withIndent(' ').convert(r.early));
    }, timeout: const Timeout(Duration(minutes: 20)));
  }
}
