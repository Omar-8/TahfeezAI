import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:tahfeez_ai/ai/acoustic/quran_acoustic_model.dart';
import 'package:tahfeez_ai/ai/acoustic/quran_acoustic_verifier.dart';
import 'package:tahfeez_ai/ai/acoustic/quran_phonetic_reference.dart';
import 'package:tahfeez_ai/quran/domain/models/quran_refs.dart';

import 'acoustic_test_support.dart';

void main() {
  final reference = loadTestReference();
  const verifier = QuranAcousticVerifier();
  // 1:2 «ٱلْحَمْدُ لِلَّهِ رَبِّ ٱلْعَـٰلَمِينَ», words 2–3 in the middle.
  final expected = reference.words(1002, 1, 2); // لِلَّهِ رَبِّ
  List<int> said() => [for (final t in expected) t.token];

  PhonemeVerdict at(List<PhonemeVerdict> vs, String word, int n) => vs
      .where((v) => v.token.word.wordIndex == (word == 'lillahi' ? 1 : 2))
      .elementAt(n);

  List<PhonemeVerdict> verify(List<int> heard) =>
      verifier.verify(clearFrames(heard), expected);

  test('a correct recitation is correct throughout', () {
    final vs = verify(said());
    expect(vs.map((v) => v.type).toSet(), {RecitationErrorType.correct});
  });

  test('damma expected, kasra heard: the letter is right, the vowel wrong', () {
    // «رَبِّ» said «رُبِّ»: first vowel of word 3.
    final heard = said();
    final k = expected.indexWhere(
      (t) => t.word.wordIndex == 2 && t.kind == PhoneticTokenKind.vowel,
    );
    heard[k] = ShortVowel.damma.token;
    final vs = verify(heard);
    expect(at(vs, 'rabbi', 0).type, RecitationErrorType.correct); // ر
    expect(vs[k].type, RecitationErrorType.wrongVowel);
    expect(vs[k].observed, 'DAMMA');
    expect(vs[k].token.sourceChar, 'َ');
    final errors = verifier.errors(vs, const Duration(milliseconds: 40));
    expect(errors.single.word, (ayahId: 1002, wordIndex: 2));
    expect(errors.single.letter, 0); // on ر
  });

  test('a missing shadda is a shadda error', () {
    final heard = said();
    final k = expected.indexWhere((t) => t.word.wordIndex == 2 && t.geminate);
    heard.removeAt(k);
    final vs = verify(heard);
    expect(vs[k].type, RecitationErrorType.shaddaError);
    expect(vs[k].observed, 'NO_SHADDA');
  });

  test('a wrong consonant is a wrong letter', () {
    final heard = said();
    final k = expected.indexWhere(
      (t) => t.word.wordIndex == 2 && t.symbol == 'ر',
    );
    heard[k] = phoneticClassOf('ل');
    final vs = verify(heard);
    expect(vs[k].type, RecitationErrorType.wrongLetter);
    expect(vs[k].observed, 'ل');
  });

  test('a dropped vowel mid-word is a missing vowel', () {
    final heard = said();
    final k = expected.indexWhere(
      (t) => t.word.wordIndex == 2 && t.kind == PhoneticTokenKind.vowel,
    );
    heard.removeAt(k);
    final vs = verify(heard);
    expect(vs[k].type, RecitationErrorType.missingVowel);
  });

  test('weak evidence is uncertain, never a mistake', () {
    final heard = said();
    final k = expected.indexWhere(
      (t) => t.word.wordIndex == 2 && t.kind == PhoneticTokenKind.vowel,
    );
    final frames = clearFrames(heard);
    // The expected fatha and a damma equally likely where it was said.
    final damma = ShortVowel.damma.token;
    for (var f = 0; f < frames.frames; f++) {
      if (frames.at(f, heard[k]) == 0) {
        frames.logProbs[f * frames.classes + heard[k]] = -0.693;
        frames.logProbs[f * frames.classes + damma] = -0.693;
      }
    }
    final vs = verifier.verify(frames, expected);
    expect(vs[k].type, RecitationErrorType.uncertain);
  });

  test("a sound group's margins apply to its own alternatives only", () {
    final heard = said();
    final k = expected.indexWhere(
      (t) => t.word.wordIndex == 2 && t.kind == PhoneticTokenKind.vowel,
    );
    heard.removeAt(k); // a vowel dropped mid-word: clearly missing
    QuranAcousticVerifier withMargins(SoundMargins m) => QuranAcousticVerifier(
      thresholds: AcousticThresholds(sounds: {SoundGroup.reducedVowel: m}),
    );
    final frames = clearFrames(heard);
    // Needing far more evidence to be a mistake, it is only uncertain…
    final loose = withMargins(const SoundMargins(error: 100))
        .verify(frames, expected)[k];
    expect(loose.type, RecitationErrorType.uncertain);
    expect(loose.observed, 'SUKUN');
    // …and far more to be uncertain too, the dropped vowel no longer decides
    // (the other vowels, as unheard as the expected one, still may).
    final passed = withMargins(const SoundMargins(error: 100, uncertain: 100))
        .verify(frames, expected)[k];
    expect(passed.type.isError, isFalse);
    expect(passed.observed, isNot('SUKUN'));
    // Another group's margins leave a wrong letter a wrong letter.
    final letter = said();
    final r = expected.indexWhere(
      (t) => t.word.wordIndex == 2 && t.symbol == 'ر',
    );
    letter[r] = phoneticClassOf('ل');
    expect(
      withMargins(const SoundMargins(error: 100, uncertain: 100))
          .verify(clearFrames(letter), expected)[r]
          .type,
      RecitationErrorType.wrongLetter,
    );
  });

  test('sound groups: which alternatives are naturally weak evidence', () {
    // 1:7 «صِرَٰطَ ٱلَّذِينَ أَنْعَمْتَ عَلَيْهِمْ …»
    final ts = reference.ayah(1007);
    int find(String symbol, {int word = 0}) =>
        ts.indexWhere((t) => t.symbol == symbol && t.word.wordIndex == word);
    SoundGroup? letter(int k, String heard) => SoundGroup.of(
      ts,
      k,
      RecitationErrorType.wrongLetter,
      phoneticClassOf(heard),
    );
    expect(letter(find('ص'), 'س'), SoundGroup.heavyLight);
    expect(letter(find('ط'), 'ت'), SoundGroup.heavyLight);
    expect(letter(find('ص'), 'ش'), isNull);
    expect(letter(find('ن', word: 2), 'م'), SoundGroup.nasal);
    expect(letter(find('ع', word: 2), 'ء'), SoundGroup.throat);
    expect(letter(find('ر'), 'ل'), SoundGroup.similarLetter);
    expect(letter(find('ت', word: 2), 'ف'), SoundGroup.similarLetter);
    expect(letter(find('ر'), 'ق'), isNull);
    // Phone-weak pairs, one direction each: «ٱلْمَغْضُوبِ»'s ض heard as د and
    // «أَنْعَمْتَ»'s ء heard as ي are judged leniently; ي heard as ء is not,
    // and ض heard as ظ stays a heavy/light pair.
    expect(letter(find('ض', word: 5), 'د'), SoundGroup.phoneWeak);
    expect(letter(find('ء', word: 2), 'ي'), SoundGroup.phoneWeak);
    expect(letter(find('ي', word: 3), 'ء'), isNull);
    expect(letter(find('ض', word: 5), 'ظ'), SoundGroup.heavyLight);
    final vowel = ts.indexWhere((t) => t.kind == PhoneticTokenKind.vowel);
    expect(
      SoundGroup.of(ts, vowel, RecitationErrorType.missingVowel, null),
      SoundGroup.reducedVowel,
    );
    final last = ts.indexWhere((t) => t.unitFinalVowel);
    expect(
      SoundGroup.of(ts, last, RecitationErrorType.missingVowel, null),
      SoundGroup.finalVowel,
    );
    expect(
      SoundGroup.of(ts, vowel, RecitationErrorType.wrongVowel, null),
      isNull,
    );
    // 112:3 «لَمْ يَلِدْ وَلَمْ يُولَدْ»: د with sukun, a qalqala letter.
    final ikhlas = reference.ayah(112003);
    final dal = ikhlas.indexWhere((t) => t.symbol == 'د');
    expect(
      SoundGroup.of(
        ikhlas,
        dal,
        RecitationErrorType.wrongLetter,
        phoneticClassOf('ت'),
      ),
      SoundGroup.qalqala,
    );
  });

  group('a stop at any word, however short (owner, 2026-12-05)', () {
    // 3:38 «رَبَّهُۥ ۖ قَالَ»: stopped after «رَبَّهُۥ», its damma and ṣila
    // not said — the owner's quick stop showed two silent frames.
    final expected = reference.words(3038, 3, 4);
    final units = {for (final t in expected) t.unit};
    final pauses = {
      for (final e in reference.pauseForms(3038).entries)
        if (units.contains(e.key)) e.key: e.value,
    };
    // The two sounds its stop form drops: the damma and the ṣila.
    final damma = expected.lastIndexWhere((t) => t.word.wordIndex == 3) - 1;
    final qaf = expected.indexWhere((t) => t.word.wordIndex == 4);
    // «رَبَّهْ» then «قَالَ»: the damma and the ṣila «ۥ» left out.
    List<int> stopped() => [
      for (var k = 0; k < expected.length; k++)
        if (k < damma || k >= qaf) expected[k].token,
    ];
    List<PhonemeVerdict> verify(AcousticFrames frames) =>
        verifier.verify(frames, expected, pauses: pauses);
    List<PhonemeVerdict> mistakesOf(List<PhonemeVerdict> vs, int word) => [
      for (final v in vs)
        if (v.type.isError && v.token.word.wordIndex == word) v,
    ];

    test('two silent frames after it: a stop, its last vowel not said', () {
      // clearFrames leaves a blank after each sound; one more: two.
      final frames = clearFrames(stopped(), pauseAfter: damma, pauseFrames: 1);
      expect(mistakesOf(verify(frames), 3), isEmpty);
    });

    test('said on with no silence: the dropped vowel is a mistake', () {
      final vs = verify(clearFrames(stopped()));
      expect(
        mistakesOf(vs, 3).map((v) => v.type),
        contains(RecitationErrorType.missingVowel),
      );
    });

    test('a blank the model is unsure of is not silence', () {
      final frames = clearFrames(stopped(), pauseAfter: damma, pauseFrames: 1);
      // The two blanks after «ه» at 80%: the gap between two sounds said
      // in flow, not a stop.
      final h = 1 + (damma - 1) * 3; // «ه»'s first frame
      for (final f in [h + 2, h + 3]) {
        for (var c = 0; c < frames.classes; c++) {
          frames.logProbs[f * frames.classes + c] = c == ctcBlank
              ? log(0.8)
              : c == phoneticClassOf('ا')
              ? log(0.2)
              : -20;
        }
      }
      expect(
        mistakesOf(verify(frames), 3).map((v) => v.type),
        contains(RecitationErrorType.missingVowel),
      );
    });

    test('the vowel said before the stop: still correct', () {
      final said = [for (final t in expected) t.token];
      final frames = clearFrames(said, pauseAfter: qaf, pauseFrames: 1);
      expect(mistakesOf(verify(frames), 3), isEmpty);
    });

    test('another vowel said before the stop: still a mistake', () {
      final said = [
        for (var k = 0; k < expected.length; k++)
          k == damma ? phoneticClassOf('ِ') : expected[k].token,
      ];
      final frames = clearFrames(said, pauseAfter: qaf, pauseFrames: 1);
      expect(mistakesOf(verify(frames), 3), isNotEmpty);
    });
  });

  test('a last fatha heard as a damma before ب م و: the lips closing for the '
      'next word (owner, 2026-12-05)', () {
    // 3:21 «إِنَّ ٱلَّذِينَ يَكْفُرُونَ بِـَٔايَـٰتِ ٱللَّهِ …»
    final ts = reference.ayah(3021);
    int lastVowel(int word) => ts.lastIndexWhere(
      (t) => t.word.wordIndex == word && t.kind == PhoneticTokenKind.vowel,
    );
    SoundGroup? heard(int k, String vowel) => SoundGroup.of(
      ts,
      k,
      RecitationErrorType.wrongVowel,
      phoneticClassOf(vowel),
    );
    // «يَكْفُرُونَ» before «بِـَٔايَـٰتِ».
    expect(ts[lastVowel(2)].symbol, 'َ');
    expect(heard(lastVowel(2), 'ُ'), SoundGroup.fathaBeforeLip);
    // Heard as a kasra: a case ending still.
    expect(heard(lastVowel(2), 'ِ'), SoundGroup.wordFinalVowel);
    // «ٱلَّذِينَ» before «يَكْفُرُونَ»: no lip sound next.
    expect(heard(lastVowel(1), 'ُ'), SoundGroup.wordFinalVowel);
  });

  test('a fatha beside a heavy letter heard as a damma: its own group '
      '(owner, 2026-12-05)', () {
    SoundGroup? heard(List<PhoneticToken> ts, int k) => SoundGroup.of(
      ts,
      k,
      RecitationErrorType.wrongVowel,
      phoneticClassOf('ُ'),
    );
    int lastFatha(List<PhoneticToken> ts, int word) =>
        ts.lastIndexWhere((t) => t.word.wordIndex == word && t.symbol == 'َ');
    // 3:61 «لَّعْنَتَ ٱللَّهِ»: before Allah's lām.
    final a61 = reference.ayah(3061);
    expect(heard(a61, lastFatha(a61, 21)), SoundGroup.fathaHeavy);
    // 3:77 «يَوْمَ ٱلْقِيَامَةِ»: the article's lām passed over to «ق».
    final a77 = reference.ayah(3077);
    expect(heard(a77, lastFatha(a77, 20)), SoundGroup.fathaHeavy);
    // 3:75 «عَلَى ٱللَّهِ» with the wasl hamza said (a stop between them).
    final a75 = reference.ayah(3075);
    final k75 = lastFatha(a75, 31);
    final allah = a75.indexWhere((t) => t.word.wordIndex == 32);
    final hamza = PhoneticToken(
      token: phoneticClassOf('ء'),
      kind: PhoneticTokenKind.consonant,
      unit: a75[allah].unit,
      word: a75[allah].word,
      letter: 0,
      sourceChar: 'ٱ',
    );
    final withHamza = [...a75.sublist(0, allah), hamza, ...a75.sublist(allah)];
    expect(heard(withHamza, k75), SoundGroup.fathaHeavy);
    // 2:2 «ذَٰلِكَ ٱلْكِتَٰبُ»: the article then a light «ك» — a case
    // ending still.
    final a2 = reference.ayah(2002);
    expect(heard(a2, lastFatha(a2, 0)), SoundGroup.wordFinalVowel);
  });

  test('a doubled mīm across words said single is idghām into mīm; within '
      'a word a plain shadda', () {
    // The doubled letter said once: its shadda missing.
    TajweedRule? ruleOfSingle(int ayah, int word) {
      final expected = reference.ayah(ayah);
      final k = expected.indexWhere(
        (t) => t.geminate && t.word.wordIndex == word,
      );
      expect(k, greaterThan(0), reason: '$ayah:$word has a doubled letter');
      final said = [
        for (var i = 0; i < expected.length; i++)
          if (i != k) expected[i].token,
      ];
      final v = verifier.verify(clearFrames(said), expected)[k];
      expect(v.type, RecitationErrorType.shaddaError, reason: '$ayah:$word');
      return v.rule;
    }

    // 2:10 «قُلُوبِهِم مَّرَضٌ»: a sākin mīm into «م».
    expect(ruleOfSingle(2010, 2), TajweedRule.idghamMim);
    // 86:6 «خُلِقَ مِن مَّآءٍ دَافِقٍ»: a nūn into «م» — the same check.
    expect(ruleOfSingle(86006, 2), TajweedRule.idghamMim);
    // 2:28 «ثُمَّ»: a shadda within the word, not tajweed.
    expect(ruleOfSingle(2028, 6), isNull);
  });

  test('a hidden nūn said plainly is a mistake: ikhfāʾ and iqlāb', () {
    // 2:10 «فِى قُلُوبِهِم مَّرَضٌ فَزَادَهُمُ … عَذَابٌ أَلِيمٌۢ بِمَا»: the
    // tanween of مَرَضٌ hidden before ف (ں), that of أَلِيمٌ turned to a
    // hidden mīm before ب (۾).
    final expected = reference.ayah(2010);
    for (final hidden in ['ں', '۾']) {
      final k = expected.indexWhere((t) => t.symbol == hidden);
      final said = [for (final t in expected) t.token];
      expect(
        verifier.verify(clearFrames(said), expected)[k].type,
        RecitationErrorType.correct,
        reason: '$hidden said as written',
      );
      said[k] = phoneticClassOf('ن');
      final v = verifier.verify(clearFrames(said), expected)[k];
      expect(v.type, RecitationErrorType.wrongLetter, reason: hidden);
      expect(v.observed, 'ن');
      // A tajweed mistake (its own highlight and alert in the app).
      expect(v.rule, hidden == 'ں' ? TajweedRule.ikhfa : TajweedRule.iqlab);
      final e = verifier.errors([v], const Duration(milliseconds: 40)).single;
      expect(e.isTajweed, isTrue, reason: hidden);
    }
    // A letter said wrong is not.
    final said = [for (final t in expected) t.token];
    final fa = expected.indexWhere((t) => t.symbol == 'ف');
    said[fa] = phoneticClassOf('ث');
    final v = verifier.verify(clearFrames(said), expected)[fa];
    expect(v.type, RecitationErrorType.wrongLetter);
    expect(v.rule, isNull);
  });

  test('with tajweed off, only the letters and vowels are judged', () {
    const plain = QuranAcousticVerifier(
      thresholds: AcousticThresholds(tajweed: false),
    );
    // 2:10: ikhfāʾ and iqlāb said with a plain nūn — fine with tajweed off.
    final ayah10 = reference.ayah(2010);
    for (final hidden in ['ں', '۾']) {
      final k = ayah10.indexWhere((t) => t.symbol == hidden);
      final said = [for (final t in ayah10) t.token];
      said[k] = phoneticClassOf('ن');
      expect(
        plain.verify(clearFrames(said), ayah10)[k].type.isError,
        isFalse,
        reason: hidden,
      );
    }
    // 2:7 «غِشَٰوَةٌ وَلَهُمْ» joined, the tanween's nūn said (no idghām).
    final ayah7 = reference.ayah(2007);
    final merged = ayah7.indexWhere(
      (t) =>
          t.kind == PhoneticTokenKind.consonant &&
          t.sourceChar == 'ٌ' &&
          t.symbol == 'و' &&
          !t.geminate,
    );
    final said7 = [for (final t in ayah7) t.token];
    said7[merged] = phoneticClassOf('ن');
    expect(
      plain.verify(clearFrames(said7), ayah7).where((v) => v.type.isError),
      isEmpty,
    );
    expect(
      verifier.verify(clearFrames(said7), ayah7).where((v) => v.type.isError),
      isNotEmpty,
      reason: 'with tajweed on, it is a mistake',
    );
    // A wrong letter is still a mistake.
    final k = ayah7.indexWhere((t) => t.symbol == 'خ');
    final wrong = [for (final t in ayah7) t.token];
    wrong[k] = phoneticClassOf('ح');
    expect(
      plain.verify(clearFrames(wrong), ayah7)[k].type,
      RecitationErrorType.wrongLetter,
    );
  });

  test('a qalqala letter without its echo is a tajweed mistake', () {
    // 112:3 «لَمْ يَلِدْ وَلَمْ يُولَدْ»: the stop on د — with its echo
    // (ڇ) and without.
    final expected = reference.ayah(112003);
    final k = expected.lastIndexWhere((t) => t.symbol == 'ڇ');
    final withEcho = [for (final t in expected) t.token];
    final without = [...withEcho]..removeAt(k);
    final heard = verifier.verify(clearFrames(withEcho), expected);
    expect(heard[k].type, RecitationErrorType.correct);
    final missing = verifier.verify(clearFrames(without), expected);
    expect(missing[k].type, RecitationErrorType.qalqalaMissing);
    expect(
      const QuranAcousticVerifier(
        thresholds: AcousticThresholds(tajweed: false),
      ).verify(clearFrames(without), expected).where((v) => v.type.isError),
      isEmpty,
      reason: 'tajweed off',
    );
  });

  test('a madd of four counts held for two is a tajweed mistake', () {
    // 5:109 «قَالُوا۟ لَا عِلْمَ لَنَآ إِنَّكَ …»: each madd held its count (the
    // model repeats a long vowel as it is held), then «لَنَآ»'s four-count
    // madd cut to one beat.
    final expected = reference.words(5109, 7, 14);
    final k = expected.indexWhere(
      (t) => t.kind == PhoneticTokenKind.long && t.count == 4,
    );
    List<int> said({required bool cut}) => [
      for (var i = 0; i < expected.length; i++)
        if (expected[i].kind == PhoneticTokenKind.long)
          ...List.filled(
            cut && i == k ? 1 : expected[i].count,
            expected[i].token,
          )
        else
          expected[i].token,
    ];
    final held = verifier.verify(clearFrames(said(cut: false)), expected);
    expect(held[k].type, isNot(RecitationErrorType.maddShort));
    final cut = verifier.verify(clearFrames(said(cut: true)), expected);
    expect(cut[k].type, RecitationErrorType.maddShort);
    expect(
      const QuranAcousticVerifier(
        thresholds: AcousticThresholds(tajweed: false),
      ).verify(clearFrames(said(cut: true)), expected)[k].type,
      isNot(RecitationErrorType.maddShort),
      reason: 'tajweed off',
    );
    // The madd rule alone off; another rule's mistake is still judged.
    const noMadd = QuranAcousticVerifier(
      thresholds: AcousticThresholds(
        tajweedRules: {TajweedRule.ikhfa, TajweedRule.qalqala},
      ),
    );
    expect(
      noMadd.verify(clearFrames(said(cut: true)), expected)[k].type,
      isNot(RecitationErrorType.maddShort),
      reason: 'madd off',
    );
    final ikhfa = expected.indexWhere((t) => t.symbol == 'ں');
    // «أَنتَ»'s hidden noon said as a clear «ن».
    final plain = [
      for (var i = 0; i < expected.length; i++)
        if (expected[i].kind == PhoneticTokenKind.long)
          ...List.filled(
            expected[i].count,
            i == ikhfa ? phoneticClassOf('ن') : expected[i].token,
          )
        else
          expected[i].token,
    ];
    expect(
      noMadd.verify(clearFrames(plain), expected)[ikhfa].type,
      RecitationErrorType.wrongLetter,
      reason: 'ikhfa still on',
    );
    expect(
      const QuranAcousticVerifier(
        thresholds: AcousticThresholds(tajweedRules: {TajweedRule.madd}),
      ).verify(clearFrames(plain), expected)[ikhfa].type,
      isNot(RecitationErrorType.wrongLetter),
      reason: 'ikhfa off',
    );
  });

  test(
    'a madd heard in fewer spikes is still held while its vowel returns',
    () {
      // As a streaming model hears «لَنَآ»'s four-count madd: one clear spike,
      // the vowel returning under the blank at each later beat. Still heard
      // (probability 0.3), it is held its four counts; gone (0.05), cut short.
      final expected = reference.words(5109, 7, 14);
      final k = expected.indexWhere(
        (t) => t.kind == PhoneticTokenKind.long && t.count == 4,
      );
      final said = [
        for (var i = 0; i < expected.length; i++)
          if (expected[i].kind == PhoneticTokenKind.long)
            ...List.filled(expected[i].count, expected[i].token)
          else
            expected[i].token,
      ];
      var at = 0; // the madd's first spike in [said]
      for (var i = 0; i < k; i++) {
        at += expected[i].kind == PhoneticTokenKind.long
            ? expected[i].count
            : 1;
      }
      AcousticFrames ghosts(double p) {
        final f = clearFrames(said);
        final classes = f.classes;
        final alif = expected[k].token;
        // clearFrames: a blank, then each token twice and a blank.
        for (var r = 1; r < 4; r++) {
          for (final frame in [1 + 3 * (at + r), 2 + 3 * (at + r)]) {
            f.logProbs[frame * classes + ctcBlank] = 0;
            f.logProbs[frame * classes + alif] = log(p);
          }
        }
        return f;
      }

      expect(
        verifier.verify(ghosts(0.3), expected)[k].type,
        isNot(RecitationErrorType.maddShort),
      );
      expect(
        verifier.verify(ghosts(0.05), expected)[k].type,
        RecitationErrorType.maddShort,
      );
    },
  );

  test('a word checked alone judges its madd against the session beat', () {
    // 5:109: the whole stretch sets the beat (its two-count madds); then
    // «لَنَآ» alone, its four-count madd cut to one beat, holds no two-count
    // madd of its own — judged only with the session's beat.
    final stretch = reference.words(5109, 7, 14);
    List<int> said(List<PhoneticToken> ts, {int? cut}) => [
      for (var i = 0; i < ts.length; i++)
        if (ts[i].kind == PhoneticTokenKind.long)
          ...List.filled(i == cut ? 1 : ts[i].count, ts[i].token)
        else
          ts[i].token,
    ];
    final meter = BeatMeter();
    verifier.verify(clearFrames(said(stretch)), stretch, beat: meter);
    expect(meter.value, isNotNull);
    final word = reference.words(5109, 10, 10);
    final k = word.indexWhere(
      (t) => t.kind == PhoneticTokenKind.long && t.count == 4,
    );
    final cut = clearFrames(said(word, cut: k));
    expect(
      verifier.verify(cut, word, openStart: true, openEnd: true)[k].type,
      isNot(RecitationErrorType.maddShort),
      reason: 'no beat of its own',
    );
    expect(
      verifier
          .verify(cut, word, openStart: true, openEnd: true, beat: meter)[k]
          .type,
      RecitationErrorType.maddShort,
    );
  });

  test('a word said in another word\'s place is named, not spelled', () {
    // 103:3 «… وَتَوَاصَوْا۟ بِٱلْحَقِّ وَتَوَاصَوْا۟ بِٱلصَّبْرِ»: «بِٱلصَّبْرِ» said
    // where «بِٱلْحَقِّ» belongs.
    final passage = reference.words(103003, 0, 8);
    final byWord = <WordRef, List<PhoneticToken>>{};
    for (final t in passage) {
      (byWord[t.word] ??= []).add(t);
    }
    final haqq = byWord.keys.firstWhere((w) => w.wordIndex == 6);
    final sabr = byWord.keys.firstWhere((w) => w.wordIndex == 8);
    final said = [
      for (final t in passage)
        if (t.word == haqq) ...[
          if (t == byWord[haqq]!.first)
            for (final u in byWord[sabr]!)
              if (!u.optional) u.token,
        ] else if (!t.optional)
          t.token,
    ];
    final frames = clearFrames(said);
    final verdicts = verifier.verify(frames, passage, openEnd: true);
    final swaps = verifier.wordSwaps(frames, verdicts, byWord);
    expect(swaps.map((s) => (s.word, s.said)), [(haqq, sabr)]);
    // Said as written, nothing is swapped.
    final right = clearFrames([
      for (final t in passage)
        if (!t.optional) t.token,
    ]);
    expect(
      verifier.wordSwaps(right, verifier.verify(right, passage), byWord),
      isEmpty,
    );
  });

  test('a vowel kept on «ٱلْقَارِعَةُ» at the ayah\'s stop is a mistake', () {
    // 101:1 ends the ayah: recited alone it stops on «…عَهْ». Said in its
    // flow form with a fatha instead («…عَتَ»), or a damma («…عَتُ»), the
    // stop is not kept.
    final expected = reference.words(101001, 0, 0);
    final stop = [
      for (final t in expected)
        if (!t.optional) t.token,
    ];
    final ta = quranPhoneticVocabulary.indexOf('ت');
    List<int> kept(ShortVowel v) => [
      ...stop.sublist(0, stop.length - 1),
      ta,
      v.token,
    ];
    bool flagged(List<int> said) =>
        verifier.verify(clearFrames(said), expected).any((v) => v.type.isError);
    expect(flagged(stop), isFalse, reason: 'the stop form «…عَهْ»');
    expect(flagged(kept(ShortVowel.fatha)), isTrue);
    expect(flagged(kept(ShortVowel.damma)), isTrue);
  });

  test('two ayahs joined: the end in flow and the next start joined, as a '
      'pair', () {
    // 106:3-4 «…ٱلْبَيْتِ ٱلَّذِىٓ…» said on without a stop: «-bayti-lladhī»,
    // the ت with its kasra and no hamza before «لَّذِي». Judged one unit at a
    // time against the next ayah's fresh start, the kasra read as a sukun
    // mistake.
    final span = reference.span([
      (ayahId: 106003, wordIndex: 3),
      (ayahId: 106004, wordIndex: 0),
    ]);
    final units = {for (final t in span.tokens) t.unit}.toList()..sort();
    List<PhoneticToken> unit(int u) => [
      for (final t in span.tokens)
        if (t.unit == u) t,
    ];
    final end = units.first, next = units.last;
    final joined = [
      ...span.pauses[end]!.apply(
        unit(end),
        stop: false,
        start: false,
        begin: false,
      ),
      ...span.pauses[next]!.apply(
        unit(next),
        stop: false,
        start: false,
        end: false,
      ),
    ];
    final heard = [
      for (final t in joined)
        if (!t.optional) t.token,
    ];
    final verdicts = verifier.verify(
      clearFrames(heard),
      span.tokens,
      pauses: span.pauses,
      openStart: true,
      openEnd: true,
    );
    expect(verdicts.where((v) => v.type.isError), isEmpty);
    // Stopped instead, and started afresh: fine too.
    final stopped = [
      for (final t in [...unit(end), ...unit(next)])
        if (!t.optional) t.token,
    ];
    final cut = unit(end).where((t) => !t.optional).length;
    expect(
      verifier
          .verify(
            clearFrames(stopped, pauseAfter: cut),
            span.tokens,
            pauses: span.pauses,
            openStart: true,
            openEnd: true,
          )
          .where((v) => v.type.isError),
      isEmpty,
    );
  });

  group('an ayah\'s last vowel: dropped at a stop, said when joined', () {
    // The owner's rule (2026-11-02): stopping at an ayah's end, its last
    // vowel may be dropped; said on into the next ayah, it must be the
    // right one («ٱلْقُبُورُ وَحُصِّلَ» for «ٱلْقُبُورِ» went unflagged).
    _Pair pair(WordRef last, WordRef first) {
      final span = reference.span([last, first]);
      final units = {for (final t in span.tokens) t.unit}.toList()..sort();
      List<PhoneticToken> unit(int u) => [
        for (final t in span.tokens)
          if (t.unit == u) t,
      ];
      return (end: unit(units.first), next: unit(units.last), span: span);
    }

    List<int> flowing(_Pair p, {ShortVowel? lastVowel}) {
      final forms = p.span.pauses;
      final end = forms[p.end.first.unit]!.apply(
        p.end,
        stop: false,
        start: false,
        begin: false,
      );
      final next = forms[p.next.first.unit]!.apply(
        p.next,
        stop: false,
        start: false,
        end: false,
      );
      return [
        for (final (i, t) in end.indexed)
          if (!t.optional)
            i == end.length - 1 && lastVowel != null
                ? lastVowel.token
                : t.token,
        for (final t in next)
          if (!t.optional) t.token,
      ];
    }

    List<PhonemeVerdict> errors(_Pair p, AcousticFrames frames) => verifier
        .verify(
          frames,
          p.span.tokens,
          pauses: p.span.pauses,
          openStart: true,
          openEnd: true,
        )
        .where((v) => v.type.isError)
        .toList();

    test('said on with another vowel: a mistake', () {
      // «ٱلْقُبُورِ وَحُصِّلَ» (100:9–10) said «ٱلْقُبُورُ وَحُصِّلَ».
      final p = pair(
        (ayahId: 100009, wordIndex: 6),
        (ayahId: 100010, wordIndex: 0),
      );
      expect(errors(p, clearFrames(flowing(p))), isEmpty);
      // Said weakly, as the owner's: the blank likelier on its frames (the
      // vowel-less stop form then fits better than the joined one).
      final heard = flowing(p, lastVowel: ShortVowel.damma);
      final frames = clearFrames(heard);
      final at = p.end.where((t) => !t.optional).length - 1;
      for (final f in [1 + 3 * at, 2 + 3 * at]) {
        for (var c = 0; c < frames.classes; c++) {
          frames.logProbs[f * frames.classes + c] = c == ctcBlank
              ? log(0.7)
              : c == ShortVowel.damma.token
              ? log(0.25)
              : -20;
        }
      }
      final wrong = errors(p, frames);
      expect(wrong.map((v) => v.type), [RecitationErrorType.wrongVowel]);
      expect(wrong.single.token.word, (ayahId: 100009, wordIndex: 6));
    });

    test('stopped, the vowel dropped: fine', () {
      final p = pair(
        (ayahId: 100009, wordIndex: 6),
        (ayahId: 100010, wordIndex: 0),
      );
      final stopped = [
        for (final t in [...p.end, ...p.next])
          if (!t.optional) t.token,
      ];
      final cut = p.end.where((t) => !t.optional).length;
      expect(
        errors(p, clearFrames(stopped, pauseAfter: cut, pauseFrames: 8)),
        isEmpty,
      );
    });
  });

  // 98:2's end «صُحُفًۭا مُّطَهَّرَةًۭ» joined to 98:3 «فِيهَا»: the tanween
  // hidden in the ف merges the two ayahs' edges into one unit in flow. Its
  // joined form («…رَتَں») was missing from the data, so said joined the
  // ت was a wrong letter (owner, 2026-11-03).
  group('an ayah end joined by a hidden tanween', () {
    final span = reference.span([
      for (var w = 4; w < 6; w++) (ayahId: 98002, wordIndex: w),
      (ayahId: 98003, wordIndex: 0),
    ]);
    final end = span.tokens.firstWhere((t) => t.word.ayahId == 98002).unit;
    final next = span.tokens.firstWhere((t) => t.word.ayahId == 98003).unit;
    List<PhoneticToken> of(int unit) => [
      for (final t in span.tokens)
        if (t.unit == unit) t,
    ];

    test('its joined form is there', () {
      expect(span.pauses[end]?.wasl, isNotNull);
    });

    test('joined: «…رَتَن فِيهَا» is right', () {
      final joined = span.pauses[end]!.apply(
        of(end),
        stop: false,
        start: false,
        end: true,
        begin: false,
      );
      final after = span.pauses[next]?.joined == null
          ? of(next)
          : span.pauses[next]!.apply(
              of(next),
              stop: false,
              start: false,
              end: false,
              begin: true,
            );
      final found = verifier.verify(
        clearFrames([
          for (final t in [...joined, ...after]) t.token,
        ]),
        span.tokens,
        pauses: span.pauses,
      );
      expect(found.where((v) => v.type.isError), isEmpty);
    });

    test('stopped: «…رَهْ», then «فِيهَا», is right', () {
      final stopped = span.pauses[end]!.apply(
        of(end),
        stop: true,
        start: false,
        end: true,
        begin: false,
      );
      final heard = [
        for (final t in [...stopped, ...of(next)]) t.token,
      ];
      final found = verifier.verify(
        clearFrames(heard, pauseAfter: stopped.length - 1),
        span.tokens,
        pauses: span.pauses,
      );
      expect(found.where((v) => v.type.isError), isEmpty);
    });
  });

  test('stopping inside a joined unit is a stop, not a mistake', () {
    // 2:7 «غِشَٰوَةٌ ۖ وَلَهُمْ»: in flow one unit (the tanween merges into the
    // و); stopping after غِشَٰوَةٌ (a waqf mark) it is said «غِشَاوَه», and
    // «وَلَهُمْ» starts afresh.
    final expected = reference.words(2007, 8, 9);
    final unit = expected.first.unit;
    final forms = reference.pauseForms(2007);
    final pauses = {
      for (final e in forms.entries)
        if (expected.any((t) => t.unit == e.key)) e.key: e.value,
    };
    final split = forms[unit]!.splits[8]!;
    final heard = [for (final t in split) t.token];
    final cut = split.indexWhere((t) => t.word.wordIndex == 9);
    final stopped = verifier.verify(
      clearFrames(heard, pauseAfter: cut),
      expected,
      pauses: pauses,
    );
    expect(stopped.where((v) => v.type.isError), isEmpty);
    // The same sounds with no pause between them are judged as said in
    // flow, where «غِشَاوَه» is wrong.
    final flowing = verifier.verify(
      clearFrames(heard),
      expected,
      pauses: pauses,
    );
    expect(flowing.where((v) => v.type.isError), isNotEmpty);
  });

  test('a unit-final vowel dropped at a pause is a pause, not a mistake', () {
    final heard = said();
    final k = expected.indexWhere(
      (t) => t.word.wordIndex == 1 && t.unitFinalVowel,
    );
    heard.removeAt(k);
    // …with a pause after it.
    final vs = verifier.verify(clearFrames(heard, pauseAfter: k), expected);
    expect(vs[k].type, RecitationErrorType.pause);
    // Without the pause the same drop is a mistake.
    expect(verify(heard)[k].type, RecitationErrorType.missingVowel);
  });

  test('two ayahs recited joined are correct, not waqf/ibtida mistakes', () {
    // 1:1's last word and 1:2's first, «ٱلرَّحِيمِ ٱلْحَمْدُ», said without
    // stopping: the kasra of «ٱلرَّحِيمِ» kept, no hamza on «ٱلْحَمْدُ».
    final span = reference.span([
      (ayahId: 1001, wordIndex: 3),
      (ayahId: 1002, wordIndex: 0),
    ]);
    final joined = [
      for (final u in {for (final t in span.tokens) t.unit})
        ...span.pauses[u]!.apply(
          [
            for (final t in span.tokens)
              if (t.unit == u) t,
          ],
          stop: false,
          start: false,
        ),
    ];
    expect(
      joined.map((t) => t.symbol).join(),
      'ررَحِۦمِلحَمدُ',
      reason: 'the phonetizer\'s joined forms',
    );
    final frames = clearFrames([for (final t in joined) t.token]);
    // The audio runs on past 1:2's first word (openEnd).
    final vs = verifier.verify(
      frames,
      span.tokens,
      pauses: span.pauses,
      openEnd: true,
    );
    expect(vs.where((v) => v.type.isError), isEmpty);
    // Without the joined forms, the same audio would be marked wrong.
    final strict = verifier.verify(frames, span.tokens, openEnd: true);
    expect(strict.where((v) => v.type.isError), isNotEmpty);
  });

  test('a qalqala echo is not an added vowel', () {
    // 112:2 «ٱللَّهُ ٱلصَّمَدُ», stopped on: «…صصَمَدڇ», the د with qalqala.
    final words = reference.words(112002, 0, 1);
    final q = words.lastIndexWhere((t) => t.symbol == 'د');
    expect(words[q + 1].symbol, 'ڇ');
    // The echo heard as a short vowel after the د.
    for (final echo in [ShortVowel.fatha, ShortVowel.kasra]) {
      final heard = [for (final t in words) t.token];
      heard[q + 1] = echo.token;
      final vs = verifier.verify(clearFrames(heard), words);
      expect(vs.where((v) => v.type.isError), isEmpty, reason: '$echo');
    }
  });
}

/// An ayah's last unit and the next ayah's first, as in a reference span.
typedef _Pair = ({
  List<PhoneticToken> end,
  List<PhoneticToken> next,
  PhoneticSpan span,
});
