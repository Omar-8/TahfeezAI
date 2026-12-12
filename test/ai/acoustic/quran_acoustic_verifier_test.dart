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

  test('«ٱللَّهِ» before «وَ»: its kasra rounded or run into the «و», and '
      '«وَ»\'s fatha (owner, 2026-12-07)', () {
    // 4:12 «… وَصِيَّةً مِّنَ ٱللَّهِ ۗ وَٱللَّهُ عَلِيمٌ حَلِيمٌ».
    final ts = reference.ayah(4012);
    final allah = ts.lastIndexWhere(
      (t) => t.word.wordIndex == 84 && t.kind == PhoneticTokenKind.vowel,
    );
    final wa = ts.indexWhere(
      (t) => t.word.wordIndex == 85 && t.kind == PhoneticTokenKind.vowel,
    );
    SoundGroup? of(int k, RecitationErrorType type, String? heard) =>
        SoundGroup.of(
          ts,
          k,
          type,
          heard == null ? null : phoneticClassOf(heard),
        );
    expect(ts[allah].symbol, 'ِ');
    expect(ts[wa - 1].symbol, 'و');
    expect(
      of(allah, RecitationErrorType.wrongVowel, 'ُ'),
      SoundGroup.fathaBeforeLip,
    );
    expect(
      of(allah, RecitationErrorType.missingVowel, 'ڇ'),
      SoundGroup.stopInFlow, // a stop's echo: its own group
    );
    expect(
      of(allah, RecitationErrorType.missingVowel, null),
      SoundGroup.fathaBeforeLip,
    );
    expect(
      of(wa, RecitationErrorType.missingVowel, null),
      SoundGroup.fathaBeforeLip,
    );
    // Heard as a fatha: Allah's ending, judged strictly.
    expect(
      of(allah, RecitationErrorType.wrongVowel, 'َ'),
      SoundGroup.allahEnding,
    );
    // «وَلَا» after a fatha («تَضْحَكُونَ وَلَا», 53:60): its fatha dropped
    // is a mistake (QuranMB).
    final ts2 = reference.ayah(53060);
    final wa2 = ts2.indexWhere(
      (t) => t.word.wordIndex == 1 && t.kind == PhoneticTokenKind.vowel,
    );
    expect(ts2[wa2 - 1].symbol, 'و');
    expect(
      SoundGroup.of(ts2, wa2, RecitationErrorType.missingVowel, null),
      isNot(SoundGroup.fathaBeforeLip),
    );
  });

  group('the owner\'s 4:100–4:103, said right (2026-12-11)', () {
    final damma = phoneticClassOf('ُ'), w = phoneticClassOf('و');
    List<PhonemeVerdict> check(
      List<PhoneticToken> ts,
      List<int> heard, {
      bool tajweed = true,
    }) =>
        QuranAcousticVerifier(thresholds: AcousticThresholds(tajweed: tajweed))
            .verify(clearFrames(heard), ts, openStart: true, openEnd: true);
    bool flagged(List<PhonemeVerdict> vs, int word) =>
        vs.any((v) => v.type.isError && v.token.word.wordIndex == word);

    test('«ٱللَّهِ ۗ وَكَانَ» said fast: the «و» heard as one damma is not '
        'another vowel on «ٱللَّهِ»', () {
      final ts = reference.words(4100, 25, 28);
      final wa = ts.indexWhere((t) => t.word.wordIndex == 27);
      expect((ts[wa - 1].symbol, ts[wa].symbol), ('ِ', 'و'));
      final all = [for (final t in ts) t.token];
      final runIn = [...all.take(wa - 1), damma, ...all.skip(wa + 1)];
      expect(flagged(check(ts, runIn), 26), isFalse);
      // «ٱللَّهُ وَكَانَ», its «و» said: still a mistake.
      final wrong = [...all.take(wa - 1), damma, w, ...all.skip(wa + 1)];
      expect(flagged(check(ts, wrong), 26), isTrue);
    });

    test(
      '«عَذَابًا مُّهِينًا» with a clear «ن»: an idghām mistake, not a wrong '
      'letter — not marked with tajweed off',
      () {
        final ts = reference.words(4102, 60, 61);
        final m = ts.indexWhere((t) => t.word.wordIndex == 61);
        expect(ts[m + 1].geminate, isTrue);
        final heard = [for (final t in ts) t.token];
        heard[m] = phoneticClassOf('ن');
        final on = check(ts, heard).where((v) => v.type.isError).toList();
        expect(on, isNotEmpty);
        expect(on.every((v) => v.rule == TajweedRule.idghamMim), isTrue);
        expect(flagged(check(ts, heard, tajweed: false), 61), isFalse);
      },
    );

    test('«قِيَـٰمًا وَقُعُودًا»: «وَ»\'s fatha after the merged tanween; '
        '«فَيَمِيلُونَ»: the glide\'s', () {
      SoundGroup? missing(List<PhoneticToken> ts, int k) =>
          SoundGroup.of(ts, k, RecitationErrorType.missingVowel, null);
      final a = reference.ayah(4103);
      final wa = a.indexWhere((t) => t.word.wordIndex == 6);
      expect(a[wa].symbol, 'َ');
      expect(missing(a, wa), SoundGroup.fathaBeforeLip);
      final b = reference.ayah(4102);
      final fa = b.indexWhere((t) => t.word.wordIndex == 35);
      expect(b[fa + 2].symbol, 'ي');
      expect(missing(b, fa + 3), SoundGroup.glideVowel);
      expect(missing(b, fa + 1), SoundGroup.reducedVowel);
    });
  });

  group('the owner\'s 4:104–4:147, said right (2026-12-11)', () {
    final damma = phoneticClassOf('ُ'), kasra = phoneticClassOf('ِ');
    List<PhonemeVerdict> check(
      PhoneticSpan span,
      AcousticFrames heard, {
      bool openStart = true,
    }) => const QuranAcousticVerifier().verify(
      heard,
      span.tokens,
      pauses: span.pauses,
      openStart: openStart,
      openEnd: true,
    );
    PhoneticSpan words(int ayahId, int first, int last) => reference.span([
      for (var w = first; w <= last; w++) (ayahId: ayahId, wordIndex: w),
    ]);
    List<int> tokens(PhoneticSpan span) => [
      for (final t in span.tokens) t.token,
    ];
    bool flagged(List<PhonemeVerdict> vs, int word) =>
        vs.any((v) => v.type.isError && v.token.word.wordIndex == word);

    test('4:119 «وَلَأُضِلَّنَّهُمْ وَ»: the next word\'s vowel on its «م»; '
        '«خُسْرَانًا»: a vowel on «س» before «ر»', () {
      final ts = reference.ayah(4119);
      SoundGroup? sukun(int k, int heard) =>
          SoundGroup.of(ts, k, RecitationErrorType.sukunError, heard);
      final m = ts.lastIndexWhere((t) => t.word.wordIndex == 0);
      expect(
        (ts[m].symbol, ts[m + 1].symbol, ts[m + 2].symbol),
        ('م', 'و', 'َ'),
      );
      expect(sukun(m, ts[m + 2].token), SoundGroup.sukunIntoWeak);
      // Another vowel than the next word's: a mistake as before.
      expect(sukun(m, kasra), isNull);
      final s = ts.indexWhere((t) => t.word.wordIndex == 19 && t.symbol == 'س');
      expect(ts[s + 1].symbol, 'ر');
      expect(sukun(s, damma), SoundGroup.sukunBeforeHeavy);
    });

    test(
      '4:128 «صُلْحًا ۚ وَٱلصُّلْحُ»: a quick stop, its «ا» heard, is not an '
      'idghām left out',
      () {
        final span = words(4128, 13, 15);
        final form = span.pauses.values
            .expand((p) => p.splits.entries)
            .singleWhere((e) => e.key == 14)
            .value;
        final stop = form.lastIndexWhere((t) => t.word.wordIndex == 14) + 1;
        final unit = form.first.unit;
        final heard = [
          for (final t in span.tokens)
            if (t.unit < unit) t.token,
        ];
        final at = heard.length + stop;
        heard
          ..addAll([for (final t in form) t.token])
          ..addAll([
            for (final t in span.tokens)
              if (t.unit > unit) t.token,
          ]);
        final vs = check(
          span,
          clearFrames(heard, pauseAfter: at, pauseFrames: 2),
        );
        expect(flagged(vs, 14) || flagged(vs, 15), isFalse);
        // Judged as stopped on (its «ا»), only with the silence after it.
        bool stopped(List<PhonemeVerdict> vs) => vs.any(
          (v) => v.token.word.wordIndex == 14 && v.token.symbol == 'ا',
        );
        expect(stopped(vs), isTrue);
        expect(stopped(check(span, clearFrames(heard))), isFalse);
        // «صُلْحَنْ وَٱلصُّلْحُ», the «ن» said: the idghām is still missing.
        final w = span.tokens.indexWhere((t) => t.geminate && t.symbol == 'و');
        final plain = tokens(span)..[w - 1] = phoneticClassOf('ن');
        final on = check(span, clearFrames(plain));
        expect(flagged(on, 14) || flagged(on, 15), isTrue);
      },
    );

    test('4:131 «وَلِلَّهِ» after a stop: its «وَ» heard as one damma is not a '
        'wrong vowel', () {
      final span = words(4131, 0, 2);
      final all = tokens(span);
      expect((span.tokens[0].symbol, span.tokens[1].symbol), ('و', 'َ'));
      final runIn = [damma, ...all.skip(2)];
      // Judged as joined to 4:130 (its «و» merged there); and without that
      // form, as a «وَ» after a stop inside an ayah.
      for (final s in [span, PhoneticSpan(span.tokens, const {})]) {
        for (final openStart in [false, true]) {
          bool bad(List<int> heard) =>
              flagged(check(s, clearFrames(heard), openStart: openStart), 0);
          expect(bad(runIn), isFalse);
          // «وُلِلَّهِ», its «و» said, and «وِلِلَّهِ»: still mistakes.
          expect(bad([all.first, damma, ...all.skip(2)]), isTrue);
          expect(bad([all.first, kasra, ...all.skip(2)]), isTrue);
        }
      }
    });

    test('4:141 «نَسْتَحْوِذْ»: its «و» heard as a damma on the «ح» is not a '
        'vowel on a sākin letter', () {
      final span = words(4141, 19, 19);
      final ts = span.tokens;
      final h = ts.indexWhere((t) => t.symbol == 'ح');
      expect(ts[h + 1].symbol, 'و');
      // The glide heard mostly as a damma, a trace of «و» (as on the phone).
      final glide = clearFrames(tokens(span));
      for (var f = 1 + (h + 1) * 3; f < 3 + (h + 1) * 3; f++) {
        glide.logProbs[f * glide.classes + ts[h + 1].token] = -1.5;
        glide.logProbs[f * glide.classes + damma] = 0;
      }
      expect(flagged(check(span, glide), 19), isFalse);
      // «نَسْتَحُوِذْ», a damma said before the «و»: still a mistake.
      final said = tokens(span)..insert(h + 1, damma);
      expect(flagged(check(span, clearFrames(said)), 19), isTrue);
    });

    test('4:135 «تَلْوُۥٓا۟»: its «و» run into its own damma is not another '
        'letter', () {
      final span = words(4135, 27, 29);
      final ts = span.tokens;
      final w = ts.indexWhere((t) => t.word.wordIndex == 28 && t.symbol == 'و');
      expect('ُۥ'.contains(ts[w + 1].symbol), isTrue);
      final noon = phoneticClassOf('ن');
      // The «و» not heard, a trace of «ن» in its place (as on the phone).
      final faint = clearFrames(tokens(span));
      for (var f = 1 + w * 3; f < 3 + w * 3; f++) {
        faint.logProbs[f * faint.classes + ts[w].token] = -16;
        faint.logProbs[f * faint.classes + noon] = -8;
        faint.logProbs[f * faint.classes + ctcBlank] = 0;
      }
      expect(flagged(check(span, faint), 28), isFalse);
      // A clear «ن»: still a wrong letter.
      final wrong = tokens(span)..[w] = noon;
      expect(flagged(check(span, clearFrames(wrong)), 28), isTrue);
    });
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

  group('merged and silent letters (owner, 2026-12-06)', () {
    SoundGroup? asDamma(List<PhoneticToken> ts, int k) => SoundGroup.of(
      ts,
      k,
      RecitationErrorType.wrongVowel,
      phoneticClassOf('ُ'),
    );
    int first(
      List<PhoneticToken> ts,
      int word,
      bool Function(PhoneticToken) f,
    ) => ts.indexWhere((t) => t.word.wordIndex == word && f(t));

    test('a tanween merged into و: its fatha is the word\'s last, before a '
        'lip sound', () {
      // 3:103 «جَمِيعًا وَلَا», said «جَمِيعَوَّلَا».
      final a = reference.ayah(3103);
      final merged = first(a, 3, (t) => t.sourceChar == 'ً' && t.symbol == 'و');
      expect(merged, greaterThan(0));
      expect(a[merged - 1].symbol, 'َ');
      expect(asDamma(a, merged - 1), SoundGroup.fathaBeforeLip);
    });

    test('a merged letter\'s first half: only its nūn said is a mistake', () {
      // 3:97 «ءَامِنًا وَلِلَّهِ».
      final a = reference.ayah(3097);
      final k = first(a, 8, (t) => t.sourceChar == 'ً' && t.symbol == 'و');
      expect(k, greaterThan(0));
      final said = [for (final t in a) t.token];
      said[k] = phoneticClassOf('ه'); // the nasal blur heard as «ه»
      expect(
        verifier.verify(clearFrames(said), a)[k].type,
        isNot(RecitationErrorType.wrongLetter),
      );
      said[k] = phoneticClassOf('ن'); // no idghām: a clear nūn
      final v = verifier.verify(clearFrames(said), a)[k];
      expect(v.type, RecitationErrorType.wrongLetter);
      expect(v.rule, TajweedRule.idgham);
    });

    test('a clear tanween (izhār) is judged as any letter', () {
      // 3:144 «مُحَمَّدٌ إِلَّا»: the tanween before a hamza, a plain «ن».
      final a = reference.ayah(3144);
      final k = first(a, 1, (t) => t.sourceChar == 'ٌ' && t.symbol == 'ن');
      expect(a[k].symbol, 'ن');
      final said = [for (final t in a) t.token];
      said[k] = phoneticClassOf('ه');
      expect(
        verifier.verify(clearFrames(said), a)[k].type,
        RecitationErrorType.wrongLetter,
      );
    });

    test('a hamzat al-wasl is not judged', () {
      // 3:73 «هُدَى ٱللَّهِ» with the wasl hamza (a piece starting there).
      final a = reference.ayah(3073);
      final allah = a.indexWhere((t) => t.word.wordIndex == 10);
      final hamza = PhoneticToken(
        token: phoneticClassOf('ء'),
        kind: PhoneticTokenKind.consonant,
        unit: a[allah].unit,
        word: a[allah].word,
        letter: 0,
        sourceChar: 'ٱ',
      );
      final ts = [...a.sublist(0, allah), hamza, ...a.sublist(allah)];
      final said = [for (final t in ts) t.token];
      said[allah] = phoneticClassOf('د');
      expect(
        verifier.verify(clearFrames(said), ts)[allah].type,
        isNot(RecitationErrorType.wrongLetter),
      );
    });

    test('Allah\'s last vowel heard as a fatha: its own group', () {
      // 3:98 «بِـَٔايَـٰتِ ٱللَّهِ».
      final a = reference.ayah(3098);
      final k = a.lastIndexWhere(
        (t) => t.word.wordIndex == 6 && t.symbol == 'ِ',
      );
      expect(
        SoundGroup.of(
          a,
          k,
          RecitationErrorType.wrongVowel,
          phoneticClassOf('َ'),
        ),
        SoundGroup.allahEnding,
      );
      // Heard as a damma: before «وَٱللَّهُ», rounded for the «و» (the
      // owner's 4:12, 2026-12-07); before another letter a case ending.
      expect(asDamma(a, k), SoundGroup.fathaBeforeLip);
      final b = reference.ayah(
        3086,
      ); // «… شَهِدُوٓا۟ … كَيْفَ يَهْدِى ٱللَّهُ قَوْمًا»
      final m = b.lastIndexWhere(
        (t) => t.word.wordIndex == 2 && t.kind == PhoneticTokenKind.vowel,
      );
      expect(b[m - 1].symbol, 'ه');
      expect(
        SoundGroup.of(
          b,
          m,
          RecitationErrorType.wrongVowel,
          phoneticClassOf('ِ'),
        ),
        SoundGroup.wordFinalVowel,
      );
    });

    test('a hamza after a closing lip heard as «ف»: a similar letter', () {
      // 3:103 «كُنتُمْ أَعْدَآءً».
      final a = reference.ayah(3103);
      final k = first(a, 12, (t) => t.symbol == 'ء');
      SoundGroup? asFa(int k) => SoundGroup.of(
        a,
        k,
        RecitationErrorType.wrongLetter,
        phoneticClassOf('ف'),
      );
      expect(asFa(k), SoundGroup.similarLetter);
      // After a vowel («فَأَلَّفَ»'s hamza): not.
      expect(asFa(first(a, 13, (t) => t.symbol == 'ء')), isNull);
    });

    test('page 67 (owner, 2026-12-06): Allah\'s lām, ل→م, ء→خ', () {
      // 3:140 «وَٱللَّهُ لَا يُحِبُّ»: its doubled lām heard single.
      final a140 = reference.ayah(3140);
      final lam = first(a140, 20, (t) => t.symbol == 'ل' && t.geminate);
      expect(lam, greaterThan(0));
      expect(
        SoundGroup.of(a140, lam, RecitationErrorType.shaddaError, null),
        SoundGroup.allahLam,
      );
      // Not every doubled lām: «ٱلَّذِينَ»'s keeps its own group.
      final a134 = reference.ayah(3134);
      final alladhina = first(a134, 0, (t) => t.symbol == 'ل' && t.geminate);
      expect(
        SoundGroup.of(a134, alladhina, RecitationErrorType.shaddaError, null),
        SoundGroup.relativeLam,
      );
      SoundGroup? letter(List<PhoneticToken> ts, int k, String heard) =>
          SoundGroup.of(
            ts,
            k,
            RecitationErrorType.wrongLetter,
            phoneticClassOf(heard),
          );
      // 3:137 «ٱلْمُكَذِّبِينَ»: its «م» heard as the article's «ل».
      final a137 = reference.ayah(3137);
      expect(
        letter(a137, first(a137, 12, (t) => t.symbol == 'م'), 'ل'),
        SoundGroup.similarLetter,
      );
      // 3:133 «وَٱلْأَرْضُ»: its hamza heard as «خ».
      final a133 = reference.ayah(3133);
      expect(
        letter(a133, first(a133, 8, (t) => t.symbol == 'ء'), 'خ'),
        SoundGroup.phoneWeak,
      );
    });

    test('3:166–180 (owner, 2026-12-07): ه, qalqala bursts, onsets', () {
      SoundGroup? heardAs(List<PhoneticToken> ts, int k, String heard) =>
          SoundGroup.of(
            ts,
            k,
            RecitationErrorType.wrongLetter,
            phoneticClassOf(heard),
          );
      // «عَلَيْهِ» (3:179): its ه heard as the ي before it.
      final a179 = reference.ayah(3179);
      final h = first(a179, 8, (t) => t.symbol == 'ه');
      expect(heardAs(a179, h, 'ي'), SoundGroup.similarLetter);
      // «لِيُطْلِعَكُمْ»: the ل after the qalqala ط heard as ج.
      final l = a179.lastIndexWhere(
        (t) => t.word.wordIndex == 17 && t.symbol == 'ل',
      );
      expect(heardAs(a179, l, 'ج'), SoundGroup.similarLetter);
      // «لِلَّذِينَ» (3:172) starting with a glottal onset.
      final a172 = reference.ayah(3172);
      expect(
        heardAs(a172, first(a172, 9, (t) => t.symbol == 'ل'), 'ء'),
        SoundGroup.similarLetter,
      );
      // «لِلَّهِ»'s ل heard as ت.
      expect(
        heardAs(a172, first(a172, 2, (t) => t.symbol == 'ل'), 'ت'),
        SoundGroup.similarLetter,
      );
      // Still mistakes: a ه heard as another sonorant than the one before
      // it (QuranMB's «لَيْلَهْ» said «لَيْلَيْ», 7:142), and «ٱلْجَٰهِلِينَ»
      // with its wasl hamza said in flow (7:199).
      expect(heardAs(a179, h, 'ل'), isNull);
      final a199 = reference.ayah(7199);
      expect(
        heardAs(a199, first(a199, 6, (t) => t.symbol == 'ل'), 'ء'),
        isNot(SoundGroup.similarLetter),
      );
    });

    test('pages 75–76 (owner, 2026-12-07): a qalqala burst, a carried '
        'sound', () {
      // «ٱلْكِتَٰبَ» (3:187): its ب heard doubled — the qalqala group.
      final a187 = reference.ayah(3187);
      final ba = a187.lastIndexWhere(
        (t) => t.word.wordIndex == 6 && t.symbol == 'ب',
      );
      expect(
        SoundGroup.of(a187, ba, RecitationErrorType.shaddaError, null),
        SoundGroup.qalqala,
      );
      // «يُنَادِى لِلْإِيمَٰنِ» (3:193): its ل heard as the د before.
      final a193 = reference.ayah(3193);
      final lam = first(a193, 5, (t) => t.symbol == 'ل');
      expect(
        SoundGroup.of(
          a193,
          lam,
          RecitationErrorType.wrongLetter,
          phoneticClassOf('د'),
        ),
        SoundGroup.similarLetter,
      );
      // Not a hamza: «كُفُوًا أَحَدٌ» joined, its hamza heard as the «ن».
      final a4 = reference.ayah(112004);
      final hamza = first(a4, 4, (t) => t.symbol == 'ء');
      expect(
        SoundGroup.of(
          a4,
          hamza,
          RecitationErrorType.wrongLetter,
          phoneticClassOf('ن'),
        ),
        isNot(SoundGroup.similarLetter),
      );
    });

    test('a qalqala inside its word needs its own margin more', () {
      // 3:123 «بِبَدْرٍ» (inside the word), «وَلَقَدْ» (its last letter).
      final a = reference.ayah(3123);
      final echoes = [
        for (var k = 0; k < a.length; k++)
          if (a[k].token == phoneticClassOf('ڇ') && a[k].word.wordIndex <= 3) k,
      ];
      expect(echoes.length, 2);
      final said = [
        for (final t in a)
          if (t.token != phoneticClassOf('ڇ')) t.token,
      ];
      List<RecitationErrorType> types(double inWord) {
        final vs = QuranAcousticVerifier(
          thresholds: AcousticThresholds(
            qalqalaError: 0,
            qalqalaInWord: inWord,
          ),
        ).verify(clearFrames(said), a);
        return [for (final k in echoes) vs[k].type];
      }

      expect(types(0), [
        RecitationErrorType.qalqalaMissing,
        RecitationErrorType.qalqalaMissing,
      ]);
      expect(types(1000), [
        RecitationErrorType.qalqalaMissing, // «وَلَقَدْ»: unchanged
        RecitationErrorType.correct,
      ]);
    });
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
