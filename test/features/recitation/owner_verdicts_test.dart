// The owner's own recitations replayed through the whole on-device pipeline
// (tracker, pieces, pronunciation checks): the words wrongly flagged that
// were fixed must stay unflagged, and every session's mistake verdicts must
// not change unnoticed. The audio is personal and stays out of the
// repository: the model's frames for each session (results/<tag>.json/.f32,
// from bench_run.py with STREAM_CFG) and the expected verdicts live in
// model_work/artifacts (git-ignored). Without them, as on CI, these tests
// are skipped.
//
// After a deliberate change to the checks, review the differences these
// tests print, then accept them with:
//   OWNER_VERDICTS_UPDATE=1 flutter test test/features/recitation/owner_verdicts_test.dart
// After a model change, re-run bench_run.py for each pack first.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../../tool/acoustic_verification/replay/session_replay.dart';
import '../../ai/matching/corpus_fixture.dart';

const _results = 'tool/acoustic_verification/model_work/artifacts/results';
final _expectedFile = File(
  'tool/acoustic_verification/model_work/artifacts/owner_verdicts_expected.json',
);

/// A session: its pack, what it holds, and the words (sura:ayah:word,
/// 1-based) said correctly that were once flagged.
typedef _Session = ({String tag, String note, Map<String, String> fixed});

const _sessions = <_Session>[
  (tag: 'owner1102_app', note: '11-02 13:39 Al-Fatiha', fixed: {}),
  (tag: 'owner1102b_app', note: '11-02 13:52 Al-Fatiha', fixed: {}),
  (
    tag: 'owner1102c_app',
    note: '11-02 14:30 Al-Ikhlas–Al-Falaq, a mistake in 113:5',
    fixed: {},
  ),
  (tag: 'owner1102d_app', note: '11-02 14:38 Al-Ikhlas', fixed: {}),
  (
    tag: 'owner1102e_app',
    note: '11-02 15:44 An-Nisa, a word left out',
    fixed: {},
  ),
  (tag: 'owner1102f_app', note: '11-02 20:56 page 600', fixed: {}),
  // owner1102g: the replay harness fails on it (a stream closed early),
  // before 2026-12-05's changes too.
  (tag: 'owner1103_app', note: '11-03 page 598, Al-Bayyinah', fixed: {}),
  (tag: 'owner1107_app', note: '11-07 the isti\'adha, Al-Fatiha', fixed: {}),
  (tag: 'owner1114_app', note: '11-14 Al-Fatiha, Al-Baqarah', fixed: {}),
  (
    tag: 'owner1205_app',
    note: '12-05 11:37 Al-Imran 16–29',
    fixed: {
      '3:21:3': 'يَكْفُرُونَ بِـ: the last fatha before ب heard as a damma',
      '3:24:1': 'ذَٰلِكَ بِـ: the last fatha before ب heard as a damma',
      '3:28:24': 'a stop after it: its last vowel not said',
    },
  ),
  (
    tag: 'owner1205b_app',
    note: '12-05 13:02 Al-Imran 30–52',
    fixed: {
      '3:30:23': 'نَفْسَهُۥ, a short stop (6 silent frames): its damma dropped',
      '3:36:16': 'سَمَّيْتُهَا: the piece cut inside إِنِّى\'s madd',
      '3:38:4': 'رَبَّهُۥ, a quick stop (2 silent frames): its damma dropped',
      '3:47:15': 'يَشَاءُ, a stop: its piece ran into إِذَا\'s «ءِ»',
    },
  ),
  (
    tag: 'owner1205c_app',
    note: '12-05 Al-Imran 54–61 (page 57), Ar-Ra\'d 39',
    fixed: {
      '3:61:22':
          'لَّعْنَتَ ٱللَّهِ: a fatha before Allah\'s lām heard as a damma',
    },
  ),
  (
    tag: 'owner1205d_app',
    note: '12-05 Al-Imran 62–92, Ar-Ra\'d 47',
    fixed: {
      '3:73:10': 'a fatha beside a heavy letter heard as a damma',
      '3:75:32': 'عَلَى ٱللَّهِ: a fatha before Allah (after the wasl hamza)',
      '3:77:21':
          'يَوْمَ ٱلْقِيَامَةِ: a fatha before the article\'s lām, then ق',
    },
  ),
  (
    tag: 'owner1206_app',
    note: '12-06 12:37 Al-Imran 92–108 (pages 62–63)',
    fixed: {
      '3:97:9': 'ءَامِنًا وَلِلَّهِ: the merged و\'s first half heard as ه',
      '3:103:4': 'جَمِيعًا وَلَا: the fatha before the merged و heard -u',
      '3:103:13': 'كُنتُمْ أَعْدَآءً: the hamza after م heard as ف',
    },
  ),
  (
    tag: 'owner1206b_app',
    note: '12-06 12:45 Al-Imran 109–123',
    fixed: {
      '3:120:6': 'تُصِبْكُمْ: a qalqala inside the word',
      '3:123:4': 'بِبَدْرٍ: a qalqala inside the word',
    },
  ),
  (
    tag: 'owner1206c_app',
    note: '12-06 12:50 Al-Imran 124–140 (pages 66–67)',
    fixed: {
      '3:133:9': 'وَٱلْأَرْضُ: its hamza heard as خ',
      '3:134:10': 'ٱلنَّاسِ ۗ: a quick stop (3 frames, blank 60–89%)',
      '3:137:13': 'ٱلْمُكَذِّبِينَ: its م heard as the article\'s ل',
      '3:140:21': 'وَٱللَّهُ: Allah\'s doubled lām heard single',
    },
  ),
  (
    tag: 'owner1207_app',
    note: '12-07 20:34 Al-Imran 166–180',
    fixed: {
      '3:167:18': 'ۗ هُمْ: its ه after a stop heard as ل',
      '3:172:3': 'لِلَّهِ: its ل heard as ت',
      '3:172:10': 'لِلَّذِينَ: a glottal onset heard as ء',
      '3:179:9': 'عَلَيْهِ: its ه heard as the ي before it',
      '3:179:18': 'لِيُطْلِعَكُمْ: its ل after the qalqala ط heard as ج',
      '3:179:30': 'وَرُسُلِهِۦ ۚ: a stop, the piece running on into وَإِن',
    },
  ),
  (
    tag: 'owner1207b_app',
    note: '12-07 20:52 Al-Imran 181–186',
    fixed: {
      '3:186:14': 'ٱلَّذِينَ أَشْرَكُوٓا۟: the heavy fatha on ر heard -u (3.9)',
    },
  ),
  (
    tag: 'owner1207c_app',
    note: '12-07 20:55 Al-Imran 187–194 (page 75)',
    fixed: {
      '3:187:7': 'ٱلْكِتَٰبَ: its qalqala ب heard doubled',
      '3:193:6': 'يُنَادِى لِلْإِيمَٰنِ: its ل heard as the د before',
    },
  ),
  (
    tag: 'owner1207d_app',
    note: '12-07 20:57 Al-Imran 195–200 (page 76)',
    fixed: {},
  ),
  (
    tag: 'owner1207e_app',
    note: '12-07 21:00 An-Nisa 1–19',
    fixed: {
      '4:12:85': 'مِّنَ ٱللَّهِ ۗ وَٱللَّهُ: its kasra rounded for the و',
      '4:12:86': 'وَٱللَّهُ: its و run into the kasra before',
    },
  ),
  (
    tag: 'owner1207f_app',
    note: '12-07 21:09 An-Nisa 20–23 (page 81)',
    fixed: {},
  ),
  (tag: 'owner1209_app', note: '12-09 An-Nisa 27–37', fixed: {}),
  (tag: 'owner1209b_app', note: '12-09 13:36 An-Nisa 38–51', fixed: {}),
  (tag: 'owner1209c_app', note: '12-09 13:48 An-Nisa 83–86', fixed: {}),
  (
    tag: 'owner1211_app',
    note: '12-11 14:17 An-Nisa 100–101',
    fixed: {
      '4:100:27': 'ٱللَّهِ ۗ وَكَانَ: the و heard as a damma on ٱللَّه (8.5)',
    },
  ),
  (
    tag: 'owner1211b_app',
    note: '12-11 14:19 An-Nisa 102–103 (page 95)',
    fixed: {
      '4:102:36': 'فَيَمِيلُونَ: the fatha run into its ي',
      '4:103:7': 'قِيَٰمًا وَقُعُودًا: the fatha after the merged وو',
    },
  ),
  (
    tag: 'owner1211c_app',
    note: '12-11 14:32 An-Nisa 104–147 (the phone\'s marks reviewed)',
    fixed: {
      '4:119:20': 'خُسْرَانًا: a vowel heard on the س before ر',
      '4:128:15': 'صُلْحًا ۚ: a quick stop, marked as a missing idghām',
      '4:131:1': 'وَلِلَّهِ after a stop: the وَ heard as one damma (8.5)',
      '4:135:29': 'تَلْوُۥٓا۟: the و run into its damma, heard as ن (7.4)',
      '4:141:20': 'نَسْتَحْوِذْ: the و heard as a damma on the ح (replay)',
    },
  ),
];

String _ref(String word) {
  // ayahId:wordIndex (0-based) -> sura:ayah:word (1-based)
  final [a, w] = word.split(':').map(int.parse).toList();
  return '${a ~/ 1000}:${a % 1000}:${w + 1}';
}

void main() {
  final update = Platform.environment['OWNER_VERDICTS_UPDATE'] == '1';
  final expected = _expectedFile.existsSync()
      ? (jsonDecode(_expectedFile.readAsStringSync()) as Map)
            .cast<String, Object?>()
      : <String, Object?>{};
  final got = <String, Object?>{};
  final corpus = loadTestCorpus();

  for (final s in _sessions) {
    final meta = File('$_results/${s.tag}.json');
    final f32 = File('$_results/${s.tag}.f32');
    final have = meta.existsSync() && f32.existsSync();
    test(
      '${s.tag}: ${s.note}',
      () async {
        final cases = (jsonDecode(meta.readAsStringSync()) as List)
            .cast<Map<String, Object?>>();
        final bytes = f32.readAsBytesSync();
        final all = bytes.buffer.asFloat32List(0, bytes.length ~/ 4);
        final verdicts = <String>[];
        final flagged = <String>{};
        for (final m in cases) {
          final r = await replaySession(m, all, corpus);
          for (final MapEntry(key: w, value: v) in r.words.entries) {
            if (!v.type.isError) continue;
            final ref = _ref('${w.ayahId}:${w.wordIndex}');
            flagged.add(ref);
            verdicts.add('${m['name']} $ref ${v.type.name}');
          }
        }
        verdicts.sort();
        got[s.tag] = verdicts;
        for (final MapEntry(key: word, value: why) in s.fixed.entries) {
          expect(flagged, isNot(contains(word)), reason: '$word: $why');
        }
        if (update) return;
        final want = (expected[s.tag] as List?)?.cast<String>();
        if (want == null) {
          markTestSkipped('no expected verdicts (OWNER_VERDICTS_UPDATE=1)');
          return;
        }
        final added = verdicts.where((v) => !want.contains(v)).toList();
        final lost = want.where((v) => !verdicts.contains(v)).toList();
        expect(
          [...added.map((v) => '+ $v'), ...lost.map((v) => '- $v')],
          isEmpty,
          reason: 'mistake verdicts changed (+ new, - gone)',
        );
      },
      skip: have ? false : 'no frames for ${s.tag} (git-ignored artifacts)',
      timeout: const Timeout(Duration(minutes: 10)),
    );
  }

  tearDownAll(() {
    if (!update || got.isEmpty) return;
    _expectedFile.writeAsStringSync(
      const JsonEncoder.withIndent(' ').convert({...expected, ...got}),
    );
  });
}
