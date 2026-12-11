import 'dart:math' as math;
import 'dart:typed_data';

import '../../quran/domain/models/quran_refs.dart';
import '../acoustic/acoustic_frame_stream.dart';
import '../acoustic/ctc.dart';
import '../acoustic/quran_acoustic_model.dart';
import '../acoustic/quran_phonetic_reference.dart';
import 'quran_phoneme_index.dart';
import 'quran_stream_matcher.dart';
import 'quran_word_corpus.dart';
import 'recitation_position_matcher.dart';

/// A placed word and the stream frames it was heard in (inclusive).
/// A word the tracker placed: its stream frames, and whether it fitted as
/// said right ([sure]: shown as said, not marked wrong).
typedef WordPlacement = ({WordRef ref, int start, int end, bool sure});

/// What the tracker needs that loads in the background.
typedef PhonemeResources = ({
  QuranPhoneticReference reference,
  QuranPhonemeIndex index,
});

/// Tunables for [LocalQuranPositionTracker]. Costs are in nats per frame:
/// how much less likely the frames are under the expected pronunciation
/// than under the model's own best reading of them (0 = a perfect fit).
/// Calibrated on real recitation (`test/fixtures/acoustic/position`):
/// correct continuations cost 0.1–0.5, other passages 0.9 and up.
class LocalPositionTrackerConfig {
  const LocalPositionTrackerConfig({
    this.followCost = 0.8,
    this.pauseFollowCost = 1.6,
    this.pageCost = 0.45,
    this.nearbyCost = 0.45,
    this.quranCost = 0.5,
    this.margin = 0.15,
    this.minLocateSymbols = 14,
    this.minLocateFrames = 20,
    this.lookBack = 8,
    this.lookAhead = 12,
    this.maxPendingFrames = 250,
    this.relocateAfterFrames = 60,
    this.wrongWordCost = 2.5,
    this.repeatCost = 0.8,
    this.minRepeatSounds = 4,
    this.extraFrames = 8,
    this.pauseFrames = 5,
    this.endMargin = 3,
    this.strayCost = 0.5,
    this.startCost = 0.6,
    this.locateWordCost = 0.1,
    this.maxFramesPerLetter = 20,
    this.maxFramesPerLetterRough = 14,
    this.nearerMargin = 0.1,
    this.startFramesPerSound = 17,
  });

  /// The most the first word of a session may cost on its own, and the
  /// most audio (frames per sound that must be said) it may take. Real
  /// recitation (the position fixtures, 4 reciters): every word ≤ 0.53 and
  /// ≤ 16.4 frames a sound, first words ≤ 0.14 and ≤ 13.9.
  final double startCost, startFramesPerSound;

  /// The most the best-fitting word of a located place may cost.
  final double locateWordCost;

  /// The most audio a placed word may take, in frames per letter of its
  /// pronunciation: fitting closely (cost ≤ 0.2), or only roughly.
  final double maxFramesPerLetter, maxFramesPerLetterRough;

  /// How much worse a place just ahead may fit than one further back and
  /// still be taken, as the nearer.
  final double nearerMargin;

  /// The most the next word may cost when the audio paused
  /// right after them: the pause settles where they end, and a tajweed
  /// sound the model is unsure of (a long ghunna, a stretched madd before
  /// a stop) otherwise holds an ayah's last word until the next is said.
  final double pauseFollowCost;

  /// The most a continuation (or a nearby skip / repeat) may cost.
  final double followCost;

  /// The most a located place may cost: on the visible page, nearby, or
  /// anywhere in the Quran (the further, the surer it must be). Real
  /// recitation is located at 0.00–0.10, a learner's up to 0.39 (the
  /// owner's sessions); English speech before a basmala was located on
  /// Al-Fatiha at 0.56 (owner, 2026-11-02).
  final double pageCost, nearbyCost, quranCost;

  /// How much better than any other place the located one must fit, unless
  /// it is in a nearer search area (the visible page, then nearby).
  final double margin;

  /// Audio needed before locating: decoded symbols, and frames on the
  /// sounds of the words that fit (0.8 s).
  final int minLocateSymbols, minLocateFrames;

  /// Words around the expected one a continuation may go back / ahead to.
  final int lookBack, lookAhead;

  /// The most unexplained audio kept (10 s): older audio is given up on.
  final int maxPendingFrames;

  /// Speech that won't fit around the expected word, before searching
  /// further afield (2.4 s).
  final int relocateAfterFrames;

  /// A word fitting worse than this was something else said in its place.
  final double wrongWordCost;

  /// Going back (or skipping ahead) is believed only if the words said fit
  /// this well and hold this many sounds — a held vowel or a fragment can otherwise
  /// pass for a short word just said.
  final double repeatCost;
  final int minRepeatSounds;

  /// Unplaced speech this long (0.32 s) is reported (an extra word).
  final int extraFrames;

  /// Silence that separates what fits from speech after it (0.2 s).
  final int pauseFrames;

  /// Frames after a word's last sound before it counts as finished.
  final int endMargin;

  /// The expected words fitting at least this well may follow a little
  /// unexplained sound (shorter than [extraFrames]: a breath, the held end
  /// of a stop); a looser fit only up to 2 frames of it. Held to 2, a stop
  /// at a waqf sign heard as «ۦهه» after «لِي» was taken for «لِي» said
  /// again — too short to believe — and «فَلَا تَلُومُونِي…» was shown only
  /// once that audio was given up on, 10 s later (owner's 14:22, 2026-10-24).
  final double strayCost;
}

/// Follows the reciter through the Quran from the on-device acoustic
/// model's frames alone — no recognizer, no text, no network.
///
/// **Following** (once located): the frames since the last word placed are
/// force-aligned (CTC) to the expected next words; finished words are
/// reported. If they don't fit, the alignment may start a few words back
/// (a repeat, going back) or ahead (a skip). Speech before what fits is
/// explained if it can be — a false start placed as words (so a correction
/// reads as one), the isti'adha or a surah's opening basmala passed over —
/// or else reported as something said that is not the text.
///
/// **Locating** (at the start, or when the reciter can't be followed):
/// two stages, never a brute-force search. The frames are decoded greedily
/// into phoneme symbols, looked up in [QuranPhonemeIndex] — the visible
/// page first, then nearby, then the whole Quran — and only the few
/// candidates found are scored against the frames. A place is taken only
/// when it fits clearly better than every other; identical passages
/// (repeated phrases) stay unresolved until more audio, or the visible
/// page, tells them apart. Uncertain beats confidently wrong.
///
/// Emits the same events as [QuranStreamMatcher], so Hifz is unchanged.
class LocalQuranPositionTracker implements RecitationPositionMatcher {
  LocalQuranPositionTracker(
    this.corpus,
    this._resources, {
    this.config = const LocalPositionTrackerConfig(),
    this.log,
  }) : _formulas = [
         for (final (ayah, first, last) in const [
           (1001, 0, 3), // بسم الله الرحمن الرحيم — before any surah
           (16098, 4, 7), // (أعوذ) بالله من الشيطان الرجيم — the isti'adha
         ])
           if (corpus.positionOf((ayahId: ayah, wordIndex: first))
               case final from?)
             (from, from + last - first),
       ],
       _istiadha = corpus.positionOf((ayahId: 16098, wordIndex: 4));

  final QuranWordCorpus corpus;
  final PhonemeResources? Function() _resources;
  final LocalPositionTrackerConfig config;
  final void Function(String line)? log;

  /// Formulas said around recitation that are also Quran text elsewhere:
  /// passed over unless that text is where the reciter is.
  final List<(int, int)> _formulas;

  /// The isti'adha's first word here («بِٱللَّهِ»): its «أَعُوذُ» is not
  /// Quran text, so the speech before it may be that long ([_formulaLead]).
  final int? _istiadha;

  /// Where the audio after a formula passed over is taken up: just after
  /// its fit's end ([_formulaEndAt] kept, for [_locate] to look back from).
  int _afterFormula(int from, int end) {
    _afterFormulaPass = true;
    _formulaEndAt = from + end + 1;
    return math.max(_mark, _formulaEndAt!);
  }

  /// A formula's fit may take the next word's first sounds («…ٱلرَّجِيمِ»
  /// and «بِسْمِ» said close: the «م» and «ب» blur), and what is left of
  /// it fit badly — the passage then located from the word after it. That
  /// many frames before the formula's end are looked at again for it (a
  /// shift for every case was 1 of 40 cuts missed at 0, but other speech
  /// uncovered «بِسْمِ» at 1–6; owner, 2026-11-07).
  static const _formulaOverlap = 4;

  /// A formula seen fitting up to the window's edge (still being said):
  /// where it ended then (a stream frame) and how far on it may finish.
  ({int formula, int end, int more})? _formulaWaiting;

  /// The stream frame just after the last formula passed over, until the
  /// recitation's first word is placed or refused.
  int? _formulaEndAt;

  /// A formula was just passed over: «…ٱلرَّجِيمِ» and «بِسْمِ» said close
  /// blur (the «م» and «ب»), and the word after it — Al-Fatiha's «بِسْمِ»,
  /// where the basmala is its first ayah — fits poorly alone, though its
  /// passage fits well: not then refused as the recitation's start (1:1
  /// left unmarked; owner, 2026-11-07).
  var _afterFormulaPass = false;

  /// The speech a formula from [a] may follow: «أَعُوذُ» before the
  /// isti'adha's Quran words — 0.5 s said briskly, up to 1 s slowly (it
  /// was 12 frames, over [LocalPositionTrackerConfig.extraFrames], and
  /// neither it nor the basmala after it was passed over: 7 s before
  /// Al-Bayyinah was followed — owner, 2026-11-03).
  int _formulaLead(int a) =>
      a == _istiadha ? config.extraFrames + 18 : config.extraFrames;

  /// Al-Fatiha on screen, its basmala the text here: [fit] of the
  /// isti'adha over [window] fitting the basmala better, frame for frame —
  /// «بِٱللَّهِ … ٱلرَّجِيمِ» and «بِسْمِ ٱللَّهِ … ٱلرَّحِيمِ» are alike, and
  /// a basmala said alone was once passed over as the isti'adha (owner,
  /// 2026-11-07).
  bool _basmalaRather(
    PhonemeResources resources,
    AcousticFrames window,
    int a,
    _Fit fit,
  ) {
    if (a != _istiadha || _formulas.isEmpty) return false;
    final (bs, be) = _formulas.first;
    if (!(_hasFocus && _focusStart <= be && _focusEnd >= bs)) return false;
    final basmala = _align(
      resources,
      window.slice(fit.start, fit.alignedEnd),
      bs,
      be,
      flexible: true,
    );
    return basmala != null &&
        basmala.coverage >= 0.7 &&
        basmala.cost <= fit.cost;
  }

  final _frames = _FrameBuffer();

  int? _cursor;

  /// Where the first word must be: the trusted start, or the place located.
  int? _startAt;

  /// As started: the anchor, and whether it was trusted.
  int? _anchor;
  bool _trusted = false;
  bool _locked = false;
  int _focusStart = 0, _focusEnd = 0;
  bool _hasFocus = false;

  /// The first frame not yet explained.
  int _mark = 0;
  int _emittedMax = -1;
  int? _current;

  /// Words placed so far (going back to one of these is a repeat; going
  /// back to a word passed over is a correction).
  final _placedWords = <int>{};

  /// Stream frame just after the last placed word (for latency).
  int? lastPlacedFrame;

  /// Words placed since the consumer last took them, with their frames —
  /// so the verifier checks exactly the audio each word was heard in.
  final placements = <WordPlacement>[];

  /// The last placed word's closing sounds: a held vowel or consonant
  /// (madd at a pause) runs on past where the alignment ended it, and is
  /// still that word, not the start of the next.
  Set<int> _tail = const {};

  /// The reciter has been located.
  bool get locked => _locked;
  WordRef? get current => _current == null ? null : corpus.words[_current!].ref;

  /// Follows the reciter from [anchor] (trusted: no locating first). The
  /// frames already heard are passed over — or, with [from], those from that
  /// stream frame on are followed too (a loop starting its range again while
  /// the reciter is already a word or two into it).
  @override
  void start({int? anchor, bool trustAnchor = false, int? from}) {
    _cursor = anchor;
    _startAt = _anchor = anchor;
    _locked = _trusted = trustAnchor && anchor != null;
    _mark = from == null
        ? _frames.end
        : from.clamp(_frames.start, _frames.end).toInt();
    _emittedMax = -1;
    _afterFormulaPass = false;
    _formulaEndAt = null;
    _formulaWaiting = null;
    _current = null;
    _placedWords.clear();
    _tail = const {};
    lastPlacedFrame = null;
    _lastPlacedWord = null;
    _cutWord = null;
  }

  @override
  void setFocus(int start, int end, {bool only = false}) {
    _focusStart = start;
    _focusEnd = end;
    _hasFocus = true;
    _focusOnly = only;
  }

  /// Locating searches the focus only (the visible page: the same words
  /// elsewhere — «إِنَّ ٱلْإِنسَٰنَ» opens 100:6 and 103:2 — are not taken).
  bool _focusOnly = false;

  /// New frames of the stream (contiguous, as [AcousticFrameStore] gives
  /// them).
  List<QuranMatchEvent> onFrames(TimedAcousticFrames chunk) {
    _frames.add(chunk);
    if (_mark < _frames.start) _mark = _frames.start;
    return _process(flush: false);
  }

  @override
  List<QuranMatchEvent> flush() => _process(flush: true);

  List<QuranMatchEvent> _process({required bool flush}) {
    final resources = _resources();
    final events = <QuranMatchEvent>[];
    // Each step explains audio from the start; repeat while it does.
    for (var step = 0; step < 6; step++) {
      final end = _frames.end;
      _absorbTail(end, resources);
      // Silence before the next sound is never anyone's word.
      while (_mark < end && _frames.isBlank(_mark)) {
        _mark++;
      }
      if (resources == null) {
        // Not loaded yet: keep only the recent audio.
        _mark = math.max(_mark, end - config.maxPendingFrames);
        break;
      }
      final from = math.max(_frames.start, _mark - 2);
      final speech = _frames.speechFrames(from, end);
      // At a pause, a word whose long sounds the model hears mostly as
      // blanks (a ghunna, a madd) may show only a couple of frames.
      if (speech < (flush ? 2 : 4)) break;
      final window = _frames.view(from, end);
      final before = _mark;
      if (_locked) {
        final follow = _follow(resources, window, from, flush);
        if (follow != null) {
          events.addAll(follow);
        } else if (speech >= config.relocateAfterFrames ||
            (flush && speech >= config.minLocateFrames)) {
          events.addAll(_locate(resources, window, from, flush));
        }
      } else {
        events.addAll(_locate(resources, window, from, flush));
      }
      if (_mark == before) break;
    }
    if (_frames.end - _mark > config.maxPendingFrames) {
      // Unplaceable for too long: give up on the oldest audio.
      _log('dropping ${_frames.end - _mark - config.maxPendingFrames} frames');
      _mark = _frames.end - config.maxPendingFrames;
    }
    // A "pause" cut inside speech: the next word's first sounds may be
    // lost to this side of the cut (or taken into the word before).
    if (flush && _cutWord == null && _soundAtEnd()) {
      final last = _lastPlacedWord;
      // From the cut on: what was heard after the last word, up to it,
      // may be the next word's lost start.
      if (last != null) {
        _cutWord = (position: last.position, end: _frames.end - 1);
      }
    }
    // Kept from the last placed word on (within the pending limit): frames
    // the model heard as silence may hold the next words («وَمَا هُم» said
    // aloud, heard as blanks), for the alignment at a pause.
    _frames.dropBefore(
      math.max(
        _frames.end - config.maxPendingFrames,
        math.min(
          _mark - 2 - (_formulaEndAt == null ? 0 : _formulaOverlap),
          lastPlacedFrame ?? _mark,
        ),
      ),
    );
    return events;
  }

  /// Moves past the last placed word's held closing sounds (with short
  /// gaps), up to the first real pause or a different sound — unless the
  /// next word begins with one of them: «إِلَّا ٱلَّذِينَ» said joined ends
  /// and begins with «لَّ», and absorbing it left «ٱلَّذِينَ» without its start.
  void _absorbTail(int end, PhonemeResources? resources) {
    if (_tail.isEmpty) return;
    final next = _cursor;
    if (resources != null && next != null && next < corpus.length) {
      final tokens = resources.reference.span([corpus.words[next].ref]).tokens;
      final opening = tokens.where((t) => !t.optional).take(2);
      if (opening.any((t) => _tail.contains(t.token))) {
        _tail = const {};
        return;
      }
    }
    var f = _mark, gap = 0, last = _mark;
    while (f < end) {
      final c = _frames.best(f);
      if (c == ctcBlank) {
        if (++gap >= config.pauseFrames) break;
      } else if (_tail.contains(c)) {
        gap = 0;
        last = f + 1;
      } else {
        break;
      }
      f++;
    }
    if (f >= end && gap < config.pauseFrames) {
      return; // may still be going: decide when more audio comes
    }
    _mark = last;
    _tail = const {};
  }

  /// Whether every sound [word] must have is placed in [fit], fitting as
  /// well as the expected word at a pause must.
  bool _heardClearly(_Fit fit, WordRef word) {
    var frames = 0;
    var cost = 0.0;
    for (var k = 0; k < fit.tokens.length; k++) {
      final t = fit.tokens[k];
      if (t.word != word || _droppable(fit.tokens, k)) continue;
      final s = fit.spans[k];
      if (s == null) return false;
      for (var f = s.start; f <= s.end; f++) {
        cost += fit.excess[f];
        frames++;
      }
    }
    return frames > 0 && cost / frames <= config.pauseFollowCost;
  }

  /// [fit], or — when it goes back further than the word ahead is — the
  /// same words a word or two on, fitting about as well: the nearer place.
  /// «ٱلَّذِينَ» said after «وَٱلنِّسَآءِ» (4:75) was taken for 4:74's, 21
  /// words back, and the recitation followed from there (owner,
  /// 2026-11-02).
  _Fit? _nearer(
    PhonemeResources resources,
    AcousticFrames window,
    _Fit? fit,
    int next,
    int last,
  ) {
    if (fit == null || fit.firstWord >= next - 1) return fit;
    final ahead = _align(resources, window, next, last, flexible: true);
    if (ahead == null ||
        ahead.firstWord - next >= next - fit.firstWord ||
        ahead.cost > fit.cost + config.nearerMargin ||
        !_usable(ahead, config.followCost) ||
        (ahead.firstWord > next &&
            !(_placedWords.isNotEmpty &&
                ahead.requiredPlaced >= config.minRepeatSounds &&
                (ahead.firstWord == next + 1 ||
                    ahead.lastWord > ahead.firstWord) &&
                _skipBelievable(ahead, next)))) {
      return fit;
    }
    _log(
      'nearer: ${_fmt(ahead.firstWord)} (${ahead.cost.toStringAsFixed(2)}) '
      'over ${_fmt(fit.firstWord)} (${fit.cost.toStringAsFixed(2)})',
    );
    return ahead;
  }

  /// A skip ahead to [fit]'s first word: within the surah, and that word
  /// fitting on its own — a wrong word after Al-Falaq's «وَمِن شَرِّ» was
  /// taken for Al-Nas's «ٱلنَّاسِ» (cost 1.4) seven words on, carried by
  /// the next word, and the correction then not heard (owner, 2026-11-02).
  bool _skipBelievable(_Fit fit, int next) {
    if (corpus.words[fit.firstWord].ref.ayahId ~/ 1000 !=
        corpus.words[next].ref.ayahId ~/ 1000) {
      return false;
    }
    var cost = 0.0, frames = 0;
    for (var k = 0; k < fit.tokens.length; k++) {
      final t = fit.tokens[k];
      final s = fit.spans[k];
      if (s == null || _droppable(fit.tokens, k)) continue;
      if (_positionOf(t) != fit.firstWord) continue;
      for (var f = s.start; f <= s.end; f++) {
        cost += fit.excess[f];
        frames++;
      }
    }
    return frames > 0 && cost / frames <= config.followCost;
  }

  /// The cost of [fit]'s best-fitting word of 4 sounds or more (its
  /// required sounds' frames).
  double _clearestWord(_Fit fit) {
    final cost = <int, double>{}, frames = <int, int>{}, sounds = <int, int>{};
    for (var k = 0; k < fit.tokens.length; k++) {
      final t = fit.tokens[k];
      final s = fit.spans[k];
      if (s == null || _droppable(fit.tokens, k)) continue;
      final p = _positionOf(t);
      sounds[p] = (sounds[p] ?? 0) + 1;
      for (var f = s.start; f <= s.end; f++) {
        cost[p] = (cost[p] ?? 0) + fit.excess[f];
        frames[p] = (frames[p] ?? 0) + 1;
      }
    }
    var best = double.infinity;
    for (final p in cost.keys) {
      // A short word («لَمْ») fits almost any sound closely.
      if (sounds[p]! < config.minRepeatSounds) continue;
      best = math.min(best, cost[p]! / frames[p]!);
    }
    return best;
  }

  /// The word being placed at a pause was cut off by the audio's end.
  bool _cutAtPause = false;

  /// Whether any of the last 3 frames heard is speech (the likeliest sound
  /// not the blank): a pause ends in silence, not inside a word (a one-frame
  /// blank inside «ٱللَّهَ»'s madd ended the owner's chunk, 3:199).
  bool _speechAtEnd() {
    for (
      var f = math.max(_frames.start, _frames.end - 3);
      f < _frames.end;
      f++
    ) {
      if (!_frames.isBlank(f)) return true;
    }
    return false;
  }

  /// Whether any of the last 3 frames holds some sound, however faint
  /// ([_FrameBuffer.hasSound]).
  bool _soundAtEnd() {
    for (
      var f = math.max(_frames.start, _frames.end - 3);
      f < _frames.end;
      f++
    ) {
      if (_frames.hasSound(f)) return true;
    }
    return false;
  }

  /// Whether the sound before [fit] may be passed over: 2 frames, or less
  /// than an extra word's before a close fit.
  bool _leadIn(_Fit fit) =>
      fit.prefixSpeech <= 2 ||
      (fit.prefixSpeech < config.extraFrames && fit.cost <= config.strayCost);

  /// A fit is usable if it explains the audio up to its end, or up to a
  /// pause after which the rest is left for the next step.
  bool _usable(_Fit fit, double cost) =>
      fit.cost <= cost &&
      (fit.trailingSpeech <= 4 || fit.pauseAfter >= config.pauseFrames);

  // ---- following ----

  List<QuranMatchEvent>? _follow(
    PhonemeResources resources,
    AcousticFrames window,
    int from,
    bool flush,
  ) {
    final next = (_cursor ?? 0).clamp(0, corpus.length - 1);
    final last = math.min(corpus.length - 1, next + config.lookAhead);
    // Straight on from the expected word…
    final straight = _align(resources, window, next, last, flexible: false);
    List<QuranMatchEvent>? held;
    if (straight != null &&
        _leadIn(straight) &&
        _usable(straight, config.followCost)) {
      final placed = _emit(straight, from, flush);
      // Nothing finished at a pause: try the next word in full below.
      if (placed.isNotEmpty || !flush) return placed;
      held = placed;
    }
    // At a pause nothing more is coming: the expected word, said in full,
    // may account for the speech before it — from where the last word
    // ended (frames the model heard mostly as blanks, like a ghunna, are
    // otherwise passed over as silence).
    // Only within an ayah: its first word is never taken on a loose fit.
    if (flush && corpus.words[next].ref.wordIndex > 0) {
      final start = math.max(
        _frames.start,
        math.min(from, lastPlacedFrame ?? from),
      );
      final w = _frames.view(start, _frames.end);
      final f = _align(
        resources,
        w,
        next,
        next,
        flexible: false,
        complete: true,
      );
      if (f != null &&
          f.prefixSpeech <= 2 &&
          f.trailingSpeech <= 4 &&
          f.coverage >= 0.8 &&
          f.cost <= config.pauseFollowCost) {
        _log('at a pause: ${_fmt(next)} (cost ${f.cost.toStringAsFixed(2)})');
        _cutAtPause = _speechAtEnd();
        try {
          return _emit(f, start, flush);
        } finally {
          _cutAtPause = false;
        }
      }
      // …or the rest of the ayah (two or three words), its last word heard
      // clearly: the short words before it said quickly or softly. The model
      // barely heard «وَمَا هُم» before a clear «بِمُؤْمِنِينَ»; nothing fitted
      // until the next ayah's audio pushed this out, and the ayah's last
      // words were shown only then (owner's 2:8, 5.8 s late, 2026-10-24).
      final ayah = corpus.words[next].ref.ayahId;
      var end = next;
      while (end + 1 < corpus.length &&
          corpus.words[end + 1].ref.ayahId == ayah) {
        end++;
      }
      if (end > next && end - next <= 2) {
        final r = _align(resources, w, next, end, flexible: false, toEnd: true);
        if (r != null &&
            r.prefixSpeech <= 2 &&
            r.trailingSpeech <= 4 &&
            r.lastWord == end &&
            r.cost <= config.followCost &&
            _heardClearly(r, corpus.words[end].ref)) {
          _log(
            'at a pause: ${_fmt(next)}..${_fmt(end)}, the ayah\'s end '
            '(cost ${r.cost.toStringAsFixed(2)})',
          );
          return _emit(r, start, flush);
        }
      }
    }
    if (held != null) return held;
    // …or a little back (repeat) or ahead (skip), perhaps after something
    // else.
    // Back a few words — or to the start of the previous ayah (across a
    // surah's start too: re-reading the last ayah before going on), at most
    // 40 words back.
    final thisAyah =
        corpus.verseStartPosition(corpus.words[next].verse) ?? next;
    final previousAyah = corpus.verseStartPosition(
      corpus.words[math.max(0, thisAyah - 1)].verse,
    );
    var first = math.max(
      0,
      math.min(
        next - config.lookBack,
        math.max(next - 40, previousAyah ?? next),
      ),
    );
    // Never back off the page(s) on screen (a like word on the page
    // before; owner, 2026-11-07) — ahead, on to the next page, as ever.
    if (_hasFocus && _focusOnly) {
      first = math.min(next, math.max(first, _focusStart));
    }
    var near = _align(resources, window, first, last, flexible: true);
    near = _nearer(resources, window, near, next, last);
    // A skip ahead needs as much evidence as going back: a sound or two that
    // fits a word further on (a basmala's tail as «مَا», the start of «يَلِدْ»
    // as «يُولَدْ») would otherwise mark the words in between skipped.
    // Before the first word is placed there is no skip ahead: a word or two
    // further on that other speech happens to fit (Ya-Sin's «…ِيم» endings
    // as «ٱلرَّحِيمِ», Al-Ikhlas's «ٱللَّهُ» as «لِلَّهِ», English speech)
    // would mark the words before it skipped and uncover them. A reciter
    // who did start further on is found by locating instead. Past more than
    // one word it takes two words in a row: after other speech, a «…ِين»
    // passed for «ٱلدِّينِ» eight words on, and «ٱلْحَمْدُ» said next was
    // taken for going back (owner, 2026-11-02).
    final nearOk =
        near != null &&
        _usable(near, config.followCost) &&
        (near.firstWord <= next ||
            (_placedWords.isNotEmpty &&
                near.requiredPlaced >= config.minRepeatSounds &&
                (near.firstWord == next + 1 ||
                    near.lastWord > near.firstWord) &&
                _skipBelievable(near, next)));
    // A formula said between ayahs (a surah's basmala, the isti'adha) —
    // also preferred to a skip ahead that fits no better: a slow basmala
    // can pass for the next surah's words a little ahead («…ٱلرَّحِيمِ» as
    // «ٱلْفَلَقِ»), which would mark the words before them skipped.
    if (!nearOk || near.firstWord > next) {
      for (final (a, b) in _formulas) {
        if (b >= first && a <= last) continue; // it is the text here
        final f = _align(resources, window, a, b, flexible: true);
        if (f == null || !_usable(f, config.followCost)) continue;
        final whole =
            f.prefixSpeech <= _formulaLead(a) &&
            f.coverage >= 0.7 &&
            (!nearOk || f.cost <= near.cost);
        // Under way: part of a long formula (a slow basmala spans several
        // windows), fitting clearly better than the skip.
        final partial =
            nearOk && f.coverage >= 0.25 && f.cost + 0.2 < near.cost;
        // Only begun, nothing else fitting: wait for the rest — taken now
        // as other speech, «بِسْمِ ٱللَّهِ» would be set aside and the rest
        // («…ٱلرَّحِيمِ») too little to tell (a basmala mid-surah).
        if (!nearOk &&
            !flush &&
            !whole &&
            f.prefixSpeech <= _formulaLead(a) &&
            f.coverage >= 0.25 &&
            window.frames - 1 - f.alignedEnd <= config.extraFrames) {
          return const [];
        }
        if (whole || partial) {
          _log('passed over ${_fmt(a)} formula');
          _mark = _afterFormula(from, f.alignedEnd);
          return const [];
        }
      }
    }
    if (nearOk) {
      var fit = near;
      // Going back to words said identically in more than one place nearby
      // («وَإِذَا» opening 2:13, 2:14 and again within 2:14): which one is
      // not known from them alone — wait for the next word, which tells.
      // At a pause nothing more is coming: the nearest.
      if (near.firstWord < next) {
        final others = _sameWordsAt(near, first, next);
        if (others.isNotEmpty) {
          if (!flush) {
            _log(
              'back to ${_fmt(near.firstWord)} or '
              '${others.map(_fmt).join(', ')}: waiting for the next word',
            );
            return const [];
          }
          final nearest = [near.firstWord, ...others].reduce(math.max);
          if (nearest != near.firstWord) {
            final f = _align(resources, window, nearest, last, flexible: true);
            if (f != null && _usable(f, config.followCost)) fit = f;
          }
        }
      }
      return [
        ..._explainPrefix(resources, window, fit, first, last, from),
        ..._emit(fit, from, flush),
      ];
    }
    // Something not the text, then the text again: a wrong word, then the
    // right one — or a restart a few words back. The alignments above must
    // explain the wrong word's sounds too, so nothing fits until it is set
    // aside: try the audio after each gap in the speech.
    final after = _afterUnplaced(
      resources,
      window,
      next,
      first,
      last,
      from,
      flush,
    );
    if (after != null) return after;
    _log(
      'no fit at ${_fmt(next)}: straight '
      '${straight?.cost.toStringAsFixed(2)} prefix ${straight?.prefixSpeech} '
      'trailing ${straight?.trailingSpeech}, near '
      '${near?.cost.toStringAsFixed(2)} from ${near == null ? '-' : _fmt(near.firstWord)} '
      'trailing ${near?.trailingSpeech}',
    );
    return null;
  }

  /// Other places in [first]..[next] where [fit]'s words (all of them, in
  /// order) are the same words — where the audio fits just as well.
  List<int> _sameWordsAt(_Fit fit, int first, int next) {
    final n = fit.lastWord - fit.firstWord + 1;
    String key(int p) => corpus.words[p].key;
    return [
      for (var q = first; q + n - 1 < next + n && q <= next; q++)
        if (q != fit.firstWord &&
            q + n - 1 < corpus.length &&
            [for (var i = 0; i < n; i++) key(q + i)].join(' ') ==
                [for (var i = 0; i < n; i++) key(fit.firstWord + i)].join(' '))
          q,
    ];
  }

  /// The window from a gap in the speech on (a word's worth of speech before
  /// it: [LocalPositionTrackerConfig.extraFrames] to 1.6 s), if that part
  /// follows on from the expected word or goes back a little (a restart):
  /// the speech before the gap is reported as a word not in the text, and
  /// what follows is placed. Longer speech before is left to relocating —
  /// a restart from further back can be text, not a wrong word.
  List<QuranMatchEvent>? _afterUnplaced(
    PhonemeResources resources,
    AcousticFrames window,
    int next,
    int first,
    int last,
    int from,
    bool flush,
  ) {
    var speech = 0, blankRun = 0;
    for (var f = 0; f < window.frames; f++) {
      var arg = 0;
      for (var c = 1; c < window.classes; c++) {
        if (window.at(f, c) > window.at(f, arg)) arg = c;
      }
      if (arg == ctcBlank) {
        blankRun++;
        continue;
      }
      if (speech > 40) return null;
      // Speech resumes after a gap: try from the start of the gap.
      if (blankRun >= 2 && speech >= config.extraFrames) {
        final cut = f - blankRun;
        final rest = window.slice(cut, window.frames - 1);
        final fit = _nearer(
          resources,
          rest,
          _align(resources, rest, first, last, flexible: true),
          next,
          last,
        );
        if (fit != null &&
            fit.prefixSpeech <= 2 &&
            _usable(fit, config.followCost) &&
            (fit.firstWord == next ||
                (fit.requiredPlaced >= config.minRepeatSounds &&
                    (fit.firstWord < next ||
                        // the word ahead skipped (see [_nearer])
                        (fit.firstWord == next + 1 &&
                            _placedWords.isNotEmpty &&
                            _skipBelievable(fit, next)))))) {
          _log(
            'not the text, then ${_fmt(fit.firstWord)} '
            '(cost ${fit.cost.toStringAsFixed(2)})',
          );
          _mark = from + cut;
          return [
            if (_emittedMax >= 0)
              const WordHeard(ref: null, heard: '…', similarity: 0),
            ..._emit(fit, from + cut, flush),
          ];
        }
      }
      blankRun = 0;
      speech++;
    }
    return null;
  }

  /// Speech before [fit]'s words: a formula (passed over), words that fit
  /// on their own (a false start: placed, so a correction reads as one), or
  /// something else (an extra word).
  List<QuranMatchEvent> _explainPrefix(
    PhonemeResources resources,
    AcousticFrames window,
    _Fit fit,
    int first,
    int last,
    int from,
  ) {
    if (fit.prefixSpeech < config.extraFrames || fit.start < 4) return const [];
    final prefix = window.slice(0, fit.start - 1);
    for (final (a, b) in _formulas) {
      if (b >= first && a <= last) continue;
      final f = _align(resources, prefix, a, b, flexible: true);
      if (f != null && f.coverage >= 0.7 && f.cost <= config.followCost) {
        _log('passed over ${_fmt(a)} formula');
        return const [];
      }
    }
    final words = _align(resources, prefix, first, last, flexible: true);
    if (words != null &&
        words.cost <= config.followCost &&
        words.requiredPlaced >= 3) {
      final placed = _emit(words, from, true, strict: true);
      if (placed.whereType<WordHeard>().any((h) => h.ref != null)) {
        return placed;
      }
    }
    return [
      if (_emittedMax >= 0)
        const WordHeard(ref: null, heard: '…', similarity: 0),
    ];
  }

  // ---- locating ----

  List<QuranMatchEvent> _locate(
    PhonemeResources resources,
    AcousticFrames window,
    int from,
    bool flush,
  ) {
    final hypothesis = QuranPhonemeIndex.decode(window);
    if (hypothesis.length < config.minLocateSymbols &&
        !(flush && hypothesis.length >= config.minLocateSymbols ~/ 2)) {
      return const [];
    }
    // A formula said first (the basmala, the isti'adha), wherever the
    // reciter is: passed over, and what follows located on its own. Searched
    // for here as well — a page-only search never finds it, and the words
    // after it fit badly until it is out of the window (8 s at the top of
    // page 600 — owner, 2026-11-02).
    for (final (a, b) in _formulas) {
      if ((_hasFocus && _focusStart <= b && _focusEnd >= a) ||
          (_cursor != null && _cursor! >= a && _cursor! <= b + 1)) {
        continue; // it is the text here (Al-Fatiha)
      }
      // Seen ending at the window's edge last time: judged now only up to
      // a little past there — over all the audio since, its last word
      // finds a later like one («ٱلرَّجِيمِ» as the basmala's «ٱلرَّحِيمِ»,
      // or 1:3's) and takes everything said between, the basmala too: it
      // then fitted too badly to be passed over, or ended past «بِسْمِ»
      // (owner, Al-Fatiha after the isti'adha, 2026-11-07). Each end up to
      // there is tried: the one covering the most of it at the least cost
      // (frames of the next word taken in only cost more).
      final waiting = _formulaWaiting;
      _formulaWaiting = null;
      if (waiting != null && waiting.formula == a) {
        _Fit? best;
        final last = math.min(
          waiting.end - from + waiting.more,
          window.frames - 2,
        );
        for (var end = waiting.end - from; end <= last; end++) {
          if (end < 1) continue;
          final g = _align(
            resources,
            window.slice(0, end),
            a,
            b,
            flexible: true,
          );
          if (g == null ||
              g.prefixSpeech > _formulaLead(a) ||
              g.coverage < 0.7 ||
              g.cost > config.followCost ||
              _basmalaRather(resources, window, a, g)) {
            continue;
          }
          if (best == null ||
              g.coverage > best.coverage + 0.01 ||
              (g.coverage >= best.coverage - 0.01 && g.cost < best.cost)) {
            best = g;
          }
        }
        // Its best end at the reach's edge, not all of it yet: still being
        // said (a slow basmala) — waited for again from there.
        if (best != null &&
            !flush &&
            best.coverage < 0.99 &&
            best.alignedEnd >= last - 1) {
          _formulaWaiting = (
            formula: a,
            end: from + best.alignedEnd,
            more: waiting.more,
          );
          return const [];
        }
        if (best != null) {
          _log('passed over ${_fmt(a)} formula');
          _mark = _afterFormula(from, best.alignedEnd);
          return const [];
        }
      }
      final f = _align(resources, window, a, b, flexible: true);
      if (f == null ||
          f.prefixSpeech > _formulaLead(a) ||
          f.cost > config.followCost ||
          _basmalaRather(resources, window, a, f)) {
        continue;
      }
      // Still being said: its last word may be cut off — wait, or the
      // rest («ٱلرَّجِيمِ») spoils what comes next (a basmala). Begun
      // clearly (half of it) counts too: its end kept for the next look.
      final atEdge = window.frames - 1 - f.alignedEnd <= config.extraFrames;
      if (!flush && atEdge && f.coverage >= 0.5) {
        _log(
          'waiting for ${_fmt(a)} formula (ends at ${from + f.alignedEnd}, '
          'cost ${f.cost.toStringAsFixed(2)}, '
          'coverage ${f.coverage.toStringAsFixed(2)})',
        );
        _formulaWaiting = (
          formula: a,
          end: from + f.alignedEnd,
          more: f.coverage >= 0.9 ? config.extraFrames : 2 * config.extraFrames,
        );
        return const [];
      }
      if (f.coverage >= 0.7) {
        _log('passed over ${_fmt(a)} formula');
        _mark = _afterFormula(from, f.alignedEnd);
        return const [];
      }
    }
    // Candidates from each search area, nearest first.
    final scopes = <(String, int?, int?, double)>[
      if (_hasFocus && _focusOnly)
        ('page', _focusStart, _focusEnd, config.pageCost)
      else ...[
        if (_hasFocus)
          ('page', _focusStart - 5, _focusEnd + 5, config.pageCost),
        if (_cursor != null)
          ('nearby', _cursor! - 300, _cursor! + 300, config.nearbyCost),
        ('quran', null, null, config.quranCost),
      ],
    ];
    final found = <_Scored>[];
    for (final (area, (scope, lo, hi, limit)) in scopes.indexed) {
      for (final c in resources.index.lookup(
        hypothesis,
        from: lo,
        to: hi,
        limit: scope == 'quran' ? 8 : 4,
      )) {
        if (found.any(
          (f) => c.firstWord <= f.lastWord && c.lastWord >= f.firstWord,
        )) {
          continue; // already found in a nearer area
        }
        // Page only: no word off it, not even at the edges (a basmala fitted
        // as the last words of the page before, «بِهِۦ جَمْعًا», held the
        // reciter at the top of page 600 for 8 s — owner, 2026-11-02).
        final a = _align(
          resources,
          window,
          math.max(_focusOnly ? _focusStart : 0, c.firstWord - 3),
          math.min(_focusOnly ? _focusEnd : corpus.length - 1, c.lastWord + 3),
          flexible: true,
        );
        if (a == null) continue;
        found.add(
          _Scored(a, area, scope, limit, c.firstWord - 3, c.lastWord + 3),
        );
      }
    }
    // Reciters start at an ayah's beginning: off the visible page, a place
    // starting mid-ayah must fit clearly better (Al-Kahf's «ٱلْحَمْدُ لِلَّهِ
    // ٱلَّذِىٓ» also opens the middle of 35:34, near Ya-Sin on screen).
    double rank(_Scored f) =>
        f.alignment.cost +
        (f.area > 0 && corpus.words[f.alignment.firstWord].ref.wordIndex > 0
            ? 0.1
            : 0);
    final fitting = [
      for (final f in found)
        if (_usable(f.alignment, f.limit) &&
            f.alignment.fittedFrames >= config.minLocateFrames)
          f,
    ]..sort((a, b) => rank(a).compareTo(rank(b)));
    if (fitting.isEmpty) {
      final top = found.isEmpty
          ? null
          : found.reduce(
              (a, b) => a.alignment.cost <= b.alignment.cost ? a : b,
            );
      _log(
        'locate: no fit among ${found.length} '
        '(${hypothesis.length} symbols; best '
        '${top == null ? '-' : '${_fmt(top.alignment.firstWord)} ${top.alignment.cost.toStringAsFixed(2)} '
                  'trailing ${top.alignment.trailingSpeech} pause ${top.alignment.pauseAfter} '
                  'fitted ${top.alignment.fittedFrames}'})',
      );
      return const [];
    }
    final best = fitting.first;
    final bestFirst = best.alignment.firstWord;
    final bestLast = best.alignment.lastWord;
    // A formula said before reciting (a surah's basmala, the isti'adha),
    // not the passage it comes from: passed over, and what follows it
    // located on its own.
    final focusEnd = _hasFocus ? _focusEnd : -1;
    for (final (a, b) in _formulas) {
      if (bestFirst >= a &&
          bestFirst <= b &&
          !(_focusStart <= b && focusEnd >= a) &&
          !(_cursor != null && _cursor! >= a && _cursor! <= b + 1)) {
        final fit = best.alignment;
        var end = -1;
        for (var k = 0; k < fit.tokens.length; k++) {
          final p = _positionOf(fit.tokens[k]);
          final s = fit.spans[k];
          if (s != null && p >= a && p <= b) end = math.max(end, s.end);
        }
        if (end < 0) break;
        _log('passed over ${_fmt(a)} formula');
        _mark = _afterFormula(from, end);
        return const [];
      }
    }
    // The best fit elsewhere — a different passage, not the same one.
    _Scored? rival;
    for (final f in fitting.skip(1)) {
      if (f.alignment.firstWord <= bestLast &&
          f.alignment.lastWord >= bestFirst) {
        continue;
      }
      rival = f;
      break;
    }
    if (rival != null) {
      final gap = rank(rival) - rank(best);
      final nearer = best.area < rival.area;
      if (gap < config.margin && !(nearer && gap >= 0)) {
        _log(
          'locate: ambiguous ${_fmt(bestFirst)} '
          '${best.alignment.cost.toStringAsFixed(2)} vs '
          '${_fmt(rival.alignment.firstWord)} '
          '${rival.alignment.cost.toStringAsFixed(2)} — waiting',
        );
        return const [];
      }
    }
    // Some word of it must fit closely: real recitation, a learner's too,
    // has one at 0.00–0.06 in every place located (the owner's sessions,
    // the position fixtures). English speech was once located on Al-Fatiha
    // at 0.39, its words 0.23–0.61, and the words after the basmala shown
    // as recited (owner, 2026-11-02).
    final clearest = _clearestWord(best.alignment);
    if (clearest > config.locateWordCost) {
      _log(
        'locate: no clear word at ${_fmt(bestFirst)} '
        '(best ${clearest.toStringAsFixed(2)}) — waiting',
      );
      return const [];
    }
    // Located one word on from where the recitation starts, just after a
    // formula: that word's first sounds may be in the formula's fit
    // ([_formulaOverlap]) — Al-Fatiha's «بِسْمِ» after the isti'adha. Fitted
    // again from a little earlier, from that word.
    var fit = best.alignment;
    var at = from;
    var startAt = bestFirst;
    final endAt = _formulaEndAt;
    if (endAt != null &&
        _emittedMax < 0 &&
        _anchor != null &&
        bestFirst == _anchor! + 1) {
      final back = math.max(_frames.start, endAt - 2 - _formulaOverlap);
      if (back < from && from - back <= 2 * _formulaOverlap) {
        final again = _align(
          resources,
          _frames.view(back, _frames.end),
          _anchor!,
          bestLast,
          flexible: false,
        );
        if (again != null &&
            again.firstWord == _anchor &&
            again.cost <= config.followCost) {
          _log('${_fmt(_anchor!)} taken back from the formula');
          fit = again;
          at = back;
          startAt = _anchor!;
        }
      }
    }
    final relocated = MatchRelocated(
      from: current,
      to: corpus.words[startAt].ref,
      scope: best.scope,
    );
    _locked = true;
    _startAt = startAt;
    _log(
      'located ${_fmt(startAt)}..${_fmt(bestLast)} (${best.scope}, cost '
      '${fit.cost.toStringAsFixed(2)}'
      '${rival == null ? '' : ', next ${rival.alignment.cost.toStringAsFixed(2)}'})',
    );
    return [relocated, ..._emit(fit, at, flush)];
  }

  // ---- alignment ----

  /// Aligns [window] to words [first]..[last]: from the first word, or —
  /// [flexible] — from any of them after unplaced audio; ending anywhere.
  _Fit? _align(
    PhonemeResources resources,
    AcousticFrames window,
    int first,
    int last, {
    required bool flexible,
    bool complete = false,
    bool toEnd = false,
  }) {
    if (first > last || window.frames == 0) return null;
    final span = resources.reference.span([
      for (var p = first; p <= last; p++) corpus.words[p].ref,
    ]);
    final tokens = span.tokens;
    if (tokens.isEmpty) return null;
    final startAt = <int>{};
    if (flexible) {
      for (var k = 0; k < tokens.length; k++) {
        if (k == 0 || tokens[k - 1].unit != tokens[k].unit) startAt.add(k);
      }
    }
    final a = ctcForcedAlign(
      window,
      [for (final t in tokens) t.token],
      optional: [for (var k = 0; k < tokens.length; k++) _droppable(tokens, k)],
      startAt: flexible ? startAt : null,
      // [complete]: only at the end of a word, not partway through one;
      // [toEnd]: only at the end of [last].
      endAt: {
        for (var k = 0; k < tokens.length; k++)
          if (k == tokens.length - 1 ||
              (!toEnd && (!complete || tokens[k + 1].word != tokens[k].word)))
            k,
      },
    );
    // Per frame, how far below the model's best reading the path is.
    final label = List<int>.filled(window.frames, ctcBlank);
    var start = window.frames, alignedEnd = -1;
    var requiredPlaced = 0, required = 0;
    for (var k = 0; k < tokens.length; k++) {
      final isRequired = !_droppable(tokens, k);
      final s = a.spans[k];
      if (s == null) continue;
      if (isRequired) requiredPlaced++;
      start = math.min(start, s.start);
      alignedEnd = math.max(alignedEnd, s.end);
      for (var f = s.start; f <= s.end; f++) {
        label[f] = tokens[k].token;
      }
    }
    if (start == window.frames) return null;
    for (var k = 0; k < tokens.length; k++) {
      if (!_droppable(tokens, k)) required++;
    }
    final excess = Float64List(window.frames);
    var prefixSpeech = 0, trailingSpeech = 0, pauseAfter = 0;
    var inPause = true;
    for (var f = 0; f < window.frames; f++) {
      var top = double.negativeInfinity;
      var arg = 0;
      for (var c = 0; c < window.classes; c++) {
        final v = window.at(f, c);
        if (v > top) {
          top = v;
          arg = c;
        }
      }
      // A stretched madd / ghunnah holds blanks between its repeats.
      final fit = stretchableTokens.contains(label[f])
          ? math.max(window.at(f, label[f]), window.at(f, ctcBlank))
          : window.at(f, label[f]);
      excess[f] = top - fit;
      if (f < start && arg != ctcBlank) prefixSpeech++;
      if (f > alignedEnd) {
        if (arg != ctcBlank) {
          trailingSpeech++;
          inPause = false;
        } else if (inPause) {
          pauseAfter++;
        }
      }
    }
    var total = 0.0;
    for (var f = start; f <= alignedEnd; f++) {
      total += excess[f];
    }
    var fitted = 0;
    for (final s in a.spans) {
      if (s != null) fitted += s.end - s.start + 1;
    }
    return _Fit(
      tokens: tokens,
      spans: a.spans,
      excess: excess,
      start: start,
      alignedEnd: alignedEnd,
      cost: total / (alignedEnd - start + 1),
      prefixSpeech: prefixSpeech,
      trailingSpeech: trailingSpeech,
      pauseAfter: pauseAfter,
      fittedFrames: fitted,
      requiredPlaced: requiredPlaced,
      coverage: required == 0 ? 0 : requiredPlaced / required,
      firstWord: _positionOf(tokens[a.spans.indexWhere((s) => s != null)]),
      lastWord: _positionOf(tokens[a.spans.lastIndexWhere((s) => s != null)]),
    );
  }

  int _positionOf(PhoneticToken t) => corpus.positionOf(t.word) ?? 0;

  /// Reports the finished words of [fit] in order. A word is finished when
  /// every sound unit it has a part in is (some words are said as several
  /// units — «يس» is «يا» + «سين» — and some units hold several words).
  ///
  /// Words said again (going back) are believed only if they fit well
  /// ([LocalPositionTrackerConfig.repeatCost]); otherwise that audio is
  /// reported as an extra sound. [strict]: every word must fit as well as a
  /// continuation, or none is placed.
  List<QuranMatchEvent> _emit(
    _Fit fit,
    int from,
    bool flush, {
    bool strict = false,
  }) {
    final afterCut = _cutWord;
    final tokens = fit.tokens;
    final frames = fit.excess.length;
    // Units in order: (first token, last token).
    final units = <(int, int)>[];
    for (var k = 0; k < tokens.length; k++) {
      if (k == 0 || tokens[k].unit != tokens[k - 1].unit) {
        units.add((k, k));
      } else {
        units[units.length - 1] = (units.last.$1, k);
      }
    }
    // Each word's last token.
    final wordEnd = <int, int>{};
    for (var k = 0; k < tokens.length; k++) {
      wordEnd[_positionOf(tokens[k])] = k;
    }
    final finished = <_Placed>[];
    var started = false;
    final pending = <int>[]; // words begun, not finished
    var pendingStart = frames;
    var pendingCost = 0.0, pendingFrames = 0, pendingSounds = 0;
    for (final (a, b) in units) {
      final aligned = fit.spans.sublist(a, b + 1).any((s) => s != null);
      if (!aligned) {
        if (started) break; // past what has been said
        continue;
      }
      started = true;
      // Finished: every sound that must be said is placed, and the audio
      // goes on past the last of them.
      var complete = true;
      var unitEnd = -1, unitStart = frames;
      for (var k = a; k <= b; k++) {
        final s = fit.spans[k];
        final required = !_droppable(tokens, k);
        if (s == null) {
          if (required) complete = false;
          continue;
        }
        if (required) pendingSounds++;
        unitEnd = math.max(unitEnd, s.end);
        unitStart = math.min(unitStart, s.start);
      }
      final laterPlaced =
          b + 1 < tokens.length && fit.spans.skip(b + 1).any((s) => s != null);
      if (!complete ||
          (!laterPlaced && !flush && frames - 1 - unitEnd < config.endMargin)) {
        break;
      }
      for (var f = unitStart; f <= unitEnd; f++) {
        pendingCost += fit.excess[f];
      }
      pendingFrames += unitEnd - unitStart + 1;
      pendingStart = math.min(pendingStart, unitStart);
      for (var k = a; k <= b; k++) {
        final p = _positionOf(tokens[k]);
        if (!pending.contains(p)) pending.add(p);
      }
      // Words ending in this unit are finished.
      final done = [
        for (final p in pending)
          if (wordEnd[p]! <= b) p,
      ];
      if (done.isEmpty) continue;
      finished.add(
        _Placed(
          done,
          _symbols(fit, pendingStart, unitEnd),
          pendingCost / pendingFrames,
          pendingStart,
          unitEnd,
          pendingSounds,
        ),
      );
      pending.removeWhere(done.contains);
      pendingStart = frames;
      pendingCost = 0;
      pendingFrames = 0;
      pendingSounds = 0;
    }
    if (finished.isEmpty) return const [];
    // The session's first word must fit on its own, and not be stretched
    // over far more audio than its sounds take: other speech (another
    // surah, English) can carry a short first word along with a later one
    // that fits — «بِسْمِ» over 4.6 s of «يسٓ», or at cost 1.4–1.8 before
    // a clear «ٱللَّهِ», «…أَحَدٌ ٱللَّهُ» as «بِسْمِ ٱللَّهِ» at 0.79. Its
    // audio is set aside as not the text.
    if (_emittedMax < 0) {
      final w = finished.first;
      final perSound = (w.end - w.start + 1) / math.max(1, w.sounds);
      // Just after a formula, its expected start fitting with its passage:
      // the word's own squeeze let pass ([_afterFormulaPass]).
      final squeezed =
          _afterFormulaPass &&
          _startAt != null &&
          w.words.first == _startAt &&
          finished.length > 1 &&
          finished.skip(1).every((n) => n.cost <= config.startCost);
      _afterFormulaPass = false;
      _formulaEndAt = null;
      // …and be where the recitation starts: a fit from there may leave
      // its first words empty and finish one further on («يَوْمِ» in
      // English, owner 2026-11-02).
      if ((!squeezed &&
              (w.cost > config.startCost ||
                  perSound > config.startFramesPerSound)) ||
          (_startAt != null && w.words.first != _startAt)) {
        _log(
          'not a start: ${w.words.map(_fmt).join(' ')} '
          '(cost ${w.cost.toStringAsFixed(2)}, '
          '${perSound.toStringAsFixed(1)} frames a sound)',
        );
        _mark = from + w.end + 1;
        _tail = const {};
        // A place located but not begun: look again, as at the start.
        _startAt = _anchor;
        _cursor = _anchor;
        _locked = _trusted;
        return const [];
      }
    }
    // No word is stretched over far more audio than its sounds take: other
    // speech carried along by a word that fits around it («ٱلرَّحْمَٰنِ»
    // over 6.8 s of English, owner 2026-11-02). The owner's 8,536 clearly
    // recited words: at most 15.9 frames a letter («الٓمٓ», its madd held).
    // The words before it are placed; its audio is set aside.
    // A word fitting only roughly (cost over 0.2): at most 13.9.
    final long = finished.indexWhere(
      (w) =>
          (w.end - w.start + 1) / math.max(1, w.heard.length) >
          (w.cost <= 0.2
              ? config.maxFramesPerLetter
              : config.maxFramesPerLetterRough),
    );
    if (long == 0) {
      final w = finished.first;
      _log(
        'too long for ${w.words.map(_fmt).join(' ')}: '
        '${w.end - w.start + 1} frames "${w.heard}"',
      );
      _mark = from + w.end + 1;
      _tail = const {};
      return [
        if (_emittedMax >= 0)
          const WordHeard(ref: null, heard: '…', similarity: 0),
      ];
    }
    if (long > 0) finished.removeRange(long, finished.length);
    _mark = from + finished.last.end + 1;
    lastPlacedFrame = _mark;
    // The closing sounds of the last word (its last 3 tokens placed).
    final closing = <int>{};
    for (var k = tokens.length - 1; k >= 0 && closing.length < 3; k--) {
      final sp = fit.spans[k];
      if (sp != null && sp.end <= finished.last.end) {
        closing.add(tokens[k].token);
      }
    }
    _tail = closing;
    if (strict && finished.any((w) => w.cost > config.followCost)) {
      _log('unplaced speech at ${from + finished.first.start}');
      return [
        if (_emittedMax >= 0)
          const WordHeard(ref: null, heard: '…', similarity: 0),
      ];
    }
    // Words said again, at the start: believed only if they fit well.
    var again = 0;
    while (again < finished.length &&
        finished[again].words.every(_placedWords.contains)) {
      again++;
    }
    final events = <QuranMatchEvent>[];
    // Leading words that don't fit well are not believed; the repeat is
    // what follows them, if it holds enough sounds.
    var skipTo = 0;
    while (skipTo < again && finished[skipTo].cost > config.repeatCost) {
      skipTo++;
    }
    final believed = finished.sublist(skipTo, again);
    if (believed.isNotEmpty &&
        (believed.fold(0, (n, w) => n + w.sounds) < config.minRepeatSounds ||
            believed.any((w) => w.cost > config.repeatCost))) {
      skipTo = again;
    }
    if (skipTo > 0) {
      _log(
        'not a repeat: '
        '${finished.take(skipTo).expand((w) => w.words).map(_fmt).join(' ')}'
        ' (cost ${finished.take(skipTo).map((w) => w.cost.toStringAsFixed(2)).join(' ')})',
      );
      if (_emittedMax >= 0) {
        events.add(const WordHeard(ref: null, heard: '…', similarity: 0));
      }
    }
    for (final w in finished.skip(skipTo)) {
      // Fitting worse than a continuation may (only at a pause, where the
      // expected word is let account for the sound before it): not shown
      // as said right — mumbling there once turned 112:3 green word by word
      // (owner, 2026-11-02). 1.2% of the owner's placed words.
      var similarity = w.cost >= config.wrongWordCost
          ? 0.4
          : w.cost > config.followCost
          ? 0.6
          : (1 - w.cost / (2 * config.wrongWordCost)).clamp(0.75, 1.0);
      // Placed at a "pause" with speech running on to the audio's end: the
      // word cut off by the chunk, its fit no measure of how it was said —
      // left to the pronunciation check (a held ghunnah heard as a pause,
      // the owner's «إِنَّ ٱللَّهَ», 3:199: «ٱللَّه» fitted to its first
      // half, cost 1.43, marked wrong; 2026-12-07).
      if (_cutAtPause && similarity < 0.75 && w.cost < config.wrongWordCost) {
        similarity = 0.75;
      }
      // The word after one placed at such a cut: its first sounds were
      // taken into the word before (owner's «ٱللَّهَ لَا», 4:48: the chunk
      // ended inside «لَا», «ٱللَّهَ» placed through its «لَا» and «لَا»
      // left two frames, cost 5.97, marked wrong; 2026-12-09) — left to the
      // pronunciation check too.
      final cut = afterCut;
      if (cut != null &&
          similarity < 0.75 &&
          w.words.first == cut.position + 1 &&
          from + w.start - cut.end <= _joinedGap) {
        similarity = 0.75;
      }
      if (similarity < 0.75 &&
          w.cost < _joinedHamdCost &&
          _joinedOnFromBasmala(w.words.first, from + w.start)) {
        similarity = 0.75;
      }
      if (similarity < 0.75 &&
          w.cost < _joinedWCost &&
          _joinedOnByW(fit.tokens, w.words.first, from + w.start)) {
        similarity = 0.75;
      }
      _log(
        'placed ${w.words.map(_fmt).join(' ')} at '
        '${from + w.start}..${from + w.end} "${w.heard}" '
        'cost ${w.cost.toStringAsFixed(2)}',
      );
      for (final p in w.words) {
        events.addAll(_place(p, w.heard, similarity));
        placements.add((
          ref: corpus.words[p].ref,
          start: from + w.start,
          end: from + w.end,
          sure: similarity >= 0.75,
        ));
        _lastPlacedWord = (position: p, end: from + w.end);
      }
    }
    _cutWord = _cutAtPause ? _lastPlacedWord : null;
    return events;
  }

  /// The last word placed before a pause cut inside speech ([_cutAtPause],
  /// or speech running to the audio's end at a flush): the word after it
  /// is not marked wrong on its fit alone.
  ({int position, int end})? _cutWord;

  /// The last word placed and the stream frame it ended on.
  ({int position, int end})? _lastPlacedWord;

  /// Al-Fatiha's basmala read on into «ٱلْحَمْدُ» (no pause): the model
  /// hears «…رَحِيمَ نَحْمَدُ» there — its «لْ» as «ن» — and the word fitted
  /// past [LocalPositionTrackerConfig.followCost] (0.88–1.02 in the owner's
  /// recitation of 2026-11-14, said right). Up to this cost it is taken as
  /// said right; worse is still a wrong word.
  static const _joinedHamdCost = 1.5;

  /// A word beginning with «و» read on from the word before («ٱللَّهِ
  /// وَكَانَ»): its glide is heard as that word's vowel, and the word, short
  /// of it, fitted at 0.90 in the owner's 4:100, said right, marked wrong
  /// (2026-12-11). Up to this cost it is left to the pronunciation check.
  static const _joinedWCost = 1.5;

  /// The gap (frames, 40 ms) between two words read on as one.
  static const _joinedGap = 4;

  /// [p] begins with «و», begun at stream frame [start] right after the
  /// word before it — read on, no pause.
  bool _joinedOnByW(List<PhoneticToken> tokens, int p, int start) {
    final last = _lastPlacedWord;
    if (last == null ||
        last.position != p - 1 ||
        start - last.end > _joinedGap) {
      return false;
    }
    for (final t in tokens) {
      if (_positionOf(t) == p) return t.symbol == 'و';
    }
    return false;
  }

  /// [p] is 1:2:1 («ٱلْحَمْدُ»), begun at stream frame [start] right after
  /// the basmala's last word (1:1:4) was placed — read on, no pause.
  bool _joinedOnFromBasmala(int p, int start) {
    final last = _lastPlacedWord;
    if (last == null || corpus.words[p].ref != (ayahId: 1002, wordIndex: 0)) {
      return false;
    }
    return corpus.words[last.position].ref == (ayahId: 1001, wordIndex: 3) &&
        start - last.end <= _joinedGap;
  }

  List<QuranMatchEvent> _place(int p, String heard, double similarity) {
    final events = <QuranMatchEvent>[];
    final previous = _current;
    if (previous != null && p > previous + 1) {
      for (var s = previous + 1; s < p; s++) {
        if (s > _emittedMax) events.add(WordSkipped(corpus.words[s].ref));
      }
    }
    if (p <= _emittedMax) events.add(WordRepeated(corpus.words[p].ref));
    final ref = corpus.words[p].ref;
    events
      ..add(WordHeard(ref: ref, heard: heard, similarity: similarity))
      ..add(CurrentWord(ref, confidence: similarity));
    if (similarity >= 0.75) {
      events.add(WordConfirmed(ref, similarity: similarity));
    }
    _current = p;
    _cursor = p + 1;
    _emittedMax = math.max(_emittedMax, p);
    // Going back: the words after it are ahead again (said once more, they
    // continue the recitation rather than repeat it).
    _placedWords
      ..removeWhere((q) => q > p)
      ..add(p);
    return events;
  }

  String _symbols(_Fit fit, int from, int to) {
    final out = StringBuffer();
    for (var k = 0; k < fit.tokens.length; k++) {
      final s = fit.spans[k];
      if (s != null && s.start >= from && s.end <= to) {
        out.write(fit.tokens[k].symbol);
      }
    }
    return out.toString();
  }

  String _fmt(int p) {
    final r = corpus.words[p.clamp(0, corpus.length - 1)].ref;
    return '${r.ayahId ~/ 1000}:${r.ayahId % 1000}:${r.wordIndex + 1}';
  }

  void _log(String line) => log?.call(line);
}

class _Fit {
  const _Fit({
    required this.tokens,
    required this.spans,
    required this.excess,
    required this.start,
    required this.alignedEnd,
    required this.cost,
    required this.prefixSpeech,
    required this.trailingSpeech,
    required this.pauseAfter,
    required this.fittedFrames,
    required this.requiredPlaced,
    required this.coverage,
    required this.firstWord,
    required this.lastWord,
  });

  final List<PhoneticToken> tokens;
  final List<FrameSpan?> spans;

  /// Per window frame, how much less likely its assigned label is than the
  /// model's best class.
  final Float64List excess;

  /// The first and last frame on a sound of the words.
  final int start, alignedEnd;

  /// Mean [excess] over [start]..[alignedEnd].
  final double cost;

  /// Frames where the model heard speech before [start] / after
  /// [alignedEnd]; silent frames right after [alignedEnd].
  final int prefixSpeech, trailingSpeech, pauseAfter;

  /// Frames on a sound of the words; required sounds placed, and their
  /// share of all the words' required sounds.
  final int fittedFrames, requiredPlaced;
  final double coverage;

  /// Corpus positions of the first and last word reached.
  final int firstWord, lastWord;
}

/// Finished words of one alignment: their sounds' frames and fit.
class _Placed {
  const _Placed(
    this.words,
    this.heard,
    this.cost,
    this.start,
    this.end,
    this.sounds,
  );

  final List<int> words;
  final String heard;
  final double cost;
  final int start, end, sounds;
}

class _Scored {
  const _Scored(
    this.alignment,
    this.area,
    this.scope,
    this.limit,
    this.firstWord,
    this.lastWord,
  );

  final _Fit alignment;

  /// Search area: 0 nearest; its name and cost limit.
  final int area;
  final String scope;
  final double limit;
  final int firstWord, lastWord;
}

/// The frames not yet placed (and a little before), on the stream's
/// frame timeline.
class _FrameBuffer {
  int start = 0;
  int _count = 0;
  int classes = 0;
  Duration frameDuration = const Duration(milliseconds: 40);
  Float32List _data = Float32List(0);

  int get end => start + _count;

  void add(TimedAcousticFrames chunk) {
    final f = chunk.frames;
    if (_count == 0) {
      start = chunk.start;
      classes = f.classes;
      frameDuration = f.frameDuration;
    }
    final skip = end - chunk.start; // overlap already held
    if (skip < 0) {
      // A gap (frames dropped upstream): start afresh after it.
      _count = 0;
      start = chunk.start;
      return add(chunk);
    }
    final added = f.frames - skip;
    if (added <= 0) return;
    final need = (_count + added) * classes;
    if (need > _data.length) {
      final grown = Float32List(math.max(need, _data.length * 2));
      grown.setRange(0, _count * classes, _data);
      _data = grown;
    }
    _data.setRange(_count * classes, need, f.logProbs, skip * classes);
    _count += added;
  }

  void dropBefore(int frame) {
    final drop = (frame - start).clamp(0, _count);
    if (drop == 0) return;
    _data.setRange(0, (_count - drop) * classes, _data, drop * classes);
    _count -= drop;
    start += drop;
  }

  double _at(int frame, int c) => _data[(frame - start) * classes + c];

  /// Whether [frame] holds some sound: its blank under 95% (the model's
  /// silence is surer than that; a faintly heard sound is not).
  bool hasSound(int frame) => _at(frame, ctcBlank) < _soundBlankLog;

  static final _soundBlankLog = math.log(0.95);

  int best(int frame) {
    var arg = 0;
    for (var c = 1; c < classes; c++) {
      if (_at(frame, c) > _at(frame, arg)) arg = c;
    }
    return arg;
  }

  bool isBlank(int frame) {
    final blank = _at(frame, ctcBlank);
    for (var c = 1; c < classes; c++) {
      if (_at(frame, c) > blank) return false;
    }
    return true;
  }

  int speechFrames(int from, int to) {
    var n = 0;
    for (var f = from; f < to; f++) {
      if (!isBlank(f)) n++;
    }
    return n;
  }

  AcousticFrames view(int from, int to) => AcousticFrames(
    frames: to - from,
    classes: classes,
    logProbs: Float32List.fromList(
      Float32List.sublistView(
        _data,
        (from - start) * classes,
        (to - start) * classes,
      ),
    ),
    frameDuration: frameDuration,
  );
}

/// Whether [tokens]' [k]th sound may go unsaid in following: a marker, a
/// vowel closing a sound unit (dropped at a stop), or a word's closing
/// silah — the long vowel of «بِهِۦ» / «لَهُۥ» and the vowel before it,
/// dropped at a stop anywhere ("بِهْ" at the waqf sign of 4:83, the
/// owner's, marked wrong, 2026-12-09). Said or not, the pronunciation
/// check judges it, with the pause forms.
bool _droppable(List<PhoneticToken> tokens, int k) {
  final t = tokens[k];
  if (t.optional || t.unitFinalVowel) return true;
  bool silah(int i) =>
      i < tokens.length &&
      tokens[i].kind == PhoneticTokenKind.long &&
      (tokens[i].sourceChar == '\u06E6' || tokens[i].sourceChar == '\u06E5') &&
      tokens[i].word == t.word &&
      (i + 1 == tokens.length || tokens[i + 1].word != t.word);
  return silah(k) || (t.kind == PhoneticTokenKind.vowel && silah(k + 1));
}
