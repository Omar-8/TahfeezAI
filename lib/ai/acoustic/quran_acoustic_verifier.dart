import 'dart:math' as math;

import '../../quran/domain/models/quran_refs.dart';
import 'ctc.dart';
import 'quran_acoustic_model.dart';
import 'quran_phonetic_reference.dart';

/// What the acoustic evidence says about one expected sound.
enum RecitationErrorType {
  correct,
  wrongLetter,
  wrongVowel,
  missingVowel,
  sukunError,
  shaddaError,

  /// A qalqala letter (ق ط ب ج د with sukun or at a stop) said without its
  /// echo (tajweed).
  qalqalaMissing,

  /// A madd of four or six harakat held clearly shorter (tajweed).
  maddShort,

  /// A doubled «ن» / «م» said as a plain doubled letter, its ghunnah not
  /// held (tajweed): [AcousticThresholds.ghunnahHold].
  ghunnahMissing,

  /// Another word of the passage said in this word's place (a word
  /// swapped, out of order, or said instead): its sounds fit the audio
  /// clearly better ([QuranAcousticVerifier.wordSwaps]).
  wrongWord,

  /// The evidence is too weak either way.
  uncertain,

  /// A unit-final vowel dropped at a pause (waqf): not a mistake.
  pause,

  /// An optional tajweed marker not heard: not judged.
  skipped;

  bool get isError =>
      this == wrongLetter ||
      this == wrongVowel ||
      this == missingVowel ||
      this == sukunError ||
      this == shaddaError ||
      this == qalqalaMissing ||
      this == maddShort ||
      this == ghunnahMissing ||
      this == wrongWord;
}

/// Sounds whose evidence is naturally weak, or easily confused with a
/// neighbouring sound, in learners' correct recitation — each may have its
/// own extra margins ([AcousticThresholds.sounds]).
enum SoundGroup {
  /// A doubled letter heard single, or a single one doubled.
  shadda,

  /// The doubled lām of «ٱلَّذِى», «ٱلَّذِينَ» (and «ٱلَّذَانِ»…) heard single:
  /// learners say it right yet light, and it was the commonest false flag
  /// users reported on these words (2026-11-04).
  relativeLam,

  /// A short vowel inside a sound unit heard as reduced to nothing.
  reducedVowel,

  /// The fatha of a «ي» between vowels («فَيَمِيلُونَ») heard as reduced to
  /// nothing: the glide runs into it (the owner's 4:102, 3.2, the larger
  /// model hearing it; 2026-12-11).
  glideVowel,

  /// A word's last sākin letter heard with the vowel of the next word's weak
  /// first letter (و ي ء ه ع: «لَأُضِلَّنَّهُمْ وَ», «كَانَتْ عَلَى»): that
  /// vowel reaches back over it (the owner's 4:119 and 4:103, said right,
  /// 4.1 and 3.2; 2026-12-11).
  sukunIntoWeak,

  /// A sākin letter heard with a vowel before a heavy one in its word
  /// («خُسْرَانًا», the owner's 4:119, said right, 3.4; 2026-12-11).
  sukunBeforeHeavy,

  /// A sound unit's last vowel heard as reduced to nothing (said lightly,
  /// or before a short stop).
  finalVowel,

  /// A heavy letter and its light counterpart (ط ت, ص س, ض د, ظ ذ, ق ك)
  /// or ض and ظ.
  heavyLight,

  /// A qalqala letter (ق ط ب ج د) with sukun or at a stop, heard as
  /// another letter: its echo blurs it.
  qalqala,

  /// ن and م heard as each other.
  nasal,

  /// A hidden nūn or mīm (ikhfāʾ, iqlāb: «ں», «۾») heard as a plain, clear
  /// «ن» / «م» — a nasalisation a streaming model judges with less context.
  hiddenNasal,

  /// The throat letters (ء ع ح ه خ غ) heard as each other.
  throat,

  /// Other letters that sound alike, above all in phone audio (see
  /// [_similar]): a stop's soft release, a weak frication, a sonorant.
  similarLetter,

  /// The letters the on-device model most often hears wrongly in phone audio
  /// while the reciter said them right, each in one direction only (see
  /// [_phoneWeak]: «expected → heard»): judged more leniently.
  phoneWeak,

  /// A word's last vowel said as another short vowel, in flow: a case
  /// ending, said in a frame or two — its evidence is weaker than a vowel's
  /// inside a word.
  wordFinalVowel,

  /// A word's last fatha heard as a damma when the next word begins with a
  /// lip sound (ب م و): the lips already closing or rounding for it colour
  /// the short vowel like a damma (the owner's «يَكْفُرُونَ بِـَٔايَـٰتِ» and
  /// «ذَٰلِكَ بِأَنَّهُمْ», 3:21 and 3:24, said right, heard -u at 5.6 / 3.6;
  /// 2026-12-05). Judged more strictly than [wordFinalVowel].
  ///
  /// Also before «و»: a word's last kasra heard as a damma or not at all,
  /// and «وَ»'s own fatha heard missing (the «و» run into the vowel before
  /// it) — «مِّنَ ٱللَّهِ ۗ وَٱللَّهُ», the owner's 4:12, said right, 3.1–3.6;
  /// 2026-12-07. On the test sets (`pack_flags`) no real mistake lost
  /// (QuranMB 919, Al-Ikhlas 365), correct words flagged Tarteel users'
  /// 200 -> 199, unseen Juz 30 reciters' 1548 -> 1546. (Not Allah's ending
  /// heard as a fatha before «و»: QuranMB 919 -> 905, a common real
  /// mistake; nor «وَ»'s fatha after a fatha, 53:60.)
  fathaBeforeLip,

  /// A fatha heard as a damma beside a heavy sound: on a heavy letter
  /// (خ ص ض غ ط ق ظ ر), or before one, or before the heavy lām of «ٱللَّه»
  /// — said rightly, a heavy fatha is dark, near an «o», and the model
  /// hears a damma (the owner's «لَّعْنَتَ ٱللَّهِ», «عِندَ رَبِّكُمْ»,
  /// «يَوْمَ ٱلْقِيَـٰمَةِ», «يُنظَرُونَ», 3:61–3:91, said right; 2026-12-05).
  /// Judged as a vowel inside a word is (not with a case ending's lower
  /// margin).
  fathaHeavy,

  /// The last vowel of «ٱللَّهِ» / «ٱللَّهُ» heard as a fatha: the long ā
  /// before its short «ه» carries into the vowel (the owner's 1:2, 3:68,
  /// 3:87, 3:98 said right, heard -a at 1.1–6.1; 2026-12-06). Judged more
  /// strictly than [wordFinalVowel] («ٱللَّهَ» for «ٱللَّهِ» is still a
  /// mistake when clear).
  allahEnding,

  /// The doubled lām of «ٱللَّه» heard single: its heavy, held lām said
  /// right reads to the model as one (the owner's 3:86, 3:121, 3:140 at
  /// 4.0–5.2, said right; 2026-12-06).
  allahLam,

  /// A word's last vowel after a qalqala letter heard as a stop on the
  /// letter (its echo) though the next word follows at once.
  stopInFlow;

  /// Which group an alternative pronunciation of [ts]`[k]` belongs to, if
  /// any: [type] the mistake it would be, [heard] its token (a letter, or
  /// the vowel heard on a sākin one).
  static SoundGroup? of(
    List<PhoneticToken> ts,
    int k,
    RecitationErrorType type,
    int? heard,
  ) {
    final t = ts[k];
    switch (type) {
      case RecitationErrorType.shaddaError:
        if (_allahLam(ts, k)) return allahLam;
        // A qalqala letter heard doubled: its burst taken for a second one
        // («ٱلْكِتَٰبَ لَتُبَيِّنُنَّهُۥ», 3:187, said right, 3.9;
        // 2026-12-07).
        if (!t.geminate && _qalqala.contains(t.symbol)) return qalqala;
        return _relativeLam(ts, k) ? relativeLam : shadda;
      case RecitationErrorType.missingVowel
          when heard != null && heard == phoneticClassOf('ڇ'):
        return stopInFlow;
      case RecitationErrorType.missingVowel
          when _intoW(ts, k) || _wRunIn(ts, k):
        return fathaBeforeLip;
      case RecitationErrorType.sukunError:
        return _sukunGroup(ts, k, heard);
      case RecitationErrorType.missingVowel when _afterGlide(ts, k):
        return glideVowel;
      case RecitationErrorType.missingVowel:
        return t.unitFinalVowel ? finalVowel : reducedVowel;
      case RecitationErrorType.wrongVowel
          when heard == phoneticClassOf('َ') && _allahEnding(ts, k):
        return allahEnding;
      case RecitationErrorType.wrongVowel:
        final dark =
            t.symbol == 'َ' &&
            heard == phoneticClassOf('ُ') &&
            _besideHeavy(ts, k);
        for (var j = k + 1; j < ts.length; j++) {
          // A tanween merged into the next word's letter (idghām:
          // «جَمِيعًا وَلَا» as «جَمِيعَوَّلَا»): that letter's first half
          // ends the word, so the vowel is still the word's last.
          if (ts[j].word != t.word || _tanweenMerged(ts[j])) {
            final lip =
                heard == phoneticClassOf('ُ') &&
                (t.symbol == 'َ' && 'بمو'.contains(ts[j].symbol) ||
                    t.symbol == 'ِ' && ts[j].symbol == 'و');
            return lip
                ? fathaBeforeLip
                : dark
                ? fathaHeavy
                : wordFinalVowel;
          }
          if (ts[j].kind != PhoneticTokenKind.marker) {
            return dark ? fathaHeavy : null;
          }
        }
        return dark ? fathaHeavy : wordFinalVowel;
      case RecitationErrorType.wrongLetter when heard != null:
        final a = t.symbol, b = quranPhoneticVocabulary[heard];
        if ('ں۾'.contains(a) && 'نم'.contains(b)) return hiddenNasal;
        if (_phoneWeak.contains('$a$b')) return phoneWeak;
        if (_pairs.contains('$a$b') || _pairs.contains('$b$a')) {
          return heavyLight;
        }
        if ('نم'.contains(a) && 'نم'.contains(b)) return nasal;
        if (_throat.contains(a) && _throat.contains(b)) return throat;
        if (_similar.contains('$a$b') || _similar.contains('$b$a')) {
          return similarLetter;
        }
        // A hamza right after a closing lip («كُنتُمْ أَعْدَآءً»): the lips'
        // release heard as «ف» (the owner's 3:103, said right, 5.0;
        // 2026-12-06).
        if (a == 'ء' && b == 'ف' && _afterLip(ts, k)) return similarLetter;
        // The weak, breathy «ه» heard as the sound before it («عَلَيْهِ»,
        // «فَضْلِهِۦ هُوَ» as «ي»), or starting a word as a sonorant
        // («ۗ هُمْ لِلْكُفْرِ» as «ل») — the owner's 3:179, 3:180, 3:167,
        // said right, 4.2–6.5; 2026-12-07. (Not any sonorant: «لَيْلَةً»'s
        // «ة» said «ي» is QuranMB's real mistake, 7:142.)
        if (a == 'ه' &&
            (b == _soundBefore(ts, k) || (t.letter == 0 && 'لن'.contains(b)))) {
          return similarLetter;
        }
        // A letter after a sākin qalqala letter heard as another one: the
        // echo's burst («لِيُطْلِعَكُمْ»: «ل» as «ج», 5.3; 2026-12-07).
        if (_qalqala.contains(b) && _afterQalqala(ts, k)) return similarLetter;
        // A word's first letter heard as a hamza: a glottal onset when
        // starting afresh («لِلَّذِينَ», 3:172, 5.2; 2026-12-07). Not after
        // a hamzat al-wasl (its letter not the word's first): said there,
        // in flow, it is a mistake (QuranMB's «عَنِ ٱلْجَٰهِلِينَ», 7:199).
        // A word's first letter heard as the last letter of the word before:
        // its sound carried over the boundary («يُنَادِى لِلْإِيمَٰنِ», 3:193:
        // «ل» as «د», 8.1; 2026-12-07). Not a hamza: dropped, the words
        // joined, it is a mistake (Al-Ikhlas learners' «كُفُوًا أَحَدٌ»).
        if (a != 'ء' &&
            (k == 0 || ts[k - 1].word != t.word) &&
            b == _lastLetterBefore(ts, k)) {
          return similarLetter;
        }
        if (b == 'ء' && t.letter == 0 && (k == 0 || ts[k - 1].word != t.word)) {
          return similarLetter;
        }
        final next = k + 1 < ts.length ? ts[k + 1] : null;
        final sakin =
            next == null ||
            next.unit != t.unit ||
            next.kind == PhoneticTokenKind.consonant ||
            next.kind == PhoneticTokenKind.marker;
        if (sakin && !t.geminate && _qalqala.contains(a)) return qalqala;
        return null;
      default:
        return null;
    }
  }

  static const _heavy = 'خصضغطقظر';

  /// [ts]`[k]` a word's last vowel, the next word beginning with «و».
  static bool _intoW(List<PhoneticToken> ts, int k) {
    if (ts[k].kind != PhoneticTokenKind.vowel) return false;
    for (var j = k + 1; j < ts.length; j++) {
      if (ts[j].kind == PhoneticTokenKind.marker) continue;
      return ts[j].word != ts[k].word && ts[j].symbol == 'و';
    }
    return false;
  }

  /// [ts]`[k]` the vowel of a word's first «و», the word before ending in
  /// a kasra or damma (run into a glide: «ٱللَّهِ وَ»), or in a tanween
  /// merged into the «و» (idghām, its long nasal glide carrying into the
  /// vowel: «قِيَـٰمًا وَقُعُودًا», the owner's 4:103, said right, 3.6;
  /// 2026-12-11). Not after a fatha: «تَضْحَكُونَ وْلَا» is QuranMB's real
  /// mistake (53:60).
  static bool _wRunIn(List<PhoneticToken> ts, int k) {
    if (k < 2 || ts[k].kind != PhoneticTokenKind.vowel) return false;
    final w = ts[k - 1];
    if (w.symbol != 'و') return false;
    // The merged «وو» both belong to the tanween's word.
    if (_tanweenMerged(w)) return w.word != ts[k].word;
    return ts[k - 2].word != w.word && 'ُِ'.contains(ts[k - 2].symbol);
  }

  /// [ts]`[k]` the fatha of a single «ي» inside its word, a fatha before it.
  static bool _afterGlide(List<PhoneticToken> ts, int k) =>
      k >= 2 &&
      ts[k].symbol == 'َ' &&
      !ts[k].unitFinalVowel &&
      ts[k - 1].symbol == 'ي' &&
      !ts[k - 1].geminate &&
      ts[k - 2].symbol == 'َ' &&
      ts[k - 2].word == ts[k].word;

  /// [ts]`[k]` a sākin letter, heard with the vowel [heard].
  static SoundGroup? _sukunGroup(List<PhoneticToken> ts, int k, int? heard) {
    for (var j = k + 1; j < ts.length; j++) {
      if (ts[j].kind == PhoneticTokenKind.marker) continue;
      if (ts[j].word == ts[k].word) {
        return _heavy.contains(ts[j].symbol) ? sukunBeforeHeavy : null;
      }
      return 'ويءهع'.contains(ts[j].symbol) &&
              j + 1 < ts.length &&
              ts[j + 1].token == heard
          ? sukunIntoWeak
          : null;
    }
    return null;
  }

  /// A tanween's token merged into the next word's first letter (idghām).
  static bool _tanweenMerged(PhoneticToken t) =>
      t.kind == PhoneticTokenKind.consonant &&
      t.symbol != 'ن' &&
      'ًٌٍ'.contains(t.sourceChar);

  /// [ts]`[k]` the last vowel of «ٱللَّه» («للَاه» then the vowel), its
  /// word's last sound.
  static bool _allahEnding(List<PhoneticToken> ts, int k) {
    String at(int i) => i >= 0 && i < ts.length ? ts[i].symbol : '';
    if (at(k - 1) != 'ه' ||
        at(k - 2) != 'ا' ||
        at(k - 3) != 'َ' ||
        at(k - 4) != 'ل' ||
        at(k - 5) != 'ل') {
      return false;
    }
    for (var j = k + 1; j < ts.length; j++) {
      if (ts[j].word != ts[k].word) return true;
      if (ts[j].kind != PhoneticTokenKind.marker) return false;
    }
    return true;
  }

  /// [ts]`[k]` a lām of «ٱللَّه» («ل» «ل» «َ» «ا» «ه»).
  static bool _allahLam(List<PhoneticToken> ts, int k) {
    String at(int i) => i >= 0 && i < ts.length ? ts[i].symbol : '';
    for (final first in [k - 1, k]) {
      if (at(first) == 'ل' &&
          at(first + 1) == 'ل' &&
          at(first + 2) == 'َ' &&
          at(first + 3) == 'ا' &&
          at(first + 4) == 'ه') {
        return true;
      }
    }
    return false;
  }

  /// The letter heard just before [ts]`[k]` (vowels and markers passed
  /// over; a long «ۦ» / «ۥ» as «ي» / «و»), or `null`.
  static String? _soundBefore(List<PhoneticToken> ts, int k) {
    for (var j = k - 1; j >= 0; j--) {
      final s = ts[j].symbol;
      if (s == 'ۦ') return 'ي';
      if (s == 'ۥ') return 'و';
      if (ts[j].kind == PhoneticTokenKind.consonant) return s;
      if (ts[j].kind == PhoneticTokenKind.vowel ||
          ts[j].kind == PhoneticTokenKind.marker) {
        continue;
      }
      return null;
    }
    return null;
  }

  /// The last letter of the word before [ts]`[k]`'s, or `null`.
  static String? _lastLetterBefore(List<PhoneticToken> ts, int k) {
    for (var j = k - 1; j >= 0; j--) {
      if (ts[j].word == ts[k].word) continue;
      if (ts[j].kind == PhoneticTokenKind.consonant) return ts[j].symbol;
    }
    return null;
  }

  /// [ts]`[k]` right after a sākin qalqala letter (its echo marker between).
  static bool _afterQalqala(List<PhoneticToken> ts, int k) {
    for (var j = k - 1; j >= 0; j--) {
      if (ts[j].kind == PhoneticTokenKind.marker) continue;
      return ts[j].kind == PhoneticTokenKind.consonant &&
          _qalqala.contains(ts[j].symbol);
    }
    return false;
  }

  /// The sound before [ts]`[k]` (markers aside) a lip consonant (ب م).
  static bool _afterLip(List<PhoneticToken> ts, int k) {
    for (var j = k - 1; j >= 0; j--) {
      if (ts[j].kind == PhoneticTokenKind.marker) continue;
      return ts[j].kind == PhoneticTokenKind.consonant &&
          'بم'.contains(ts[j].symbol);
    }
    return false;
  }

  /// The vowel [ts]`[k]` on a heavy letter, or followed by one (the next
  /// letter, a long vowel or markers between), or by the lām of «ٱللَّه»
  /// («للَاه»: heavy after a fatha); a hamzat al-wasl and the article's
  /// silent lām passed over.
  static bool _besideHeavy(List<PhoneticToken> ts, int k) {
    if (k > 0 && _heavy.contains(ts[k - 1].symbol)) return true;
    for (var j = k + 1; j < ts.length; j++) {
      if (ts[j].kind != PhoneticTokenKind.consonant) continue;
      // The hamzat al-wasl of «ٱ» (silent in flow, an optional token).
      if (ts[j].sourceChar == 'ٱ') continue;
      if (_heavy.contains(ts[j].symbol)) return true;
      // The article's silent lām («ٱلْقِيَامَة»): the heavy letter after.
      if (ts[j].symbol == 'ل' &&
          ts[j].letter == 1 &&
          j + 1 < ts.length &&
          ts[j + 1].word == ts[j].word &&
          ts[j + 1].kind == PhoneticTokenKind.consonant &&
          ts[j + 1].symbol != 'ل') {
        continue;
      }
      String at(int i) => i < ts.length ? ts[i].symbol : '';
      return at(j) == 'ل' &&
          at(j + 1) == 'ل' &&
          at(j + 2) == 'َ' &&
          at(j + 3) == 'ا' &&
          at(j + 4) == 'ه';
    }
    return false;
  }

  /// [ts]`[k]` the doubled lām of «ٱلَّذِى» / «ٱلَّذِينَ»: «ل» «ل», a vowel,
  /// then «ذ» (either lām).
  static bool _relativeLam(List<PhoneticToken> ts, int k) {
    String at(int i) => i >= 0 && i < ts.length ? ts[i].symbol : '';
    if (at(k) != 'ل') return false;
    for (final first in [k - 1, k]) {
      if (at(first) != 'ل' || at(first + 1) != 'ل') continue;
      final vowel = first + 2;
      if (vowel < ts.length &&
          ts[vowel].kind == PhoneticTokenKind.vowel &&
          at(vowel + 1) == 'ذ') {
        return true;
      }
    }
    return false;
  }

  static const _pairs = {'طت', 'صس', 'ضد', 'ظذ', 'قك', 'ضظ'};
  static const _throat = 'ءعحهخغ';

  /// ك ء (a stop whose soft release is lost: only its closure is left); the
  /// weak voiceless ف ث ت; the interdentals and their neighbours ذ د, ذ ز,
  /// ث س, ظ ز; ج د; the sonorants ل ن ر; the labials ب م.
  static const _similar = {
    'كء', 'فت', 'فث', 'تث', 'ذد', 'ذز', 'ثس', 'ظز', 'جد', //
    'لن', 'لر', 'نر', 'بم', 'لم', 'لت',
  };
  static const _qalqala = 'قطبجد';

  /// expected → heard, one direction each: on the owner's phone sets, Tarteel
  /// users' recordings and unseen Juz 30 reciters, v3.7's commonest letter
  /// flags on correct recitation (2026-10-21; owner's decision to judge them
  /// more leniently). ث→ت and ل→ن are [similarLetter]s, already at +4.
  static const _phoneWeak = {
    'حه', 'ضد', 'قك', 'ءي', 'ني', 'كق', 'خف', 'ظض', 'لذ', 'ءخ', //
  };
}

/// Extra margins for a [SoundGroup], added to the type's own: a mistake
/// needs [error] more, an uncertain mark [uncertain] more.
class SoundMargins {
  const SoundMargins({this.error = 0, this.uncertain = 0});
  final double error, uncertain;
}

/// The tajweed rules the pronunciation check can judge, each on or off
/// ([AcousticThresholds.tajweedRules]).
enum TajweedRule {
  /// Ikhfāʾ: a sākin nūn or tanween hidden («ں»), not said as a clear «ن».
  ikhfa,

  /// Iqlāb: a nūn or tanween before «ب» turned to a hidden «م» («۾»).
  iqlab,

  /// Ikhfāʾ shafawī: a sākin mīm before «ب» hidden («۾»).
  ikhfaShafawi,

  /// Idghām of a nūn or tanween: merged into the next letter, not said
  /// clearly.
  idgham,

  /// Idghām into a mīm starting the next word: a sākin mīm (idghām shafawī,
  /// «قُلُوبِهِم مَّرَضٌ») or a nūn / tanween («مِن مَّآءٍ») — one long mīm
  /// with its ghunnah, not a single one. (The reference keeps no trace of
  /// which letter merged: the same check for both.)
  idghamMim,

  /// Qalqala: the echo of a sākin «ق ط ب ج د».
  qalqala,

  /// A madd of four or six counts held long enough.
  madd,

  /// A doubled «ن» / «م» held with its ghunnah ([AcousticThresholds
  /// .ghunnahHold]). On by the owner's decision (2026-10-25), after testing
  /// it himself; measured, it also marks many correctly held ghunnahs.
  ghunnah,
}

/// Configurable decision thresholds, in nats of log-likelihood.
class AcousticThresholds {
  const AcousticThresholds({
    this.error = 2.0,
    this.letterError = 2.5,
    this.missingVowelError = 1.0,
    this.sukunError = 1.0,
    this.shaddaError,
    this.correct = 1.0,
    this.pauseFrames = 6,
    this.context = 2,
    this.sounds = const {},
    this.tajweed = true,
    this.qalqalaError = 3,
    this.qalqalaInWord = 0,
    this.maddShare = QuranAcousticVerifier.maddShortShare,
    this.mistakeEntropy,
    this.ghunnahHold,
    this.ghunnahSplit = false,
    this.tajweedRules,
  });

  /// With [tajweed]: a doubled «ن» / «م» heard as two separate sounds (its
  /// letter the likeliest sound twice, something else between, in its frames
  /// and 3 either side) was said without its ghunnah — held, it is one
  /// continuous nasal sound. On QDAT's expert labels for «إِنَّكَ» (held-out
  /// learners), v3.6: missed ghunnah caught 61%, correct ones flagged 5.5%
  /// (`ghunnah_length.dart`).
  final bool ghunnahSplit;

  /// With [tajweed]: the rules judged; `null`: every one.
  final Set<TajweedRule>? tajweedRules;

  /// Whether [rule] is judged.
  bool judges(TajweedRule rule) =>
      tajweed && (tajweedRules?.contains(rule) ?? true);

  /// With [tajweed]: a doubled «ن» / «م» (ghunnah) whose plain letter stays
  /// likely (≥ 30%, its frames and 3 either side) for more than this many of
  /// the reciter's sound lengths here was said without its ghunnah — held,
  /// the nasal sound is not the plain letter. On QDAT's expert labels for
  /// «إِنَّكَ» (5:109, held-out learners), v3.6 at 1.2: missed ghunnah caught
  /// 66.9% (17.4% without), correct ones flagged 2.7%
  /// (`ghunnah_length.dart`). `null`: off.
  final double? ghunnahHold;

  /// A sound's mistake is reported only as uncertain when its frames are
  /// this unsure of anything (their mean entropy, in nats, above it): an
  /// alternative may win there with no clear sound heard. `null`: off.
  final double? mistakeEntropy;

  /// With [tajweed]: a madd of 4 or 6 counts is short when held for less
  /// than this share of its length, in the reciter's beats. (A ghunnah's
  /// length cannot be read this way: the model does not hold the noon's
  /// probability through it - on QDAT nearly every ghunnah held looked short.)
  final double maddShare;

  /// With [tajweed]: a qalqala letter's echo missing needs "said without
  /// it" to beat "said with it" by this much. (On QDAT's expert labels for
  /// the stop on «ٱلْغُيُوبِ», the margin was above 2 for 95% of readers who
  /// left the echo out and 5% of those who did it.)
  final double qalqalaError;

  /// Added to [qalqalaError] for a qalqala letter inside its word (another
  /// letter of the word after it: «بَدْرٍ», «تُصِبْكُمْ»): its echo there is
  /// a brief one, before the next letter, and harder to hear.
  final double qalqalaInWord;

  /// Judge tajweed: a merged or hidden nūn / mīm (idghām, ikhfāʾ, iqlāb)
  /// said plainly is a mistake. Off: only the letters and vowels count.
  final bool tajweed;

  /// Per [SoundGroup], its extra margins.
  final Map<SoundGroup, SoundMargins> sounds;

  /// An alternative pronunciation must beat the expected one by this much
  /// to report a mistake — a wrong vowel, and any type without its own.
  final double error;

  /// …a wrong letter.
  final double letterError;

  /// …a missing vowel, a vowel on a sakin letter, a shadda mistake (the
  /// evidence for each is naturally weaker or stronger; `null` = [error]).
  ///
  /// Defaults tuned on real audio (tool/acoustic_verification/evaluate.dart):
  /// a vowel added or dropped leaves weaker evidence than a swapped one,
  /// so their thresholds are lower — detection of those doubled or tripled
  /// with no extra false alarms on correct recitation — and a wrong letter's
  /// slightly higher.
  final double? missingVowelError, sukunError, shaddaError;

  double errorFor(RecitationErrorType type) => switch (type) {
    RecitationErrorType.wrongLetter => letterError,
    RecitationErrorType.missingVowel => missingVowelError ?? error,
    RecitationErrorType.sukunError => sukunError ?? error,
    RecitationErrorType.shaddaError => shaddaError ?? error,
    _ => error,
  };

  AcousticThresholds copyWith({
    double? error,
    double? letterError,
    double? missingVowelError,
    double? sukunError,
    double? shaddaError,
    double? correct,
    int? pauseFrames,
    Map<SoundGroup, SoundMargins>? sounds,
    bool? tajweed,
    double? qalqalaError,
    double? qalqalaInWord,
    double? maddShare,
    double? mistakeEntropy,
    double? ghunnahHold,
    bool? ghunnahSplit,
    Set<TajweedRule>? tajweedRules,
  }) => AcousticThresholds(
    error: error ?? this.error,
    letterError: letterError ?? this.letterError,
    missingVowelError: missingVowelError ?? this.missingVowelError,
    sukunError: sukunError ?? this.sukunError,
    shaddaError: shaddaError ?? this.shaddaError,
    correct: correct ?? this.correct,
    pauseFrames: pauseFrames ?? this.pauseFrames,
    context: context,
    sounds: sounds ?? this.sounds,
    tajweed: tajweed ?? this.tajweed,
    qalqalaError: qalqalaError ?? this.qalqalaError,
    qalqalaInWord: qalqalaInWord ?? this.qalqalaInWord,
    maddShare: maddShare ?? this.maddShare,
    mistakeEntropy: mistakeEntropy ?? this.mistakeEntropy,
    ghunnahHold: ghunnahHold ?? this.ghunnahHold,
    ghunnahSplit: ghunnahSplit ?? this.ghunnahSplit,
    tajweedRules: tajweedRules ?? this.tajweedRules,
  );

  /// The expected pronunciation must beat every alternative by this much
  /// to count as correct; anything in between is uncertain.
  final double correct;

  /// Blank frames after a sound unit that make a pause (6 × 40 ms).
  final int pauseFrames;

  /// Neighbouring aligned tokens either side in the local rescoring.
  final int context;
}

/// The verdict on one expected token.
class PhonemeVerdict {
  const PhonemeVerdict({
    required this.token,
    required this.type,
    this.span,
    this.confidence = 0,
    this.competitor,
    this.likelihoodRatio = 0,
    this.observed,
    this.rule,
  });

  final PhoneticToken token;
  final RecitationErrorType type;
  final FrameSpan? span;

  /// The tajweed rule the sound was judged against (its mistake was the rule
  /// not kept: a hidden nūn said plainly, a qalqala echo or madd missing);
  /// `null`: a letter or vowel.
  final TajweedRule? rule;

  /// Mean posterior of the expected token over its frames.
  final double confidence;

  /// The most probable other token over those frames.
  final String? competitor;

  /// Best alternative minus expected (log-likelihood); > 0 favours a
  /// mistake.
  final double likelihoodRatio;

  /// What was heard instead: a vowel name, `SUKUN`, a letter,
  /// `NO_SHADDA` / `EXTRA_SHADDA`.
  final String? observed;
}

/// A mistake (or uncertainty) located in the Quran text.
class RecitationError {
  const RecitationError({
    required this.word,
    required this.letter,
    required this.type,
    required this.expected,
    this.observed,
    required this.likelihoodRatio,
    this.start,
    this.end,
    this.rule,
  });

  final WordRef word;

  /// The tajweed rule it is a mistake against, if any ([PhonemeVerdict.rule]).
  final TajweedRule? rule;

  /// A tajweed mistake (a rule not kept, or a ghunnah not held), not a
  /// letter or vowel said wrong.
  bool get isTajweed =>
      rule != null ||
      type == RecitationErrorType.qalqalaMissing ||
      type == RecitationErrorType.maddShort ||
      type == RecitationErrorType.ghunnahMissing;

  /// Base-letter index within the word.
  final int letter;
  final RecitationErrorType type;

  /// The expected phonetic symbol and its Uthmani source character.
  final String expected;
  final String? observed;
  final double likelihoodRatio;

  /// Where in the audio.
  final Duration? start, end;

  @override
  String toString() =>
      '${type.name} ${word.ayahId ~/ 1000}:${word.ayahId % 1000}:'
      '${word.wordIndex + 1} letter ${letter + 1} expected $expected'
      '${observed == null ? '' : ' heard $observed'}'
      ' (llr ${likelihoodRatio.toStringAsFixed(2)})';
}

/// Verifies recitation audio against the expected Quran pronunciation.
///
/// 1. Forced alignment: the acoustic frames are aligned to the *expected*
///    token sequence ([ctcForcedAlign]); unit-final vowels may be dropped
///    only where a pause follows (waqf), tajweed markers are optional.
/// 2. Rescoring: for each expected sound, the frames around it are scored
///    (full CTC probability) with the expected tokens and with each
///    alternative — the other short vowels, no vowel, another letter, a
///    vowel after a sakin letter, a missing or extra shadda. The margin of
///    the best alternative over the expected pronunciation decides:
///    mistake, correct, or — in between — uncertain.
///
/// Confidence comes only from the model's probabilities; weak evidence is
/// never reported as a mistake.
class QuranAcousticVerifier {
  const QuranAcousticVerifier({this.thresholds = const AcousticThresholds()});

  final AcousticThresholds thresholds;

  /// Verifies [expected] (whole sound units) against [frames]. With the
  /// units' [pauses] forms, it first finds where the reciter paused and,
  /// where the audio supports it better, expects the unit as said at that
  /// pause (waqf after, ibtida before). [openStart] / [openEnd]: the audio
  /// was cut mid-recitation on that side, so no pause is assumed there.
  ///
  /// [startInside]: the first unit is only lead-in, its start possibly cut
  /// off — the frames may begin anywhere inside it, not cram it whole into
  /// the frames before the next. (A piece's second of lead-in cut into
  /// «مَآءًۢ بِقَدَرٍ فَأَنشَرْنَا», one unit: all three words were squeezed
  /// into it, «بِهِۦ» pushed onto «بَلْدَةً»'s sounds, and «بَلْدَةً», said
  /// correctly, flagged as another word.) Not for a unit being judged: its
  /// first sound would be free to go unheard.
  List<PhonemeVerdict> verify(
    AcousticFrames frames,
    List<PhoneticToken> expected, {
    Map<int, PauseForms> pauses = const {},
    bool openStart = false,
    bool openEnd = false,
    bool startInside = false,
    BeatMeter? beat,
  }) {
    if (expected.isEmpty) return const [];
    final t = frames.frames;
    var spans = _alignWithWaqf(frames, expected, startInside: startInside);
    final first = <int, int>{}, last = <int, int>{};
    final byUnit = <int, List<PhoneticToken>>{};
    for (var k = 0; k < expected.length; k++) {
      final tok = expected[k];
      (byUnit[tok.unit] ??= []).add(tok);
      final span = spans[k];
      if (span == null) continue;
      first.putIfAbsent(tok.unit, () => span.start);
      last[tok.unit] = span.end;
    }
    final aligned = first.keys.toList()..sort();
    final pauseAfter = <int>{};
    // …and the units followed by a real stop (a waqf, not a breath), or
    // ending the recitation: a separated madd there needs no length.
    final stopAfter = <int>{};
    for (var i = 0; i + 1 < aligned.length; i++) {
      final a = aligned[i], b = aligned[i + 1];
      final gap = first[b]! - last[a]! - 1;
      if (gap >= thresholds.pauseFrames ||
          _shortStop(frames, expected, spans, a, first[b]!, pauses[a])) {
        pauseAfter.add(a);
      }
      if (gap >= stopFrames) stopAfter.add(a);
    }
    if (aligned.isNotEmpty && !openEnd) {
      pauseAfter.add(aligned.last);
      stopAfter.add(aligned.last);
    } else if (aligned.isNotEmpty &&
        _trailingStop(
          frames,
          expected,
          spans,
          aligned.last,
          pauses[aligned.last],
        )) {
      // A piece cut after its last word, mid-ayah: a stop there when silence
      // follows (the owner's «وَرُسُلِهِۦ ۚ», 3:179, then 280 ms of silence).
      pauseAfter.add(aligned.last);
    }
    final starts = <int>{
      for (var i = 0; i + 1 < aligned.length; i++)
        if (pauseAfter.contains(aligned[i])) aligned[i + 1],
      if (aligned.isNotEmpty && !openStart) aligned.first,
    };
    final order = byUnit.keys.toList()..sort();
    final chosen = <PhoneticToken>[];
    // Per unit, a vowel dropped at a stop and the last word said before it
    // (null: the unit's end) — checked below for a different vowel said.
    final finalVowel = <int, (PhoneticToken, int?, bool)>{};
    for (var n = 0; n < order.length; n++) {
      final u = order[n];
      final unit = byUnit[u]!;
      final forms = pauses[u];
      final stop = pauseAfter.contains(u), start = starts.contains(u);
      // The unit as said here: at a pause (waqf / ibtida) or, at an ayah
      // boundary without one, joined to the next / previous ayah.
      // Its ends may each be said at a pause or in flow: every combination
      // of the two edits is a candidate, and the audio decides.
      // The stop/restart forms only where a pause was heard; the joined
      // forms of an ayah's ends are said in flow, pause or not.
      final ends = [(stop, true), if (stop) (false, true), (false, false)];
      final begins = [(start, true), if (start) (false, true), (false, false)];
      final options = <List<PhoneticToken>>[
        if (forms != null)
          for (final (s, e) in ends)
            for (final (st, b) in begins)
              if (e || b)
                forms.apply(unit, stop: s, start: st, end: e, begin: b),
      ].where((o) => !_sameTokens(o, unit)).toList();
      // The ayah's end said on into the next ayah (wasl): judged with the
      // next ayah's start joined to it too (no hamzat al-wasl) — a join is
      // a pair, «ٱلْبَيْتِ ٱلَّذِىٓ» said «-bayti-lladhī».
      final joinedEnds = <List<PhoneticToken>>{
        if (forms?.wasl != null)
          for (final (st, b) in begins)
            forms!.apply(unit, stop: false, start: st, end: true, begin: b),
      };
      // Stopping inside a unit of several words (after a word whose
      // ending joins the next in flow): only where a pause was heard
      // inside it, so in flow the joined form is the one judged.
      if (forms != null &&
          forms.splits.isNotEmpty &&
          first.containsKey(u) &&
          _pauseWithin(frames, first[u]!, last[u]!)) {
        options.addAll(forms.splits.values);
      } else if (forms != null && first.containsKey(u)) {
        // …or a quick stop on a tanween, its long «ا» heard.
        options.addAll([
          for (final MapEntry(key: word, value: form) in forms.splits.entries)
            if (_quickAlifStop(frames, expected, spans, u, word, form)) form,
        ]);
      }
      List<PhoneticToken>? candidate;
      if (options.isNotEmpty && !first.containsKey(u)) {
        candidate = options.first;
      } else if (options.isNotEmpty) {
        final prev = n > 0 ? order[n - 1] : null;
        final next = n + 1 < order.length ? order[n + 1] : null;
        final f0 = math.max(0, (first[prev] ?? first[u]!) - 2);
        final f1 = math.min(t - 1, (last[next] ?? last[u]!) + 2);
        // The previous unit as already chosen (its form may have changed).
        final before = [
          for (final x in chosen)
            if (x.unit == prev) x.token,
        ];
        final after = [
          for (final x in byUnit[next] ?? const <PhoneticToken>[]) x.token,
        ];
        final nextForms = next == null ? null : pauses[next];
        final afterJoined = nextForms?.joined == null
            ? after
            : [
                for (final x in nextForms!.apply(
                  byUnit[next]!,
                  stop: false,
                  start: false,
                  end: false,
                ))
                  x.token,
              ];
        final local = frames.slice(f0, f1);
        double score(List<PhoneticToken> tokens) => ctcLogProbability(local, [
          ...before,
          for (final x in tokens) x.token,
          ...(joinedEnds.any((j) => _sameTokens(j, tokens))
              ? afterJoined
              : after),
        ]);
        var best = score(unit);
        for (final o in options) {
          final s = score(o);
          if (s > best) {
            best = s;
            candidate = o;
          }
        }
      }
      // An ayah's end judged without its last vowel (the stop form, the
      // default): a different vowel said there is still a mistake — at a
      // stop, or said on into the next ayah, where the stop form may fit
      // better than the joined one («ٱلْقُبُورُ وَحُصِّلَ» for «ٱلْقُبُورِ»,
      // owner 2026-11-02). The stop form has no vowel to compare: the
      // joined form's.
      final flowEnd =
          forms?.wasl != null &&
          (candidate == null ||
              !joinedEnds.any((j) => _sameTokens(j, candidate!)));
      if (flowEnd) {
        // The vowel the joined form ends with (the stop form has none).
        final joined = forms!.apply(
          unit,
          stop: false,
          start: false,
          end: true,
          begin: false,
        );
        if (joined.isNotEmpty &&
            joined.last.kind == PhoneticTokenKind.vowel &&
            ShortVowel.ofToken(joined.last.token) != null) {
          // Judged only if said on into the next ayah (decided below).
          finalVowel[u] = (joined.last, null, true);
        }
      }
      if (candidate == null) {
        chosen.addAll(unit);
        continue;
      }
      // Stopped inside the unit, after word k: that word's last vowel (in
      // flow) was dropped at the stop.
      final splitAfter = forms?.splits.entries
          .where((e) => identical(e.value, candidate))
          .firstOrNull
          ?.key;
      if (splitAfter != null) {
        final ofWord = [
          for (final x in unit)
            if (x.word.wordIndex == splitAfter) x,
        ];
        if (ofWord.isNotEmpty &&
            ofWord.last.kind == PhoneticTokenKind.vowel &&
            ShortVowel.ofToken(ofWord.last.token) != null) {
          finalVowel[u] = (ofWord.last, splitAfter, false);
        }
      } else if (stop) {
        for (final x in unit) {
          if (x.unitFinalVowel) finalVowel[u] = (x, null, false);
        }
      }
      chosen.addAll(candidate);
    }
    spans = _alignWithWaqf(frames, chosen, startInside: startInside);
    final out = _verifyAligned(
      frames,
      chosen,
      spans,
      beat,
      stoppedUnits: stopAfter,
      openingWaJoined:
          expected.first.symbol == 'و' &&
          chosen.first.symbol == 'َ' &&
          chosen.first.word == expected.first.word,
    );
    // A different vowel said just before a pause is still a mistake.
    for (final MapEntry(key: u, value: (vowel, lastWord, ayahEnd))
        in finalVowel.entries) {
      final ks = [
        for (var k = 0; k < chosen.length; k++)
          if (chosen[k].unit == u &&
              spans[k] != null &&
              (lastWord == null || chosen[k].word.wordIndex <= lastWord))
            k,
      ];
      if (ks.isEmpty) continue;
      final k = ks.last;
      final lo = math.max(0, k - thresholds.context);
      final f0 = (spans[lo] ?? spans[k])!.start;
      var nextStart = t;
      for (var i = k + 1; i < chosen.length; i++) {
        if (spans[i] != null) {
          nextStart = spans[i]!.start;
          break;
        }
      }
      final f1 = math.min(t - 1, math.min(nextStart - 1, spans[k]!.end + 12));
      // An ayah's end said on into the next: no stop heard — no silence
      // (a weak vowel is not one), no qalqala on its last letter (the
      // stop's «أَحَدْ» before «ٱللَّهُ»), the next word heard.
      final saidOn =
          ayahEnd &&
          nextStart < t &&
          !(chosen[k].kind == PhoneticTokenKind.marker) &&
          !_silenceBetween(frames, spans[k]!.end, nextStart);
      // Stopped there: its stop form, whose last vowel is not said — not
      // judged (what follows is the next ayah's start).
      if (ayahEnd && !saidOn) continue;
      final before = [
        for (var i = lo; i <= k; i++)
          if (spans[i] != null) chosen[i].token,
      ];
      final local = frames.slice(f0, f1);
      // The vowel kept on the flow form's ending too: «ٱلْقَارِعَةَ» said
      // with its ت (not the stop's ه) and a fatha.
      final stem = [
        for (final x in byUnit[u]!.takeWhile((x) => !identical(x, vowel)))
          x.token,
      ];
      final inUnit = [
        for (var i = lo; i <= k; i++)
          if (spans[i] != null && chosen[i].unit == u) i,
      ].length;
      final flow = [
        for (var i = lo; i <= k; i++)
          if (spans[i] != null && chosen[i].unit != u) chosen[i].token,
        ...stem.sublist(math.max(0, stem.length - inUnit)),
      ];
      double said(int v) => math.max(
        ctcLogProbability(local, [...before, v]),
        ctcLogProbability(local, [...flow, v]),
      );
      // At a stop the vowel may be dropped; said on, it may not.
      final ok = saidOn
          ? said(vowel.token)
          : math.max(ctcLogProbability(local, before), said(vowel.token));
      var best = double.negativeInfinity;
      String? observed;
      for (final v in ShortVowel.values) {
        if (v.token == vowel.token) continue;
        final score = said(v.token);
        if (score > best) {
          best = score;
          observed = v.name.toUpperCase();
        }
      }
      final llr = best - ok;
      if (llr > -thresholds.correct) {
        final wrong = llr >= thresholds.error;
        // Said on with another vowel: one mistake, that vowel — not also
        // a vowel said on the stop form's silent last letter.
        if (wrong && saidOn) {
          out.removeWhere(
            (v) =>
                v.type == RecitationErrorType.sukunError &&
                identical(v.token, chosen[k]),
          );
        }
        out.add(
          PhonemeVerdict(
            token: vowel,
            type: wrong
                ? RecitationErrorType.wrongVowel
                : RecitationErrorType.uncertain,
            likelihoodRatio: llr,
            observed: observed,
          ),
        );
      }
    }
    return out;
  }

  /// Which sound units of [candidates] the frames hold — the utterance
  /// aligned with a free start and end at unit boundaries. `null` when it
  /// matches none of them well: the best path through the expected tokens
  /// may cost at most [maxCostPerFrame] (nats per frame) more than the
  /// best unconstrained path. [openStart] / [openEnd]: the audio was cut
  /// mid-recitation on that side, so it may begin / end inside a unit (a
  /// neighbouring word cut in two).
  (int, int)? locate(
    AcousticFrames frames,
    List<PhoneticToken> candidates, {
    double maxCostPerFrame = 0.6,
    bool openStart = false,
    bool openEnd = false,
  }) {
    if (candidates.isEmpty || frames.frames == 0) return null;
    final startAt = <int>{}, endAt = <int>{};
    for (var k = 0; k < candidates.length; k++) {
      if (openStart || k == 0 || candidates[k - 1].unit != candidates[k].unit) {
        startAt.add(k);
      }
      if (openEnd ||
          k + 1 == candidates.length ||
          candidates[k + 1].unit != candidates[k].unit) {
        endAt.add(k);
      }
    }
    final a = ctcForcedAlign(
      frames,
      [for (final t in candidates) t.token],
      optional: [for (final t in candidates) t.optional || t.unitFinalVowel],
      startAt: startAt,
      endAt: endAt,
    );
    var free = 0.0;
    for (var f = 0; f < frames.frames; f++) {
      var best = double.negativeInfinity;
      for (var c = 0; c < frames.classes; c++) {
        best = math.max(best, frames.at(f, c));
      }
      free += best;
    }
    if ((free - a.score) / frames.frames > maxCostPerFrame) return null;
    int? lo, hi;
    for (var k = 0; k < candidates.length; k++) {
      if (a.spans[k] == null) continue;
      lo ??= candidates[k].unit;
      hi = candidates[k].unit;
    }
    return lo == null ? null : (lo, hi!);
  }

  /// The fewest silent frames after a unit's last sound said at a stop (its
  /// waqf form) that make a stop there (80 ms; [AcousticThresholds.pauseFrames]
  /// counts from the end of the vowel that is dropped at the stop).
  static const shortStopFrames = 2;

  /// …or this many frames where silence is the likeliest sound, if less
  /// sure (120 ms: the owner's «ٱلنَّاسِ ۗ وَٱللَّهُ», 3:134, its kasra not
  /// heard at all, then blank at 72 / 89 / 60%; 2026-12-06). On the test
  /// sets (`pack_flags`, against none): real mistakes caught QuranMB 920 ->
  /// 919, Al-Ikhlas 366 -> 365; correct words flagged unseen Juz 30
  /// reciters' 1561 -> 1559, QDAT's 944 -> 943, others unchanged (4 frames:
  /// all unchanged but QDAT's).
  static const shortStopBlankFrames = 3;

  /// log(0.95): a frame the model hears as silence for a short stop.
  static const _silentLogP = -0.0513;

  /// Whether unit [u], the last of a piece cut mid-ayah, ends at a stop:
  /// after the last sound its waqf form keeps, [AcousticThresholds
  /// .pauseFrames] of the next [AcousticThresholds.pauseFrames] + 2 frames
  /// all but certainly silent, none of the dropped sounds heard.
  bool _trailingStop(
    AcousticFrames frames,
    List<PhoneticToken> expected,
    List<FrameSpan?> spans,
    int u,
    PauseForms? forms,
  ) {
    final waqf = forms?.waqf;
    if (waqf == null) return false;
    final ks = [
      for (var k = 0; k < expected.length; k++)
        if (expected[k].unit == u) k,
    ];
    final kept = ks.length - waqf.$1 - 1;
    if (kept < 0) return false;
    final keptEnd = spans[ks[kept]]?.end;
    if (keptEnd == null) return false;
    final need = thresholds.pauseFrames;
    final until = keptEnd + 1 + need + 2;
    if (until > frames.frames) return false;
    final dropped = {for (final k in ks.skip(kept + 1)) expected[k].token};
    var silent = 0;
    for (var f = keptEnd + 1; f < until; f++) {
      var best = ctcBlank;
      for (var c = 1; c < frames.classes; c++) {
        if (frames.at(f, c) > frames.at(f, best)) best = c;
      }
      if (dropped.contains(best)) return false;
      if (frames.at(f, ctcBlank) >= _silentLogP) silent++;
    }
    return silent >= need;
  }

  /// Whether unit [u] may end at a short stop before frame [next] (the next
  /// unit's start): a reciter may stop at any word (owner, 2026-12-05), and
  /// a quick stop there leaves few silent frames — the next word's first
  /// sound heard early, the last one said («رَبَّهُۥ ۖ قَالَ», 3:38: «ه»,
  /// two blank frames, «ق»). Measured from the end of the last sound its
  /// waqf form keeps, none of the dropped sounds heard. The stop form is then a
  /// candidate the audio decides on, not a verdict: a vowel said in flow
  /// still fits the full form better.
  bool _shortStop(
    AcousticFrames frames,
    List<PhoneticToken> expected,
    List<FrameSpan?> spans,
    int u,
    int next,
    PauseForms? forms,
  ) {
    final waqf = forms?.waqf;
    if (waqf == null) return false;
    final ks = [
      for (var k = 0; k < expected.length; k++)
        if (expected[k].unit == u) k,
    ];
    final kept = ks.length - waqf.$1 - 1;
    if (kept < 0) return false;
    final keptEnd = spans[ks[kept]]?.end;
    if (keptEnd == null) return false;
    // The sounds the stop drops (the last vowel, a ṣila) never the likeliest
    // there (the alignment may hand them a neighbour's frame), and the blank
    // all but certain in at least [shortStopFrames] frames: silence, not the
    // blank between two sounds said in flow (on learners' and reciters'
    // fluent clips two blank frames came up 163 times, two at 95% 17; the
    // owner's stops 97-98%).
    final dropped = {for (final k in ks.skip(kept + 1)) expected[k].token};
    var silent = 0, blank = 0;
    for (var f = keptEnd + 1; f < next; f++) {
      var best = ctcBlank;
      for (var c = 1; c < frames.classes; c++) {
        if (frames.at(f, c) > frames.at(f, best)) best = c;
      }
      if (dropped.contains(best)) return false;
      if (best == ctcBlank) blank++;
      if (frames.at(f, ctcBlank) >= _silentLogP) silent++;
    }
    return silent >= shortStopFrames || blank >= shortStopBlankFrames;
  }

  /// A stop inside a sound unit: at least this many silent frames (320 ms;
  /// a reciter's stop is longer than the 160 ms that separates units, and
  /// shorter gaps inside a joined unit are too often just the audio).
  static const stopInsideFrames = 8;

  /// Whether [word] of unit [u], its tanween merged into the next word in
  /// flow, was said with the long «ا» of a stop and a silence
  /// ([shortStopBlankFrames]) after it: «صُلْحًا ۚ وَٱلصُّلْحُ», the owner's
  /// 4:128, stopped for 160 ms and marked as an idghām not made
  /// (2026-12-11).
  bool _quickAlifStop(
    AcousticFrames frames,
    List<PhoneticToken> expected,
    List<FrameSpan?> spans,
    int u,
    int word,
    List<PhoneticToken> form,
  ) {
    final alif = form.lastIndexWhere((x) => x.word.wordIndex == word);
    if (alif < 0 || form[alif].symbol != 'ا') return false;
    int? from, to;
    for (var k = 0; k < expected.length; k++) {
      final x = expected[k], at = spans[k];
      if (at == null || x.unit != u) continue;
      if (x.word.wordIndex == word && x.kind == PhoneticTokenKind.vowel) {
        from = at.start;
      } else if (x.word.wordIndex > word && x.kind == PhoneticTokenKind.vowel) {
        to = at.start;
        break;
      }
    }
    if (from == null || to == null) return false;
    var heard = 0, blank = 0;
    for (var f = from; f < to; f++) {
      var best = ctcBlank;
      for (var c = 1; c < frames.classes; c++) {
        if (frames.at(f, c) > frames.at(f, best)) best = c;
      }
      if (best == form[alif].token) {
        heard++;
        blank = 0;
      } else if (best != ctcBlank) {
        blank = 0;
      } else if (++blank >= shortStopBlankFrames && heard >= 2) {
        return true;
      }
    }
    return false;
  }

  /// Whether frames [from]..[to] hold a stop: a run of at least
  /// [stopInsideFrames] (and [AcousticThresholds.pauseFrames]) frames where
  /// nothing but the blank is likely.
  bool _pauseWithin(AcousticFrames frames, int from, int to) =>
      pauseBetween(frames, from, to);

  /// Whether the reciter stopped between frames [from] and [to] (as
  /// [_pauseWithin]): e.g. between two ayahs, said joined or not. [run]:
  /// the silent frames in a row needed, if not a stop's.
  bool pauseBetween(AcousticFrames frames, int from, int to, {int? run}) {
    final need = run ?? math.max(thresholds.pauseFrames, stopInsideFrames);
    var silent = 0;
    for (var f = from + 1; f < to; f++) {
      var blank = true;
      for (var c = 1; c < frames.classes && blank; c++) {
        if (frames.at(f, c) > frames.at(f, ctcBlank)) blank = false;
      }
      silent = blank ? silent + 1 : 0;
      if (silent >= need) return true;
    }
    return false;
  }

  /// Whether frames [from]..[to] (exclusive) hold a stop's silence: a run
  /// of [AcousticThresholds.pauseFrames] frames where the blank is all but
  /// certain. (A weak vowel between two words keeps the blank likeliest
  /// but not certain: «ٱلْقُبُورُ وَحُصِّلَ», 0.6–0.75.)
  bool _silenceBetween(AcousticFrames frames, int from, int to) {
    const certain = -0.105; // ln 0.9
    var run = 0;
    for (var f = from + 1; f < to; f++) {
      run = frames.at(f, ctcBlank) >= certain ? run + 1 : 0;
      if (run >= thresholds.pauseFrames) return true;
    }
    return false;
  }

  static bool _sameTokens(List<PhoneticToken> a, List<PhoneticToken> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].token != b[i].token || a[i].geminate != b[i].geminate) {
        return false;
      }
    }
    return true;
  }

  /// [stoppedUnits]: the sound units a pause was heard after.
  /// [openingWaJoined]: the first «وَ» here judged as joined to the ayah
  /// before, its «و» merged into that ayah's tanween — only its fatha left.
  List<PhonemeVerdict> _verifyAligned(
    AcousticFrames frames,
    List<PhoneticToken> expected,
    List<FrameSpan?> spans,
    BeatMeter? meter, {
    Set<int> stoppedUnits = const {},
    bool openingWaJoined = false,
  }) {
    final labels = [for (final t in expected) t.token];
    final out = <PhonemeVerdict>[];
    // The reciter's beat: this audio's own, else the session's so far (a
    // word's own check rarely holds the two madds a beat needs).
    final own = thresholds.tajweed ? _beat(frames, expected, spans) : null;
    if (own != null) meter?.add(own);
    final beat = thresholds.tajweed ? own ?? meter?.value : null;
    // The reciter's pace here: frames per aligned sound.
    final aligned = [for (final s in spans) ?s];
    final pace = aligned.length < 4
        ? null
        : (aligned.last.end - aligned.first.start + 1) / aligned.length;
    for (var k = 0; k < expected.length; k++) {
      final t = expected[k];
      final span = spans[k];
      // A long madd held clearly short, against the reciter's own beat —
      // not one ending a unit the reciter stopped after: a separated madd
      // (munfaṣil, or a ṣila before a hamza: «فِيهَآ ۚ أُو۟لَـٰٓئِكَ»,
      // «بِهِۦٓ أَحَدًا») is long only joined to the next word; at a stop
      // it is a natural madd of two.
      if (beat != null &&
          thresholds.judges(TajweedRule.madd) &&
          span != null &&
          t.kind == PhoneticTokenKind.long &&
          t.count >= 4 &&
          _plainOfHidden(t) == null &&
          !(stoppedUnits.contains(t.unit) && _unitFinal(expected, k))) {
        final beats = _held(frames, expected, spans, k) / beat;
        if (beats < thresholds.maddShare * t.count) {
          out.add(
            PhonemeVerdict(
              token: t,
              type: RecitationErrorType.maddShort,
              span: span,
              likelihoodRatio: beats,
              observed: '${beats.round()}',
              rule: TajweedRule.madd,
            ),
          );
          continue;
        }
      }
      // A ghunnah not held: the doubled noon / meem heard as its plain
      // letter for long.
      if (thresholds.judges(TajweedRule.ghunnah) &&
          (thresholds.ghunnahHold != null || thresholds.ghunnahSplit) &&
          pace != null &&
          span != null &&
          t.geminate &&
          (t.token == _noon || t.token == _meem)) {
        var held = 0, pieces = 0;
        var inside = false;
        for (
          var f = math.max(0, span.start - 3);
          f <= math.min(frames.frames - 1, span.end + 3);
          f++
        ) {
          if (frames.at(f, t.token) >= _ghunnahPlainLog) held++;
          var best = 0;
          for (var c = 1; c < frames.classes; c++) {
            if (frames.at(f, c) > frames.at(f, best)) best = c;
          }
          final now = best == t.token;
          if (now && !inside) pieces++;
          inside = now;
        }
        if ((thresholds.ghunnahSplit && pieces >= 2) ||
            (thresholds.ghunnahHold != null &&
                held / pace > thresholds.ghunnahHold!)) {
          out.add(
            PhonemeVerdict(
              token: t,
              type: RecitationErrorType.ghunnahMissing,
              span: span,
              likelihoodRatio: held / pace,
              observed: 'NO_GHUNNAH',
            ),
          );
          continue;
        }
      }
      if (thresholds.judges(TajweedRule.qalqala) &&
          t.optional &&
          t.token == _qalqalaEcho) {
        out.add(_qalqala(frames, expected, spans, labels, k));
        continue;
      }
      if (span == null) {
        out.add(
          t.unitFinalVowel
              ? _atPause(frames, expected, spans, labels, k)
              : PhonemeVerdict(token: t, type: RecitationErrorType.skipped),
        );
        continue;
      }
      var confidence = 0.0;
      final rival = List<double>.filled(frames.classes, 0);
      for (var f = span.start; f <= span.end; f++) {
        confidence += math.exp(frames.at(f, t.token));
        for (var c = 1; c < frames.classes; c++) {
          if (c != t.token) rival[c] += math.exp(frames.at(f, c));
        }
      }
      confidence /= span.end - span.start + 1;
      var best = 1;
      for (var c = 2; c < frames.classes; c++) {
        if (rival[c] > rival[best]) best = c;
      }
      final competitor = quranPhoneticVocabulary[best];
      final alternatives = [
        for (final a in _alternatives(expected, k))
          if (a.rule == null || thresholds.judges(a.rule!)) a,
      ];
      if (alternatives.isEmpty) {
        out.add(
          PhonemeVerdict(
            token: t,
            type: RecitationErrorType.correct,
            span: span,
            confidence: confidence,
            competitor: competitor,
          ),
        );
        continue;
      }
      final (lo, hi, f0, f1) = _window(spans, k, frames.frames);
      final window = [
        for (var i = lo; i <= hi; i++)
          if (spans[i] != null) labels[i],
      ];
      var at = 0;
      for (var i = lo; i < k; i++) {
        if (spans[i] != null) at++;
      }
      final local = frames.slice(f0, f1);
      final base = ctcLogProbability(local, window);
      // The frames read with the «و» here run into a vowel.
      final runInTokens =
          at + 1 < window.length && _intoPlainW(expected, spans, k)
          ? [
              ...window.sublist(0, at),
              ShortVowel.damma.token,
              ...window.sublist(at + 2),
            ]
          : at > 0 && _openingWa(expected, spans, k)
          ? [
              ...window.sublist(0, at - 1),
              ShortVowel.damma.token,
              ...window.sublist(at + 1),
            ]
          : _wIntoDamma(expected, spans, k)
          ? [...window.sublist(0, at), ...window.sublist(at + 1)]
          : at + 1 < window.length && _sukunIntoW(expected, spans, k)
          ? [
              ...window.sublist(0, at + 1),
              ShortVowel.damma.token,
              ...window.sublist(at + 2),
            ]
          : null;
      final runIn = runInTokens == null
          ? null
          : ctcLogProbability(local, runInTokens);
      // Each alternative against its own margins (its type's, plus its
      // sound group's): a mistake if any clears its error margin, else
      // uncertain if any clears its uncertain one. Reported: the one that
      // decided, or the likeliest.
      var bestLlr = double.negativeInfinity;
      var bestAlt = alternatives.first;
      _Alternative? mistake, doubt;
      var mistakeLlr = 0.0, doubtLlr = 0.0;
      for (final alt in alternatives) {
        final seq = [
          ...window.sublist(0, at),
          ...alt.tokens,
          ...window.sublist(at + 1),
        ];
        final said = ctcLogProbability(local, seq);
        // A «و» heard as the vowel beside it: no alternative that explains
        // the frames worse is a mistake.
        if (runIn != null && runIn > said) continue;
        // Nor, on a fatha whose «و» went to the ayah before (not in these
        // sounds), a damma: that is the «و» («حَكِيمًا ۝ وَلِلَّهِ», the owner's
        // 4:131, 8.5; 2026-12-11).
        if (openingWaJoined &&
            k == 0 &&
            alt.tokens.length == 1 &&
            alt.tokens.single == ShortVowel.damma.token) {
          continue;
        }
        final llr = said - base;
        if (llr > bestLlr) {
          bestLlr = llr;
          bestAlt = alt;
        }
        final group = thresholds.sounds.isEmpty
            ? null
            : SoundGroup.of(
                expected,
                k,
                alt.type,
                alt.tokens.length == 1 ||
                        alt.type == RecitationErrorType.sukunError
                    ? alt.tokens.last
                    : null,
              );
        final extra = thresholds.sounds[group] ?? const SoundMargins();
        if (llr >= thresholds.errorFor(alt.type) + extra.error &&
            (mistake == null || llr > mistakeLlr)) {
          mistake = alt;
          mistakeLlr = llr;
        }
        if (llr > -thresholds.correct + extra.uncertain &&
            (doubt == null || llr > doubtLlr)) {
          doubt = alt;
          doubtLlr = llr;
        }
      }
      final decided = mistake ?? doubt ?? bestAlt;
      final llr = mistake != null
          ? mistakeLlr
          : doubt != null
          ? doubtLlr
          : bestLlr;
      final murky =
          mistake != null &&
          thresholds.mistakeEntropy != null &&
          _meanEntropy(frames, span) > thresholds.mistakeEntropy!;
      final type = mistake != null && !murky
          ? mistake.type
          : mistake != null || doubt != null
          ? RecitationErrorType.uncertain
          : RecitationErrorType.correct;
      out.add(
        PhonemeVerdict(
          token: t,
          type: type,
          span: span,
          confidence: confidence,
          competitor: competitor,
          likelihoodRatio: llr,
          observed: decided.observed,
          rule: type == RecitationErrorType.correct ? null : decided.rule,
        ),
      );
    }
    return out;
  }

  /// [expected]`[k]` a word's last kasra, the sound aligned after it the
  /// next word's single «و» («ٱللَّهِ ۗ وَكَانَ»). Said fast, the kasra goes
  /// (or is dropped at a quick stop) and the glide is heard as one damma
  /// («ٱللَّهُ كَانَ»): the damma is the «و», not another vowel nor a
  /// missing one — unless a «و» is heard after it too (the owner's 4:100,
  /// 8.5, the larger model hearing «و»; 2026-12-11).
  static bool _intoPlainW(
    List<PhoneticToken> expected,
    List<FrameSpan?> spans,
    int k,
  ) {
    if (expected[k].symbol != 'ِ') return false;
    for (var j = k + 1; j < expected.length; j++) {
      if (spans[j] == null) continue;
      return expected[j].symbol == 'و' &&
          expected[j].word != expected[k].word &&
          !(j + 1 < expected.length && expected[j + 1].geminate);
    }
    return false;
  }

  /// [expected]`[k]` the fatha of a word's first «وَ» said after a stop
  /// («وَلِلَّهِ»): its glide, starting from silence, is heard as one damma
  /// (the owner's 4:131, 6.9, the larger model hearing «وَ»; 2026-12-11).
  /// Not in flow: «تَضْحَكُونَ وْلَا» is QuranMB's real mistake (53:60).
  bool _openingWa(List<PhoneticToken> expected, List<FrameSpan?> spans, int k) {
    if (k == 0 || expected[k].symbol != 'َ') return false;
    final w = expected[k - 1], at = spans[k - 1];
    if (at == null ||
        w.symbol != 'و' ||
        w.letter != 0 ||
        w.word != expected[k].word) {
      return false;
    }
    for (var j = k - 2; j >= 0; j--) {
      if (expected[j].word == w.word) return false;
      final before = spans[j];
      if (before != null) {
        return at.start - before.end - 1 >= thresholds.pauseFrames;
      }
    }
    return true;
  }

  /// [expected]`[k]` a «و» inside a word before its own damma («تَلْوُۥٓا۟»):
  /// the same sound twice, heard once (the owner's 4:135, its «و» heard as
  /// «ن», 7.4; 2026-12-11).
  static bool _wIntoDamma(
    List<PhoneticToken> expected,
    List<FrameSpan?> spans,
    int k,
  ) {
    final t = expected[k];
    if (t.symbol != 'و' ||
        t.geminate ||
        t.letter == 0 ||
        k + 1 >= expected.length) {
      return false;
    }
    final next = expected[k + 1];
    return spans[k + 1] != null &&
        next.word == t.word &&
        !next.geminate &&
        'ُۥ'.contains(next.symbol);
  }

  /// [expected]`[k]` a sākin letter before a «و» with its own vowel in its
  /// word («نَسْتَحْوِذْ»): the glide's start heard as a damma on the letter
  /// (the owner's 4:141, said right, the larger model hearing «و»;
  /// 2026-12-12).
  static bool _sukunIntoW(
    List<PhoneticToken> expected,
    List<FrameSpan?> spans,
    int k,
  ) {
    final t = expected[k];
    if (t.kind != PhoneticTokenKind.consonant || k + 2 >= expected.length) {
      return false;
    }
    final w = expected[k + 1], v = expected[k + 2];
    return spans[k + 1] != null &&
        w.symbol == 'و' &&
        !w.geminate &&
        w.word == t.word &&
        v.word == t.word &&
        v.kind == PhoneticTokenKind.vowel;
  }

  static final _qalqalaEcho = phoneticClassOf('ڇ');
  static final _noon = phoneticClassOf('ن');
  static final _meem = phoneticClassOf('م');
  static final _ghunnahPlainLog = math.log(0.3);

  /// Mean entropy (nats) of [span]'s frames.
  static double _meanEntropy(AcousticFrames frames, FrameSpan span) {
    var sum = 0.0;
    for (var f = span.start; f <= span.end; f++) {
      for (var c = 0; c < frames.classes; c++) {
        final lp = frames.at(f, c);
        sum -= math.exp(lp) * lp;
      }
    }
    return sum / (span.end - span.start + 1);
  }

  /// A madd of 4 or 6 harakat is short when held for less than this share
  /// of its length, in the reciter's own beats (measured while its sound
  /// keeps returning, [_held]). Rechecked on the streaming v3.5
  /// (2026-10-16): on QDAT's held-out learners («لَنَآ إِنَّكَ», 5:109) the
  /// madd held right flagged 0.8% at 0.6–0.7 (1.0% at 0.75), cut short
  /// caught 30.9 / 35.1 / 35.9%; but 0.7 flagged a correct «وَمَآ» (2:4,
  /// 2.67 beats) in the user's own replayed sessions, so 0.65 stays.
  static const maddShortShare = 0.65;

  /// A gap (frames of 40 ms) long enough to be a stop (waqf) rather than a
  /// breath, for a separated madd's length: 720 ms. On QDAT's held-out
  /// learners («لَنَآ ۖ إِنَّكَ», 5:109) the separate madd done right and still
  /// flagged 2.6 -> 0.8%, missed and flagged 39.0 -> 35.1% (160 ms: 25.1%).
  static const stopFrames = 18;

  /// A long sound still heard: its probability at least this, …
  static const heldFloor = 0.15;

  /// … dropping below it for at most this many frames before it returns.
  static const heldGap = 3;

  /// A long sound's length in frames: its aligned span, extended while the
  /// sound keeps coming back ([heldFloor], gaps up to [heldGap]) up to the
  /// next sound's span. A streaming model fires fewer CTC spikes in a long
  /// madd than a whole-clip model does, but still hears it (QDAT's
  /// separate madd, held by the reciter: flagged 2.9% by span, 0.8% so;
  /// the whole-clip model unchanged at 0.5%).
  static int _held(
    AcousticFrames frames,
    List<PhoneticToken> expected,
    List<FrameSpan?> spans,
    int k,
  ) {
    final span = spans[k]!;
    var next = frames.frames;
    for (var i = k + 1; i < expected.length; i++) {
      if (spans[i] case final s?) {
        next = s.start;
        break;
      }
    }
    final floor = math.log(heldFloor);
    var last = span.end, gap = 0;
    for (var f = span.end + 1; f < next; f++) {
      if (frames.at(f, expected[k].token) >= floor) {
        last = f;
        gap = 0;
      } else if (++gap > heldGap) {
        break;
      }
    }
    return last - span.start + 1;
  }

  /// The reciter's beat (one haraka, in frames): half the median length of
  /// the two-count madds aligned here that a short vowel follows in their
  /// unit (one before a stop is often held longer); `null` with fewer than
  /// two of them.
  static double? _beat(
    AcousticFrames frames,
    List<PhoneticToken> expected,
    List<FrameSpan?> spans,
  ) {
    bool beforeVowel(int k) => expected
        .skip(k + 1)
        .takeWhile((u) => u.unit == expected[k].unit)
        .any((u) => u.kind == PhoneticTokenKind.vowel);
    final halves = <double>[
      for (var k = 0; k < expected.length; k++)
        if (expected[k].kind == PhoneticTokenKind.long &&
            expected[k].count == 2 &&
            _plainOfHidden(expected[k]) == null &&
            spans[k] != null &&
            beforeVowel(k))
          _held(frames, expected, spans, k) / 2,
    ]..sort();
    if (halves.length < 2) return null;
    final mid = halves.length ~/ 2;
    return halves.length.isOdd
        ? halves[mid]
        : (halves[mid - 1] + halves[mid]) / 2;
  }

  /// A qalqala letter's echo: the frames around it said with the echo or
  /// without — a mistake if clearly without.
  PhonemeVerdict _qalqala(
    AcousticFrames frames,
    List<PhoneticToken> expected,
    List<FrameSpan?> spans,
    List<int> labels,
    int k,
  ) {
    final t = expected[k];
    final (lo, hi, f0, f1) = _window(spans, k, frames.frames);
    final before = [
      for (var i = lo; i < k; i++)
        if (spans[i] != null) labels[i],
    ];
    final after = [
      for (var i = k + 1; i <= hi; i++)
        if (spans[i] != null) labels[i],
    ];
    final local = frames.slice(f0, f1);
    final llr =
        ctcLogProbability(local, [...before, ...after]) -
        ctcLogProbability(local, [...before, t.token, ...after]);
    // [t] is the echo (an optional marker) after its letter; inside the
    // word when the word's next sound is a letter.
    final next = k + 1 < expected.length ? expected[k + 1] : null;
    final inWord =
        next != null &&
        next.word == t.word &&
        next.kind == PhoneticTokenKind.consonant;
    final missing =
        llr >=
        thresholds.qalqalaError + (inWord ? thresholds.qalqalaInWord : 0);
    return PhonemeVerdict(
      token: t,
      type: missing
          ? RecitationErrorType.qalqalaMissing
          : RecitationErrorType.correct,
      span: spans[k],
      likelihoodRatio: llr,
      observed: missing ? 'NO_QALQALA' : null,
      rule: TajweedRule.qalqala,
    );
  }

  /// A unit-final vowel not heard before a pause is fine (waqf) — unless a
  /// different short vowel was said there.
  PhonemeVerdict _atPause(
    AcousticFrames frames,
    List<PhoneticToken> expected,
    List<FrameSpan?> spans,
    List<int> labels,
    int k,
  ) {
    final t = expected[k];
    final (lo, hi, f0, f1) = _window(spans, k, frames.frames);
    final before = [
      for (var i = lo; i < k; i++)
        if (spans[i] != null) labels[i],
    ];
    final after = [
      for (var i = k + 1; i <= hi; i++)
        if (spans[i] != null) labels[i],
    ];
    final local = frames.slice(f0, f1);
    final ok = math.max(
      ctcLogProbability(local, [...before, ...after]),
      ctcLogProbability(local, [...before, t.token, ...after]),
    );
    var best = double.negativeInfinity;
    String? observed;
    for (final v in ShortVowel.values) {
      if (v.token == t.token) continue;
      final score = ctcLogProbability(local, [...before, v.token, ...after]);
      if (score > best) {
        best = score;
        observed = v.name.toUpperCase();
      }
    }
    final llr = best - ok;
    return PhonemeVerdict(
      token: t,
      type: llr >= thresholds.error
          ? RecitationErrorType.wrongVowel
          : llr <= -thresholds.correct
          ? RecitationErrorType.pause
          : RecitationErrorType.uncertain,
      likelihoodRatio: llr,
      observed: observed,
    );
  }

  /// The mistakes and uncertain sounds, located in the text.
  /// A word must beat the expected one by this (log-likelihood) to be
  /// heard in its place.
  static const swapMargin = 4.0;

  /// Words said as another word of the passage: for each word already
  /// failing on several sounds (two letters, or three mistakes), the whole
  /// passage ([verdicts]' sounds, in order) is scored with that word's
  /// sounds replaced by each other word's in [candidates]; one fitting the
  /// audio better by [swapMargin] was said instead — reported as one word,
  /// not as a run of unlikely letter swaps. Scored over the whole passage,
  /// not the word's own frames: a word whose alignment slipped onto its
  /// neighbour is not "said as the neighbour", since that neighbour's
  /// sounds are already heard where it is.
  List<WordSwap> wordSwaps(
    AcousticFrames frames,
    List<PhonemeVerdict> verdicts,
    Map<WordRef, List<PhoneticToken>> candidates,
  ) {
    final byWord = <WordRef, List<PhonemeVerdict>>{};
    for (final v in verdicts) {
      (byWord[v.token.word] ??= []).add(v);
    }
    List<int> sounds(Iterable<PhoneticToken> ts) => [
      for (final t in ts)
        if (!t.optional) t.token,
    ];
    bool same(List<int> a, List<int> b) {
      if (a.length != b.length) return false;
      for (var i = 0; i < a.length; i++) {
        if (a[i] != b[i]) return false;
      }
      return true;
    }

    final order = [for (final v in verdicts) v.token];
    double? base;
    final out = <WordSwap>[];
    for (final MapEntry(key: word, value: vs) in byWord.entries) {
      final letters = vs
          .where((v) => v.type == RecitationErrorType.wrongLetter)
          .length;
      final mistakes = vs.where((v) => v.type.isError).length;
      if (letters < 2 && mistakes < 3) continue;
      int? lo, hi;
      for (final v in vs) {
        final span = v.span;
        if (span == null) continue;
        lo = lo == null ? span.start : math.min(lo, span.start);
        hi = hi == null ? span.end : math.max(hi, span.end);
      }
      if (lo == null || hi == null) continue;
      // A word cut by the audio's edge is partly missing, not said as
      // another (the app drops such words: cut within 0.3 s).
      if (lo < 8 || hi >= frames.frames - 8) continue;
      final first = order.indexWhere((t) => t.word == word);
      final last = order.lastIndexWhere((t) => t.word == word);
      final before = sounds(order.sublist(0, first));
      final after = sounds(order.sublist(last + 1));
      final own = sounds(order.sublist(first, last + 1));
      base ??= ctcLogProbability(frames, [...before, ...own, ...after]);
      WordRef? best;
      var bestLlr = double.negativeInfinity;
      for (final MapEntry(key: other, value: ts) in candidates.entries) {
        if (other == word) continue;
        final seq = sounds(ts);
        if (seq.isEmpty || same(seq, own)) continue;
        final llr =
            ctcLogProbability(frames, [...before, ...seq, ...after]) - base;
        if (llr > bestLlr) {
          bestLlr = llr;
          best = other;
        }
      }
      if (best != null && bestLlr >= swapMargin) {
        out.add(
          WordSwap(
            word: word,
            said: best,
            likelihoodRatio: bestLlr,
            span: (start: lo, end: hi),
          ),
        );
      }
    }
    return out;
  }

  List<RecitationError> errors(
    List<PhonemeVerdict> verdicts,
    Duration frameDuration,
  ) => [
    for (final v in verdicts)
      if (v.type.isError || v.type == RecitationErrorType.uncertain)
        RecitationError(
          word: v.token.word,
          letter: v.token.letter,
          type: v.type,
          expected: '${v.token.symbol} (${v.token.sourceChar})',
          observed: v.type.isError ? v.observed : null,
          likelihoodRatio: v.likelihoodRatio,
          start: v.span == null ? null : frameDuration * v.span!.start,
          end: v.span == null ? null : frameDuration * (v.span!.end + 1),
          rule: v.rule,
        ),
  ];

  /// Unit-final vowels may be dropped only at a pause: aligned first as
  /// optional; one dropped with no pause after it is aligned again as
  /// required, so it is verified.
  ///
  /// [startInside]: see [verify].
  List<FrameSpan?> _alignWithWaqf(
    AcousticFrames frames,
    List<PhoneticToken> expected, {
    bool startInside = false,
  }) {
    final labels = [for (final t in expected) t.token];
    final optional = [for (final t in expected) t.optional || t.unitFinalVowel];
    final startAt = !startInside || expected.isEmpty
        ? null
        : {
            for (var k = 0; k < expected.length; k++)
              if (expected[k].unit == expected.first.unit) k,
          };
    var spans = ctcForcedAlign(
      frames,
      labels,
      optional: optional,
      startAt: startAt,
    ).spans;
    var redo = false;
    for (var k = 0; k + 1 < expected.length; k++) {
      if (!expected[k].unitFinalVowel || spans[k] != null) continue;
      var prevEnd = 0;
      for (var i = k - 1; i >= 0; i--) {
        if (spans[i] != null) {
          prevEnd = spans[i]!.end;
          break;
        }
      }
      var nextStart = frames.frames;
      for (var i = k + 1; i < expected.length; i++) {
        if (spans[i] != null) {
          nextStart = spans[i]!.start;
          break;
        }
      }
      if (nextStart - prevEnd - 1 < thresholds.pauseFrames) {
        optional[k] = false;
        redo = true;
      }
    }
    if (redo) {
      spans = ctcForcedAlign(
        frames,
        labels,
        optional: optional,
        startAt: startAt,
      ).spans;
    }
    return spans;
  }

  (int, int, int, int) _window(List<FrameSpan?> spans, int k, int frames) {
    final ctx = thresholds.context;
    var lo = k, hi = k, got = 0;
    while (lo > 0 && got < ctx) {
      lo--;
      if (spans[lo] != null) got++;
    }
    got = 0;
    while (hi < spans.length - 1 && got < ctx) {
      hi++;
      if (spans[hi] != null) got++;
    }
    int? first, last, prevEnd, nextStart;
    for (var i = lo; i <= hi; i++) {
      if (spans[i] != null) {
        first ??= spans[i]!.start;
        last = spans[i]!.end;
      }
    }
    for (var i = lo - 1; i >= 0 && prevEnd == null; i--) {
      prevEnd = spans[i]?.end;
    }
    for (var i = hi + 1; i < spans.length && nextStart == null; i++) {
      nextStart = spans[i]?.start;
    }
    final f0 = math.max((prevEnd ?? -1) + 1, (first ?? 0) - 3);
    final f1 = math.min((nextStart ?? frames) - 1, (last ?? frames - 1) + 3);
    return (lo, hi, f0, f1);
  }

  static const _qalqalaLetters = 'قطبجد';

  /// Whether [ts]`[k]` is its sound unit's last sound (markers aside).
  static bool _unitFinal(List<PhoneticToken> ts, int k) {
    for (var j = k + 1; j < ts.length; j++) {
      if (ts[j].unit != ts[k].unit) return true;
      if (ts[j].kind != PhoneticTokenKind.marker) return false;
    }
    return true;
  }

  /// Whether [ts]`[k]` is its word's last sound (markers aside).
  static bool _wordFinal(List<PhoneticToken> ts, int k) {
    for (var j = k + 1; j < ts.length; j++) {
      if (ts[j].word != ts[k].word) return true;
      if (ts[j].kind != PhoneticTokenKind.marker) return false;
    }
    return true;
  }

  static List<_Alternative> _alternatives(List<PhoneticToken> ts, int k) {
    final t = ts[k];
    final vowel = ShortVowel.ofToken(t.token);
    if (t.kind == PhoneticTokenKind.vowel && vowel != null) {
      return [
        for (final v in ShortVowel.values)
          if (v != vowel)
            _Alternative(RecitationErrorType.wrongVowel, v.name.toUpperCase(), [
              v.token,
            ]),
        const _Alternative(RecitationErrorType.missingVowel, 'SUKUN', []),
        // A word's last vowel after a qalqala letter, in flow, said as a
        // stop on it (its echo, no vowel) and on into the next word.
        if (k > 0 &&
            _qalqalaLetters.contains(ts[k - 1].symbol) &&
            _wordFinal(ts, k))
          _Alternative(RecitationErrorType.missingVowel, 'STOP', [
            phoneticClassOf('ڇ'),
          ]),
      ];
    }
    // A hidden nūn or mīm (ghunnah): ikhfāʾ «ں», iqlāb or ikhfāʾ shafawī
    // «۾» — said as a plain, clear «ن» / «م» instead.
    if (t.kind == PhoneticTokenKind.long) {
      final plain = _plainOfHidden(t);
      return plain == null
          ? const []
          : [
              _Alternative(
                RecitationErrorType.wrongLetter,
                quranPhoneticVocabulary[plain],
                [plain],
                rule: t.symbol == 'ں'
                    ? TajweedRule.ikhfa
                    : t.sourceChar == 'م'
                    ? TajweedRule.ikhfaShafawi
                    : TajweedRule.iqlab,
              ),
            ];
    }
    if (t.kind != PhoneticTokenKind.consonant) return const [];
    // A hamzat al-wasl: said at a start, silent in flow — and a piece may
    // start on it either way (owner, 2026-12-06: «هُدَى ٱللَّهِ», its «ٱ»
    // heard as the «د» before, 11.0). Not judged.
    if (t.sourceChar == 'ٱ') return const [];
    // A letter another merged into (idghām: «مَن يَقُولُ» as «مَيَّقُولُ»):
    // said as that letter, or single, is a tajweed mistake.
    final merged = _mergedFrom(t);
    // The first half of a letter a nūn or tanween merged into («ءَامِنًا
    // وَلِلَّهِ»: «ءَامِنَوْوَلِلَّاهِ»): said as its nūn is the mistake; any
    // other letter heard there is the merged sound's nasal blur (owner,
    // 2026-12-06: heard «ه» at 7.8). Its doubling is judged on the second.
    if (merged != null && merged != t.token && !t.geminate) {
      return [
        _Alternative(
          RecitationErrorType.wrongLetter,
          quranPhoneticVocabulary[merged],
          [merged],
          rule: TajweedRule.idgham,
        ),
      ];
    }
    if (t.geminate) {
      return [
        _Alternative(
          RecitationErrorType.shaddaError,
          'NO_SHADDA',
          const [],
          rule: merged != null ? TajweedRule.idgham : _mergedAcross(ts, k),
        ),
      ];
    }
    final next = k + 1 < ts.length ? ts[k + 1] : null;
    final followsVowel =
        next != null &&
        next.unit == t.unit &&
        (next.kind == PhoneticTokenKind.vowel ||
            next.kind == PhoneticTokenKind.long);
    final doubled = next != null && next.geminate;
    // Qalqala (ق ط ب ج د with sukun or at a stop, marked by its optional
    // marker): the echo after the letter is correct tajweed and sounds like
    // a short vowel, so "a vowel after this sakin letter" is not asked.
    final qalqala =
        next != null && next.optional && next.token == phoneticClassOf('ڇ');
    return [
      for (final c in consonantTokens)
        if (c != t.token)
          _Alternative(
            RecitationErrorType.wrongLetter,
            quranPhoneticVocabulary[c],
            [c],
            rule: c == merged
                ? TajweedRule.idgham
                : c == _noon && k + 1 < ts.length
                ? _mergedAcross(ts, k + 1)
                : null,
          ),
      if (!followsVowel && !doubled && !qalqala)
        for (final v in ShortVowel.values)
          _Alternative(RecitationErrorType.sukunError, v.name.toUpperCase(), [
            t.token,
            v.token,
          ]),
      if (!doubled && followsVowel)
        _Alternative(RecitationErrorType.shaddaError, 'EXTRA_SHADDA', [
          t.token,
          t.token,
        ]),
    ];
  }
}

/// The plain letter a hidden nasal would be said as without its rule: the
/// ikhfāʾ nasal «ں» as «ن»; «۾» as «م» where it hides a mīm (ikhfāʾ
/// shafawī), else as «ن» (iqlāb of a nūn or tanween). `null` for other
/// tokens.
int? _plainOfHidden(PhoneticToken t) {
  if (t.symbol == 'ں') return phoneticClassOf('ن');
  if (t.symbol == '۾') {
    return phoneticClassOf(t.sourceChar == 'م' ? 'م' : 'ن');
  }
  return null;
}

/// For a doubled «م» whose first half ends the word before ([ts]`[k]` the
/// second): idghām into mīm. `null` for a shadda within a word («ثُمَّ»).
TajweedRule? _mergedAcross(List<PhoneticToken> ts, int k) {
  if (k < 2 || ts[k].symbol != 'م') return null;
  final first = ts[k - 1];
  return first.symbol == 'م' && ts[k - 2].word != first.word
      ? TajweedRule.idghamMim
      : null;
}

/// For a letter that another merged into (idghām), the letter merged — a
/// nūn for a tanween; `null` for any other token.
int? _mergedFrom(PhoneticToken t) {
  final s = t.sourceChar;
  if ('ًٌٍ'.contains(s)) return phoneticClassOf('ن');
  if (s != t.symbol && consonantTokens.contains(phoneticClassOrNull(s))) {
    return phoneticClassOrNull(s);
  }
  return null;
}

class _Alternative {
  const _Alternative(this.type, this.observed, this.tokens, {this.rule});
  final RecitationErrorType type;
  final String observed;
  final List<int> tokens;

  /// A tajweed mistake's rule (judged only when it is on); `null`: not tajweed.
  final TajweedRule? rule;
}

/// The reciter's beat (one haraka, in frames) across a session: each check
/// whose audio holds enough two-count madds adds its own; a check with too
/// few of them — a single word's — judges madds against the recent median.
class BeatMeter {
  final _recent = <double>[];

  /// The median of the recent beats, or `null` before any.
  double? get value {
    if (_recent.isEmpty) return null;
    final sorted = [..._recent]..sort();
    final mid = sorted.length ~/ 2;
    return sorted.length.isOdd
        ? sorted[mid]
        : (sorted[mid - 1] + sorted[mid]) / 2;
  }

  void add(double beat) {
    _recent.add(beat);
    if (_recent.length > 9) _recent.removeAt(0);
  }

  void reset() => _recent.clear();
}

/// A word heard said as another word of the passage
/// ([QuranAcousticVerifier.wordSwaps]).
class WordSwap {
  const WordSwap({
    required this.word,
    required this.said,
    required this.likelihoodRatio,
    required this.span,
  });

  /// The expected word, and the word heard in its place.
  final WordRef word, said;

  /// How much better [said] fits (log-likelihood).
  final double likelihoodRatio;
  final FrameSpan span;
}
