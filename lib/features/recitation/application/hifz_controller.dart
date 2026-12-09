import '../../../ai/acoustic/quran_acoustic_verifier.dart'
    show RecitationErrorType, TajweedRule;
import '../../../memorization/application/activity_stats.dart';

import 'dart:async';
import 'dart:math' as math;
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../ai/acoustic/acoustic_frame_stream.dart';
import '../../../ai/hifz/hifz_judge.dart';
import '../../../ai/matching/local_quran_position_tracker.dart';
import '../../../ai/matching/quran_stream_matcher.dart';
import '../../../ai/matching/recitation_position_matcher.dart';
import '../../../ai/matching/quran_word_corpus.dart';
import '../../../ai/speech/live_quran_recognizer.dart';
import '../../../core/core_providers.dart';
import '../../../core/storage/storage_providers.dart';
import '../../../core/ui/full_bleed_content.dart';
import '../../../quran/domain/models/quran_location.dart';
import '../../../quran/domain/models/quran_refs.dart';
import '../../../quran/application/riwayah.dart';
import '../../../quran/quran_providers.dart';
import '../../../memorization/domain/test_grading.dart';
import '../../../memorization/memorization_providers.dart';
import '../../mushaf/application/mushaf_hide_mode.dart';
import '../../mushaf/application/mushaf_page_turn.dart';
import '../../mushaf/application/mushaf_page_verses.dart';
import '../../mushaf/application/mushaf_word_overlay.dart';
import 'acoustic_position_providers.dart';
import 'acoustic_settle.dart';
import 'acoustic_verification_controller.dart';
import 'local_acoustic_inference_controller.dart';
import 'recitation_ai_config.dart';
import 'recitation_providers.dart' show recitationClockProvider;
import 'recitation_position.dart';
import 'live_recognition_controller.dart';
import 'mushaf_recitation_target.dart';
import 'recitation_start.dart';
import 'mistake_hint.dart';
import 'quran_match_controller.dart' show quranWordCorpusProvider;
import 'recitation_session_controller.dart';

/// How a mistake noticed during recitation is signalled (Android).
enum MistakeAlert {
  off,
  vibrate,
  sound,
  both;

  bool get vibrates => this == vibrate || this == both;
  bool get beeps => this == sound || this == both;

  /// The alert that vibrates and / or beeps.
  static MistakeAlert of({required bool vibrate, required bool sound}) =>
      vibrate
      ? (sound ? both : MistakeAlert.vibrate)
      : (sound ? MistakeAlert.sound : off);
}

/// How strictly pronunciation is judged: every threshold of the check — letters,
/// vowels, shadda, sukun and, with tajweed, qalqala, madd and ghunnah — shifted
/// together ([AcousticVerificationController.withStrictness]).
enum RecitationStrictness { lenient, balanced, strict }

/// The Hifz settings' checking levels (owner, 2026-11-07): each sets how
/// strictly pronunciation is judged, whether tajweed is, and whether a
/// mistake holds the recitation until corrected. (Every setting, one by
/// one: [HifzSettings.advanced].)
enum HifzLevel {
  /// Letters and vowels only, leniently; the recitation goes on.
  gentle,

  /// As calibrated, tajweed too (the default).
  balanced,

  /// Everything, strictly; a mistake corrected before going on.
  strict,
}

/// The recitation modes with an explanation before their first run.
enum RecitationIntroMode { recite, loop, follow }

/// Configurable Hifz feedback.
class HifzSettings {
  const HifzSettings({
    // Off until chosen (owner, 2026-11-04): a mistake is marked and the
    // recitation goes on.
    this.strict = false,
    this.highlightCurrent = true,
    this.showMistakes = true,
    this.alert = MistakeAlert.vibrate,
    this.colorWords = true,
    this.tajweed = true,
    this.tajweedRules = defaultTajweedRules,
    this.sajdahReminder = true,
    this.strictness = RecitationStrictness.balanced,
    this.tajweedAlert = MistakeAlert.vibrate,
    this.pronunciationColor = defaultPronunciationColor,
    this.tajweedColor = defaultTajweedColor,
    this.introsSeen = const {},
    this.advanced = false,
    this.mistakeHints = true,
  });

  /// A sure mistake's hint in a small pill above its word while reciting
  /// (owner, 2026-11-16); on until turned off.
  final bool mistakeHints;

  /// Every setting shown, one by one (the sheet's "Advanced"), not the
  /// levels alone.
  final bool advanced;

  /// The level these settings are, if one.
  HifzLevel? get level {
    final allRules = tajweedRules.length == allTajweedRules.length;
    for (final l in HifzLevel.values) {
      final at = const HifzSettings().atLevel(l);
      if (strict == at.strict &&
          strictness == at.strictness &&
          tajweed == at.tajweed &&
          (!tajweed || allRules)) {
        return l;
      }
    }
    return null;
  }

  /// These settings at [level] (the others as they are).
  HifzSettings atLevel(HifzLevel level) => copyWith(
    strictness: switch (level) {
      HifzLevel.gentle => RecitationStrictness.lenient,
      HifzLevel.balanced => RecitationStrictness.balanced,
      HifzLevel.strict => RecitationStrictness.strict,
    },
    tajweed: level != HifzLevel.gentle,
    tajweedRules: allTajweedRules,
    strict: level == HifzLevel.strict,
    advanced: false,
  );

  /// The mode the explanation (how the check works) was shown for outside
  /// the guide — once for all three modes: any one, and it is not shown
  /// again (but in the guide, each time).
  final Set<RecitationIntroMode> introsSeen;

  /// The colours offered for a word with a pronunciation mistake (a letter
  /// or vowel) and for one whose only mistakes are tajweed, as ARGB — none
  /// of them green, yellow or red, which mean correct, skipped and wrong.
  static const pronunciationColors = [
    defaultPronunciationColor,
    0xFFD81B60, // pink
    0xFF8E24AA, // purple
    0xFF6D4C41, // brown
    0xFF00897B, // teal
  ];
  static const tajweedColors = [
    defaultTajweedColor,
    0xFF3949AB, // indigo
    0xFF00897B, // teal
    0xFF8E24AA, // purple
    0xFFD81B60, // pink
  ];
  static const defaultPronunciationColor = 0xFFEF6C00; // orange
  static const defaultTajweedColor = 0xFF039BE5; // light blue

  /// The ink of a word with a pronunciation mistake: one of
  /// [pronunciationColors].
  final int pronunciationColor;

  /// The ink of a word whose only mistakes are tajweed: one of
  /// [tajweedColors].
  final int tajweedColor;

  /// The page's inks for these colours: the chosen two and, with a
  /// pronunciation colour other than orange, a likely mistake still being
  /// checked in a lighter shade of it (orange's own is the page's peach).
  Map<MushafWordMark, int> get inks => {
    MushafWordMark.tashkeel: pronunciationColor,
    MushafWordMark.tajweed: tajweedColor,
    if (pronunciationColor != defaultPronunciationColor)
      MushafWordMark.checking: _lighter(pronunciationColor),
  };

  static int _lighter(int argb) {
    int channel(int shift) {
      final c = (argb >> shift) & 0xFF;
      return (c + (255 - c) * 0.55).round() << shift;
    }

    return 0xFF000000 | channel(16) | channel(8) | channel(0);
  }

  /// The rules offered before the choice was saved with them.
  static const _rulesBeforeIdghamMim = [
    'ikhfa',
    'iqlab',
    'ikhfaShafawi',
    'idgham',
    'qalqala',
    'madd',
  ];

  static const allTajweedRules = {
    TajweedRule.ikhfa,
    TajweedRule.iqlab,
    TajweedRule.ikhfaShafawi,
    TajweedRule.idghamMim,
    TajweedRule.idgham,
    TajweedRule.qalqala,
    TajweedRule.madd,
    TajweedRule.ghunnah,
  };

  /// Every rule, on until chosen.
  static const defaultTajweedRules = allTajweedRules;

  /// With [tajweed]: the rules judged (each can be turned off).
  final Set<TajweedRule> tajweedRules;

  /// Reciting an ayah of prostration: a reminder of Sujood al-Tilawah
  /// (once per app session).
  final bool sajdahReminder;

  /// How strictly pronunciation is judged (balanced: as calibrated).
  final RecitationStrictness strictness;

  /// Vibrate or beep on a tajweed mistake (a word whose only mistakes are
  /// tajweed), apart from [alert] for letters, vowels and words.
  final MistakeAlert tajweedAlert;

  /// Judge tajweed in the pronunciation check (idghām, ikhfāʾ, iqlāb …);
  /// off, only the letters and vowels.
  final bool tajweed;

  /// Mistakes hold the test until corrected (see [HifzConfig.strict]).
  final bool strict;

  /// Mark where the next word is.
  final bool highlightCurrent;

  /// Mark wrong, skipped and uncertain words.
  final bool showMistakes;

  /// Vibrate or beep on a mistake (Android).
  final MistakeAlert alert;

  /// Colour recited words: correct green, skipped yellow, wrong red.
  final bool colorWords;

  /// As they apply when recitation only follows the reciter
  /// ([recitationTrackingOnlyProvider]): no mistake marked, alerted,
  /// hinted at or held on.
  HifzSettings trackingOnly() => copyWith(
    strict: false,
    showMistakes: false,
    alert: MistakeAlert.off,
    tajweedAlert: MistakeAlert.off,
    mistakeHints: false,
  );

  HifzSettings copyWith({
    bool? strict,
    bool? highlightCurrent,
    bool? showMistakes,
    MistakeAlert? alert,
    bool? colorWords,
    bool? tajweed,
    Set<TajweedRule>? tajweedRules,
    bool? sajdahReminder,
    RecitationStrictness? strictness,
    MistakeAlert? tajweedAlert,
    int? pronunciationColor,
    int? tajweedColor,
    Set<RecitationIntroMode>? introsSeen,
    bool? advanced,
    bool? mistakeHints,
  }) => HifzSettings(
    strict: strict ?? this.strict,
    highlightCurrent: highlightCurrent ?? this.highlightCurrent,
    showMistakes: showMistakes ?? this.showMistakes,
    alert: alert ?? this.alert,
    colorWords: colorWords ?? this.colorWords,
    tajweed: tajweed ?? this.tajweed,
    tajweedRules: tajweedRules ?? this.tajweedRules,
    sajdahReminder: sajdahReminder ?? this.sajdahReminder,
    strictness: strictness ?? this.strictness,
    tajweedAlert: tajweedAlert ?? this.tajweedAlert,
    pronunciationColor: pronunciationColor ?? this.pronunciationColor,
    tajweedColor: tajweedColor ?? this.tajweedColor,
    introsSeen: introsSeen ?? this.introsSeen,
    advanced: advanced ?? this.advanced,
    mistakeHints: mistakeHints ?? this.mistakeHints,
  );

  Map<String, Object> toJson() => {
    'strict': strict,
    'highlightCurrent': highlightCurrent,
    'showMistakes': showMistakes,
    'alert': alert.name,
    'colorWords': colorWords,
    'tajweed': tajweed,
    'tajweedRules': [for (final r in tajweedRules) r.name],
    // The rules offered when chosen: one added since is on (it was never
    // turned off).
    'tajweedRulesKnown': [for (final r in TajweedRule.values) r.name],
    'sajdahReminder': sajdahReminder,
    'strictness': strictness.name,
    'tajweedAlert': tajweedAlert.name,
    'pronunciationColor': pronunciationColor,
    'tajweedColor': tajweedColor,
    'introsSeen': [for (final m in introsSeen) m.name],
    'advanced': advanced,
    'mistakeHints': mistakeHints,
  };

  static HifzSettings fromJson(Object? json) {
    if (json is! Map) return const HifzSettings();
    bool read(String key, bool fallback) =>
        json[key] is bool ? json[key] as bool : fallback;
    // (Saved before the alert choice: a vibrate switch.)
    final alert =
        MistakeAlert.values.asNameMap()[json['alert']] ??
        (read('vibrate', true) ? MistakeAlert.vibrate : MistakeAlert.off);
    return HifzSettings(
      strict: read('strict', false),
      highlightCurrent: read('highlightCurrent', true),
      showMistakes: read('showMistakes', true),
      alert: alert,
      colorWords: read('colorWords', true),
      tajweed: read('tajweed', true),
      // (Saved before the per-rule choice: every rule. A rule added since
      // the choice — idghām into mīm, 2026-10-24 — on.)
      tajweedRules: json['tajweedRules'] is List
          ? {
              for (final n in json['tajweedRules'] as List)
                ?TajweedRule.values.asNameMap()[n],
              for (final r in defaultTajweedRules)
                if (!(json['tajweedRulesKnown'] is List
                        ? json['tajweedRulesKnown'] as List
                        : _rulesBeforeIdghamMim)
                    .contains(r.name))
                  r,
            }
          : defaultTajweedRules,
      sajdahReminder: read('sajdahReminder', true),
      strictness:
          RecitationStrictness.values.asNameMap()[json['strictness']] ??
          RecitationStrictness.balanced,
      // (Saved before the tajweed alert: as the mistake alert.)
      tajweedAlert:
          MistakeAlert.values.asNameMap()[json['tajweedAlert']] ?? alert,
      // Only a colour still offered.
      pronunciationColor:
          pronunciationColors.contains(json['pronunciationColor'])
          ? json['pronunciationColor'] as int
          : defaultPronunciationColor,
      tajweedColor: tajweedColors.contains(json['tajweedColor'])
          ? json['tajweedColor'] as int
          : defaultTajweedColor,
      introsSeen: {
        if (json['introsSeen'] is List)
          for (final n in json['introsSeen'] as List)
            ?RecitationIntroMode.values.asNameMap()[n],
        // (Saved when only Recite had one.)
        if (read('introSeen', false)) RecitationIntroMode.recite,
      },
      advanced: read('advanced', false),
      mistakeHints: read('mistakeHints', true),
    );
  }
}

/// Whether recitation only follows the reciter, judging nothing: under
/// Warsh, whose recitation the model (trained on Hafs) would mark wrong
/// where the riwayat differ (owner, 2026-12-08: Loop and Follow along on,
/// tracking only). No marks, alerts, hints, holds until corrected, grades
/// or results.
final recitationTrackingOnlyProvider = Provider<bool>(
  (ref) => ref.watch(riwayahProvider) == Riwayah.warsh,
);

class HifzSettingsController extends Notifier<HifzSettings> {
  static const storageKey = 'hifz.settings.v1';

  /// The settings as chosen and saved; [state]: as they apply (tracking
  /// only: [HifzSettings.trackingOnly]).
  var _saved = const HifzSettings();
  var _restoring = false;

  @override
  HifzSettings build() {
    // A riwayah chosen: the settings applied anew.
    ref.listen(recitationTrackingOnlyProvider, (_, _) => state = _applied());
    if (!_restoring) {
      _restoring = true;
      unawaited(_restore());
    }
    return _applied();
  }

  HifzSettings _applied() =>
      ref.read(recitationTrackingOnlyProvider) ? _saved.trackingOnly() : _saved;

  Future<void> _restore() async {
    try {
      final raw = await ref.read(browserStorageProvider).getString(storageKey);
      if (raw != null && ref.mounted) {
        _saved = HifzSettings.fromJson(jsonDecode(raw));
        state = _applied();
      }
    } catch (_) {
      // Defaults.
    }
  }

  void update(HifzSettings settings) {
    // Tracking only: what it turns off stays as chosen for Hafs.
    _saved = ref.read(recitationTrackingOnlyProvider)
        ? settings.copyWith(
            strict: _saved.strict,
            showMistakes: _saved.showMistakes,
            alert: _saved.alert,
            tajweedAlert: _saved.tajweedAlert,
            mistakeHints: _saved.mistakeHints,
          )
        : settings;
    state = _applied();
    unawaited(
      ref
          .read(browserStorageProvider)
          .setString(storageKey, jsonEncode(_saved.toJson())),
    );
  }
}

final hifzSettingsProvider =
    NotifierProvider<HifzSettingsController, HifzSettings>(
      HifzSettingsController.new,
    );

/// Vibrates on a mistake; overridden in tests.
/// A short vibration for a mistake (Android: the device's vibrator — the
/// touch-feedback setting MIUI and others often turn down is not used;
/// iOS: the haptic engine; not in a browser, which has the sound only).
final hifzHapticsProvider = Provider<void Function()>((ref) {
  final capabilities = ref.watch(platformCapabilitiesProvider);
  final native = capabilities.isAndroid || capabilities.isIOS;
  const channel = MethodChannel('tahfeez/alert');
  return native
      ? () => unawaited(channel.invokeMethod<void>('vibrate', 120))
      : () {};
});

/// A gentle double tap for a page recited to its end (Android: the
/// device's vibrator, softly).
final hifzPageDoneHapticsProvider = Provider<void Function()>((ref) {
  final capabilities = ref.watch(platformCapabilitiesProvider);
  const channel = MethodChannel('tahfeez/alert');
  return capabilities.isAndroid
      ? () => unawaited(channel.invokeMethod<void>('pageDone'))
      : () {};
});

/// A short, soft beep for a mistake (Android, iOS; the web: Web Audio).
final hifzBeepProvider = Provider<void Function()>((ref) {
  final capabilities = ref.watch(platformCapabilitiesProvider);
  final native =
      capabilities.isAndroid || capabilities.isIOS || capabilities.isWeb;
  const channel = MethodChannel('tahfeez/alert');
  return native ? () => unawaited(channel.invokeMethod<void>('beep')) : () {};
});

/// A chosen memorization range (whole ayahs, inclusive).
typedef HifzRange = ({VerseRef from, VerseRef to});

/// A range to test, chosen outside the Mushaf (the Memorize tab's tasks):
/// the Hifz test takes it as its range once the Mushaf is open.
class RequestedHifzRange extends Notifier<HifzRange?> {
  @override
  HifzRange? build() => null;

  /// Its first words given, not recited ("Test me"): shown before the
  /// test starts and not judged.
  int prompt = 0;

  void request(HifzRange range, {int prompt = 0}) {
    this.prompt = prompt;
    state = range;
  }

  void clear() {
    prompt = 0;
    state = null;
  }
}

final requestedHifzRangeProvider =
    NotifierProvider<RequestedHifzRange, HifzRange?>(RequestedHifzRange.new);

/// How a loop repeats its range.
enum HifzLoopMode {
  /// The whole range, then from its first ayah again.
  range,

  /// Each ayah the set number of times, then the next.
  eachAyah,
}

/// Loop recitation: the range recited [count] times — whole, or ayah by
/// ayah ([mode]) — each time tested afresh (with hide mode on, hidden
/// again).
class HifzLoop {
  const HifzLoop({
    this.mode = HifzLoopMode.eachAyah,
    this.count = 3,
    this.perAyah = 1,
    this.strict = false,
  });

  final HifzLoopMode mode;
  final int count;

  /// The whole range ([HifzLoopMode.range]): within each pass, each ayah
  /// this many times before the next.
  final int perAyah;

  /// After a pass with a mistake, the loop waits — its marks in view — to
  /// be recited again or skipped ([HifzController.loopTryAgain] /
  /// [HifzController.loopSkip]).
  final bool strict;

  /// Tested an ayah at a time (each ayah, or a range pass ayah by ayah).
  bool get byAyah => mode == HifzLoopMode.eachAyah || perAyah > 1;

  static const maxCount = 99;

  HifzLoop copyWith({
    HifzLoopMode? mode,
    int? count,
    int? perAyah,
    bool? strict,
  }) => HifzLoop(
    mode: mode ?? this.mode,
    count: count ?? this.count,
    perAyah: perAyah ?? this.perAyah,
    strict: strict ?? this.strict,
  );
}

class HifzState {
  const HifzState({
    this.range,
    this.running = false,
    this.first,
    this.last,
    this.revealed = const {},
    this.marked = const {},
    this.expected,
    this.reviewing,
    this.pending,
    this.counts = const {},
    this.recent = const [],
    this.completed = false,
    this.loop,
    this.repetition = 0,
    this.loopAyah,
    this.ayahRepetition = 1,
    this.loopReview = false,
  });

  /// The range chosen, or `null` for "from the visible page to the end of
  /// its surah".
  final HifzRange? range;

  /// A session is testing right now.
  final bool running;

  /// First and last word of the range being (or last) tested; `null` when
  /// no test has started.
  final WordRef? first, last;
  final Set<WordRef> revealed;
  final Map<WordRef, HifzVerdict> marked;

  /// The next word the reciter should say.
  final WordRef? expected;

  /// While going back over recited words: the next word of that review.
  final WordRef? reviewing;

  /// A mistake on [expected] awaiting correction.
  final HifzVerdict? pending;
  final Map<HifzVerdict, int> counts;

  /// The latest few judgements, newest last.
  final List<HifzEvent> recent;

  /// The range (with a loop, the whole loop) has been recited.
  final bool completed;

  /// Loop recitation over [range], or `null`.
  final HifzLoop? loop;

  /// Which time the loop's range (or [loopAyah]) is being recited, from 1;
  /// `0` before a loop starts.
  final int repetition;

  /// Looping ayah by ayah: the ayah being recited.
  final VerseRef? loopAyah;

  /// A whole-range loop recited ayah by ayah ([HifzLoop.perAyah]): which
  /// time [loopAyah] is being recited in this pass, from 1.
  final int ayahRepetition;

  /// A strict loop's pass ended with mistakes: the loop waits, its marks
  /// in view, to be recited again or skipped.
  final bool loopReview;

  /// Whether a test's masks are on the page (running or just finished).
  bool get active => first != null && last != null;

  bool isHidden(WordRef ref) =>
      active &&
      compareWordRefs(ref, first!) >= 0 &&
      compareWordRefs(ref, last!) <= 0 &&
      !revealed.contains(ref);

  HifzState copyWith({
    HifzRange? Function()? range,
    bool? running,
    HifzLoop? Function()? loop,
    bool? loopReview,
  }) => HifzState(
    range: range == null ? this.range : range(),
    running: running ?? this.running,
    first: first,
    last: last,
    revealed: revealed,
    marked: marked,
    expected: expected,
    pending: pending,
    counts: counts,
    recent: recent,
    completed: completed,
    loop: loop == null ? this.loop : loop(),
    repetition: repetition,
    loopAyah: loopAyah,
    ayahRepetition: ayahRepetition,
    loopReview: loopReview ?? this.loopReview,
  );
}

/// Milestone R5: Live Hifz Mode — a memorization test over live
/// recitation. Every recitation session is a test: a [HifzJudge] tracks
/// the expected word and every mistake. With hide mode on, the words
/// ahead are hidden and each is revealed as it is recited; with the page
/// visible, only the next word is highlighted. Hide mode's reveal/hide
/// buttons drive the test while it runs.
class HifzController extends Notifier<HifzState> {
  /// Follows the reciter: from recognized text ([QuranStreamMatcher]) or,
  /// on the device, from acoustic frames ([LocalQuranPositionTracker]).
  RecitationPositionMatcher? _matcher;
  HifzJudge? _judge;
  QuranWordCorpus? _corpus;
  StreamSubscription<LiveRecognitionEvent>? _recognition;
  StreamSubscription<TimedAcousticFrames>? _frames;
  LocalAcousticInferenceController? _inference;
  PhonemeResources? _phonemes;
  bool _acousticPosition = false;
  String? _sessionId;
  bool _listening = false;
  int? _turnedFor;

  /// A page recited to its end turns to the next one after this long, so
  /// its last word's mark shows first.
  static const _pageDoneHold = Duration(milliseconds: 500);
  Timer? _turnLater;

  /// With the page visible the reciter may start anywhere: the test begins
  /// once the matcher has located them.
  bool _locating = false;

  @override
  HifzState build() {
    // A recitation's overlay belongs to this controller: leaving the
    // Mushaf (which disposes it) ends it. (The colours of finished ones
    // are kept: see [KeptMarks].)
    final overlay = ref.read(mushafWordOverlayProvider.notifier);
    ref.listen(hifzSettingsProvider, (_, next) {
      Future.microtask(
        () => overlay.showKept(
          words: next.colorWords,
          mistakes: next.showMistakes,
        ),
      );
    }, fireImmediately: true);
    ref.onDispose(() {
      _pacer?.cancel();
      _turnLater?.cancel();
      unawaited(_recognition?.cancel());
      unawaited(_frames?.cancel());
      Future.microtask(() => overlay.set(null));
    });
    ref.listen(quranWordCorpusProvider, (_, next) {
      _corpus = next.value;
      // A prompt asked for before the corpus was loaded: shown now.
      if (_corpus != null && _prompt > 0) {
        Future.microtask(() {
          if (ref.mounted) _showPrompt();
        });
      }
    }, fireImmediately: true);
    ref.listen(recitationSessionControllerProvider, (_, next) {
      _onSession(next);
    });
    ref.listen(hifzSettingsProvider, (_, _) => _updateOverlay());
    // A range chosen outside the Mushaf: taken as the test's range.
    ref.listen(requestedHifzRangeProvider, (_, next) {
      if (next == null) return;
      Future.microtask(() {
        if (!ref.mounted || state.running) return;
        final requested = ref.read(requestedHifzRangeProvider.notifier);
        setRange(next, prompt: requested.prompt);
        requested.clear();
      });
    }, fireImmediately: true);
    // Share the reciter's position (see recitationPositionProvider).
    listenSelf((_, next) {
      ref
          .read(recitationPositionProvider.notifier)
          .set(
            next.running || next.completed ? next.expected ?? next.last : null,
          );
    });
    // Pronunciation verdicts from the acoustic verifier colour words too.
    ref.listen(acousticVerificationControllerProvider, (previous, next) {
      if (identical(previous?.words, next.words)) return;
      _updateOverlay();
      // A pronunciation mistake newly heard on a recited word: alert too.
      final judge = _judge;
      if (judge == null) return;
      // (A loop's previous repetition, checked once the next has begun:
      // its words were recited.)
      for (final MapEntry(key: w, value: r) in next.words.entries) {
        final before = previous?.words[w];
        // A confirmed mistake (the ayah's check), or a quick early verdict
        // of a kind rarely withdrawn ([AcousticWordResult.isSure]); others
        // are sometimes withdrawn by the ayah's check. Once per word.
        if (!r.isSure ||
            (before != null && before.isSure && before.pass == r.pass)) {
          continue;
        }
        if (r.pass < _pass ||
            (r.pass == _pass &&
                judge.revealed.contains(judge.corpus.positionOf(w)))) {
          _alert([w], pass: r.pass, tajweed: r.isTajweedOnly);
        }
      }
    });
    ref.listen(mushafHideModeProvider, (previous, next) {
      if (previous?.enabled == next.enabled) return;
      // Turning hide mode on or off: a finished recitation's colours no
      // longer this controller's to show (they are kept: on the words
      // hide mode uncovers).
      final overlay = ref.read(mushafWordOverlayProvider.notifier);
      if (_results) {
        _results = false;
        _judge = null;
        overlay.set(null);
      }
      _updateOverlay();
    });
    // Turning pages by hand: listen for the reciter on the new page(s).
    ref.listen(mushafRecitationTargetProvider, (_, _) => _onPagesChanged());
    ref.listen(mushafPageWordRangesProvider, (_, _) {
      _onPagesChanged();
      // A "Test me" question's page now on screen.
      _showPrompt();
    });
    ref.listen(fullBleedContentProvider, (_, _) => _onPagesChanged());
    _acousticPosition =
        ref.watch(recitationAiConfigProvider).position ==
        RecitationPositionSource.acoustic;
    if (_acousticPosition) {
      // On the device: the reciter is followed from the acoustic frames.
      ref.listen(quranPhonemeResourcesProvider, (_, next) {
        _phonemes = next.value;
      }, fireImmediately: true);
      final inference = ref.watch(
        localAcousticInferenceControllerProvider.notifier,
      );
      _inference = inference;
      _frames = inference.frames.listen(_onFrames);
    } else {
      final recognition = ref.watch(liveRecognitionControllerProvider.notifier);
      _recognition = recognition.events.listen(_onRecognition);
    }
    return const HifzState();
  }

  void setRange(HifzRange? range, {int prompt = 0}) {
    _prompt = range == null ? 0 : prompt;
    _promptShownOn = null;
    state = state.copyWith(range: () => range);
    _showPrompt();
  }

  /// The range's first words given, not recited ("Test me": see
  /// [RequestedHifzRange.prompt]) — until its test starts.
  var _prompt = 0;

  /// The page the given words were uncovered on, once it was on screen.
  int? _promptShownOn;

  /// A "Test me" question: hide mode uncovers its page from the question's
  /// first word, its given words shown — then revealing, hiding, scrolling
  /// and turning pages go on as they always do (hidden back past it, the
  /// page is covered whole again). Waits for its page to be on screen.
  void _showPrompt() {
    final range = state.range, corpus = _corpus;
    if (_prompt == 0 || range == null || corpus == null) return;
    if (state.running || state.loop != null || _promptShownOn != null) return;
    final start = corpus.verseStartPosition(range.from);
    if (start == null) return;
    for (final MapEntry(key: page, value: words)
        in ref.read(mushafPageWordRangesProvider).entries) {
      final from = corpus.positionOf(words.first);
      final to = corpus.positionOf(words.last);
      if (from == null || to == null || start < from || start > to) continue;
      // A new question: the last recitation's colours go.
      if (_results) {
        _results = false;
        _judge = null;
        ref.read(mushafWordOverlayProvider.notifier).set(null);
      }
      _promptShownOn = page;
      ref
          .read(mushafHideModeProvider.notifier)
          .showFrom(page, start: start - from, count: _prompt);
      return;
    }
  }

  /// The words of the question shown when its test starts (the given ones,
  /// and any revealed by hand since): given, not recited.
  int _promptGiven(int start, int end) {
    final page = _promptShownOn;
    final corpus = _corpus;
    if (page == null || corpus == null) return 0;
    final hide = ref.read(mushafHideModeProvider);
    final words = ref.read(mushafPageWordRangesProvider)[page];
    final from = words == null ? null : corpus.positionOf(words.first);
    // Hidden back past it (the page covered again): nothing given.
    if (from == null || hide.startOf(page) != start - from) return 0;
    final shown = hide.revealedOn(page) - (start - from);
    return shown.clamp(0, end - start + 1);
  }

  /// The range chosen before a loop (restored when its session ends).
  HifzRange? _rangeBeforeLoop;

  /// Loops [range] in the next recitation session (started right after);
  /// the session's end ends the loop. [showBefore]: the words before the
  /// range stay shown in hide mode (Follow along).
  ///
  /// [keepMarks]: the page's colours so far stay as this loop is recited
  /// (Follow along's later turns: its earlier ones').
  void setLoop(
    HifzRange range,
    HifzLoop loop, {
    bool showBefore = false,
    bool keepMarks = false,
    bool ownLoop = true,
  }) {
    if (state.running) return;
    if (state.loop == null) _rangeBeforeLoop = state.range;
    _showBefore = showBefore;
    _keepMarks = keepMarks;
    _ownLoop = ownLoop;
    state = state.copyWith(range: () => range, loop: () => loop);
  }

  /// Whether the running test has heard a word of [ayahId] recited (not
  /// revealed by hand).
  bool recitedIn(int ayahId) {
    final judge = _judge;
    if (judge == null) return false;
    final words = judge.corpus.words;
    return judge.revealed.any(
      (p) => !judge.given.contains(p) && words[p].ref.ayahId == ayahId,
    );
  }

  /// The last finished test and its pass, for [lastPronunciation].
  HifzJudge? _lastTest;
  int _lastTestPass = 0;

  /// How the last finished recitation was pronounced, word by word: the
  /// right words recited whose pronunciation was checked, those whose only
  /// mistakes are tajweed, and those with a vowel said wrong or left out
  /// (sure verdicts only; for the first recitations' hints).
  ({int checked, int tajweed, int vowels}) lastPronunciation() {
    final judge = _lastTest;
    if (judge == null) return (checked: 0, tajweed: 0, vowels: 0);
    final acoustic = ref.read(acousticVerificationControllerProvider).words;
    var checked = 0, tajweed = 0, vowels = 0;
    for (final p in judge.revealed) {
      if (judge.given.contains(p)) continue;
      final verdict = judge.marked[p];
      if (verdict != null && verdict != HifzVerdict.correct) continue;
      final a = acoustic[judge.corpus.words[p].ref];
      if (a == null || a.pass != _lastTestPass) continue;
      if (a.type == RecitationErrorType.uncertain) continue;
      checked++;
      if (!a.isMistake || !a.isSure) continue;
      if (a.isTajweedOnly) {
        tajweed++;
      } else if (a.errors.any(
        (e) =>
            e.type == RecitationErrorType.wrongVowel ||
            e.type == RecitationErrorType.missingVowel,
      )) {
        vowels++;
      }
    }
    return (checked: checked, tajweed: tajweed, vowels: vowels);
  }

  /// The words before the range stay shown (see [setLoop]); for one
  /// session.
  var _showBefore = false;
  var _keepMarks = false;

  /// Follow along: the colours of its earlier turns, kept on the page as
  /// the next ayahs are recited (a new recitation outside it clears them).
  var _carried = const <WordRef, MushafWordMark>{};

  /// [marks] with the earlier turns' colours ([_carried]) — except on the
  /// words between [first] and [last], recited now.
  Map<WordRef, MushafWordMark> _withCarried(
    Map<WordRef, MushafWordMark> marks,
    WordRef first,
    WordRef last,
  ) => _carried.isEmpty
      ? marks
      : {
          for (final e in _carried.entries)
            if (compareWordRefs(e.key, first) < 0 ||
                compareWordRefs(e.key, last) > 0)
              e.key: e.value,
          ...marks,
        };

  /// The reciter's own loop — not Follow along's turns (`ownLoop: false`
  /// to [setLoop]), which check, review and end their own way: its last
  /// time of an ayah (or of the range) with a mistake waits to be tried
  /// again (once more, each time) or skipped, and its end ends the
  /// recitation (owner, 2026-11-08).
  var _ownLoop = true;

  /// A loop's passes before this one, each with its number: their colours
  /// stay until their words are recited again — not wiped between passes
  /// (owner, 2026-11-08). Worked out afresh each time, so a pass's
  /// pronunciation verdicts arriving after it ended (its last ayah's, as a
  /// rule — every one, looping an ayah at a time) still colour its words.
  final _finishedPasses = <(HifzJudge, int)>[];

  /// The colours of [_finishedPasses], later passes over earlier ones (none
  /// with words not coloured).
  Map<WordRef, MushafWordMark> _earlierMarks(
    Map<WordRef, AcousticWordResult> acoustic,
    HifzSettings settings,
  ) => !settings.colorWords
      ? const {}
      : {
          for (final (judge, pass) in _finishedPasses)
            for (final p in judge.revealed)
              if (!judge.given.contains(p))
                judge.corpus.words[p].ref: switch (judge.marked[p]) {
                  HifzVerdict.skipped => MushafWordMark.skipped,
                  HifzVerdict.wrong ||
                  HifzVerdict.selfCorrected => MushafWordMark.wrong,
                  _ => _pronunciationMark(
                    acoustic[judge.corpus.words[p].ref],
                    pass,
                  ),
                },
        };

  /// The pass being recited: one more each time a loop starts again (see
  /// [recitationPassProvider]).
  int _pass = 0;

  void _setPass(int pass) {
    _pass = pass;
    ref.read(recitationPassProvider.notifier).set(pass);
  }

  /// Reveals the expected word (or the rest of its ayah) without it being
  /// recited — it counts as skipped.
  void revealNext({bool wholeAyah = false}) {
    final judge = _judge;
    if (judge == null) return;
    _publish(judge.revealManually(wholeAyah: wholeAyah));
    if (!_loopOn()) {
      _followPage();
      _endFinishedRange();
    }
  }

  /// Hides the last revealed word (or back to the start of its ayah) and
  /// expects it next.
  void hideBack({bool wholeAyah = false}) {
    final judge = _judge;
    if (judge == null || !judge.hideBack(wholeAyah: wholeAyah)) return;
    _turnedFor = null;
    _publish(const []);
    _followPage();
  }

  /// A finished test's colours are still on the page (until hide mode is
  /// toggled or the next recitation starts).
  bool _results = false;

  /// Ends the test, carrying its progress into hide mode. The recited
  /// words keep their colours — verdicts still arriving for its last words
  /// included — while the page is otherwise back to normal.
  void _clear() {
    _showHeld();
    if (_judge case final judge?) _restoreKept(judge);
    if (_judge case final judge?) {
      _record(judge);
      _lastTest = judge;
      _lastTestPass = _pass;
    }
    _syncToHideMode();
    _matcher = null;
    _locating = false;
    // A loop lasts one session.
    _showBefore = false;
    _keepMarks = false;
    _ownLoop = true;
    state = HifzState(
      range: state.loop != null ? _rangeBeforeLoop : state.range,
    );
    _loopEnd = null;
    _results = _judge != null && ref.read(hifzSettingsProvider).colorWords;
    if (_results) {
      _updateOverlay();
    } else {
      _judge = null;
      ref.read(mushafWordOverlayProvider.notifier).set(null);
    }
  }

  /// Pushes the test onto the page: the next word marked and, with hide
  /// mode on, the range hidden except the words revealed.
  void _updateOverlay() {
    final s = state;
    if (_results) {
      _showResults();
      return;
    }
    if (!s.active) return;
    final settings = ref.read(hifzSettingsProvider);
    final expected = s.expected;
    // Recited words coloured by how they went; the word to recite next
    // marked with a band — red while a mistake on it awaits correction.
    final judge = _judge;
    final review = judge?.reviewing;
    final reviewing = review == null ? null : judge!.corpus.words[review].ref;
    final acoustic = ref.read(acousticVerificationControllerProvider).words;
    // Words recited but still to be shown, one after another.
    final held = _held.toSet();
    final next = held.isEmpty ? expected : _held.first;
    // A page turned back to (the page visible): its colours from before on
    // the words not recited again yet ([_keptShown]).
    final kept = _keptShown;
    HifzVerdict? verdictOf(int p) =>
        judge!.revealed.contains(p) ? judge.marked[p] : kept?.marked[p];
    final marks = <WordRef, MushafWordMark>{
      if (settings.colorWords && judge != null)
        for (final p in {...judge.revealed, ...?kept?.revealed})
          if (!judge.given.contains(p) &&
              !held.contains(judge.corpus.words[p].ref))
            judge.corpus.words[p].ref: switch (verdictOf(p)) {
              HifzVerdict.skipped => MushafWordMark.skipped,
              HifzVerdict.wrong ||
              HifzVerdict.selfCorrected => MushafWordMark.wrong,
              // The right word — was it pronounced right? (acoustic check)
              // Only a mistake is marked: "uncertain" (the on-device model
              // could not tell) was a fifth of a good reciter's words on
              // the phone — noise, not feedback.
              _ => _pronunciationMark(
                acoustic[judge.corpus.words[p].ref],
                _pass,
              ),
            },
      // Going back over revealed words: the band follows the reciter.
      if (reviewing != null && settings.highlightCurrent)
        reviewing: MushafWordMark.current
      else if (expected != null && s.pending != null && settings.showMistakes)
        expected: MushafWordMark.mistake
      else if (next != null && settings.highlightCurrent)
        next: MushafWordMark.current,
    };
    final shown = _withSettings(marks, settings);
    final earlier = _withSettings(_earlierMarks(acoustic, settings), settings);
    final revealed = {..._loopDone, ...s.revealed}.difference(held);
    final hiding = ref.read(mushafHideModeProvider).enabled;
    ref
        .read(mushafWordOverlayProvider.notifier)
        .set(
          MushafWordOverlay(
            first: s.first!,
            // Looping ayah by ayah: the ayahs still to come stay hidden too.
            last: _loopEnd ?? s.last!,
            revealed: revealed,
            marks: _withCarried(
              {
                // A loop's earlier passes: their colours until recited
                // again (on the words in view).
                for (final e in earlier.entries)
                  if (!hiding || revealed.contains(e.key)) e.key: e.value,
                ...shown,
              },
              s.first!,
              _loopEnd ?? s.last!,
            ),
            hideUnrevealed: ref.read(mushafHideModeProvider).enabled,
            showBefore: _showBefore,
            heard: Map.of(_heardAt),
            corrected: Set.of(_correctedAt),
            inks: settings.inks,
          ),
        );
  }

  /// A recited word's colour from its pronunciation check.
  /// (Only [pass]'s verdict: a loop's earlier repetitions of the word are
  /// not this one.)
  /// (A quick early verdict shows at once only if it is
  /// [AcousticWordResult.isSure]; any other stays green until the ayah's
  /// check confirms it — marked then, and alerting — or withdraws it.
  /// Owner, 2026-12-09: no soft "checking" colour in between.)
  static MushafWordMark _pronunciationMark(AcousticWordResult? a, int pass) =>
      a == null || !a.isMistake || a.pass != pass || !a.isSure
      ? MushafWordMark.correct
      : a.isTajweedOnly
      ? MushafWordMark.tajweed
      : MushafWordMark.tashkeel;

  /// [marks] as the settings show them: with mistakes not shown, no word
  /// marked skipped, wrong or mispronounced (nor the band of a pending
  /// one) — those words stay plain; the rest as they are.
  static Map<WordRef, MushafWordMark> _withSettings(
    Map<WordRef, MushafWordMark> marks,
    HifzSettings settings,
  ) => settings.showMistakes
      ? marks
      : {
          for (final e in marks.entries)
            if (!_mistakeMarks.contains(e.value)) e.key: e.value,
        };

  /// Marks of the moment, not of a word's result: not carried over.
  static const _bandMarks = {
    MushafWordMark.current,
    MushafWordMark.mistake,
    MushafWordMark.checking,
  };

  static const _mistakeMarks = {
    MushafWordMark.mistake,
    MushafWordMark.skipped,
    MushafWordMark.wrong,
    MushafWordMark.tashkeel,
    MushafWordMark.tajweed,
    MushafWordMark.checking,
    MushafWordMark.uncertain,
  };

  /// The pronunciation verdicts a finished recitation's colours were drawn
  /// from — still theirs once the checker clears its own for the next
  /// session (owner, 2026-11-20: Follow along's mistakes turned green as
  /// its next turn began).
  Map<WordRef, AcousticWordResult> _resultsAcoustic = const {};

  /// A finished test's colours: every recited word as it went, no band on
  /// a next word, and the page hidden only as hide mode hides it.
  void _showResults() {
    final judge = _judge;
    if (judge == null) return;
    final corpus = judge.corpus;
    final now = ref.read(acousticVerificationControllerProvider).words;
    final acoustic = now.isEmpty ? _resultsAcoustic : (_resultsAcoustic = now);
    ref
        .read(mushafWordOverlayProvider.notifier)
        .set(
          MushafWordOverlay(
            first: corpus.words[judge.start].ref,
            last: corpus.words[judge.end].ref,
            marks: _withCarried(
              _withSettings({
                ..._earlierMarks(acoustic, ref.read(hifzSettingsProvider)),
                for (final p in judge.revealed)
                  if (!judge.given.contains(p))
                    corpus.words[p].ref: switch (judge.marked[p]) {
                      HifzVerdict.skipped => MushafWordMark.skipped,
                      HifzVerdict.wrong ||
                      HifzVerdict.selfCorrected => MushafWordMark.wrong,
                      _ => _pronunciationMark(
                        acoustic[corpus.words[p].ref],
                        _pass,
                      ),
                    },
              }, ref.read(hifzSettingsProvider)),
              corpus.words[judge.start].ref,
              corpus.words[judge.end].ref,
            ),
            hideUnrevealed: false,
            followHideMode: true,
            heard: Map.of(_heardAt),
            corrected: Set.of(_correctedAt),
            inks: ref.read(hifzSettingsProvider).inks,
          ),
        );
  }

  void _onSession(RecitationSessionState session) {
    final id = session.session?.id;
    final listening = session.phase == RecitationPhase.listening;
    // Every recitation session is a Hifz test.
    if (id != null && id != _sessionId && listening) {
      _sessionId = id;
      _begin();
    }
    if (_listening && !listening && _matcher is QuranStreamMatcher) {
      _judgeAll(_matcher?.flush() ?? const []); // pause/stop
    }
    // (The acoustic tracker flushes once the paused audio's last frames
    // arrive — see [_onFrames].)
    // Session over: back to the normal page.
    if (!session.isActive &&
        (state.active || _locating || state.loop != null)) {
      _clear();
    }
    _listening = listening;
  }

  /// Starts the test: at the chosen range; with hide mode on, at the first
  /// word not yet uncovered on the visible page; with the page visible,
  /// wherever the reciter turns out to start.
  void _begin() {
    // (A turn still waiting from the recitation before: not this one's.)
    _turnLater?.cancel();
    _showHeld();
    _lastBatch = null;
    _setPass(0);
    _finishedPasses.clear();
    _loopEnd = null;
    _loopDone.clear();
    _checkingPass = false;
    _startWindow = null;
    _alerted.clear();
    _heardAt.clear();
    _correctedAt.clear();
    // Follow along's next turn: the colours so far stay (not the bands of
    // a next word or a pending mistake); any other recitation starts clean.
    final shown = ref.read(mushafWordOverlayProvider);
    // (Its own range's: the colours kept from other recitations are drawn
    // anyway.)
    _carried = _keepMarks && shown != null
        ? {
            for (final e in shown.marks.entries)
              if (!_bandMarks.contains(e.value) &&
                  compareWordRefs(e.key, shown.first) >= 0 &&
                  compareWordRefs(e.key, shown.last) <= 0)
                e.key: e.value,
          }
        : const {};
    _resultsAcoustic = const {};
    // A new recitation: the last one's colours go.
    if (_results) {
      _results = false;
      _judge = null;
      ref.read(mushafWordOverlayProvider.notifier).set(null);
    }
    final corpus = _corpus;
    if (corpus == null) return;
    _turnedFor = null;
    _seenPages = _visiblePages();
    _relocating = false;
    _hiddenAgain = null;
    _keptShown = null;
    _leftPending.clear();
    final chosen = state.range;
    if (chosen != null) {
      final start = corpus.verseStartPosition(chosen.from);
      final end = corpus.verseEndPosition(chosen.to);
      if (start != null && end != null && end >= start) {
        final loop = state.loop;
        if (loop?.byAyah ?? false) {
          _loopEnd = corpus.words[end].ref;
          _startJudge(start, corpus.verseEndPosition(chosen.from)!);
        } else {
          // A "Test me" question: its words shown so far given; asked once.
          _startJudge(
            start,
            end,
            preRevealed: _prompt > 0 ? _promptGiven(start, end) : 0,
          );
          _prompt = 0;
          _promptShownOn = null;
        }
        if (loop != null) {
          state = _withLoop(state, 1, chosen.from);
        }
        _showWord(corpus.words[start].ref);
      }
      return;
    }
    final pages = _visiblePages();
    final ranges = ref.read(mushafPageWordRangesProvider);
    final firstRange = pages == null ? null : ranges[pages.$1];
    if (firstRange == null) return;
    final pageStart = corpus.positionOf(firstRange.first);
    if (pageStart == null) return;
    final hideMode = ref.read(mushafHideModeProvider);
    // A word chosen on the page (tapped, or where the last recitation
    // stopped), mid-ayah too (owner, 2026-11-14): with the ayahs hidden,
    // started from on trust, the words before it staying hidden; else
    // the cursor's word as the reciter is looked for — begun before it
    // (or anywhere on the page), followed from there.
    final chosenStart = ref.read(recitationStartProvider);
    final startAt = chosenStart == null
        ? null
        : corpus.positionOf(chosenStart.word);
    final startPage = chosenStart == null ? null : ranges[chosenStart.page];
    final startPageFirst = startPage == null
        ? null
        : corpus.positionOf(startPage.first);
    int? locateFrom;
    if (startAt != null &&
        startPageFirst != null &&
        (chosenStart!.page == pages!.$1 || chosenStart.page == pages.$2)) {
      if (hideMode.enabled) {
        // The words before it already shown (the ayahs hidden after it was
        // chosen leave them shown — owner, 2026-11-15): kept shown, the
        // test from it. Else hidden with it, as before.
        final at = startAt - startPageFirst;
        final beforeShown =
            hideMode.startOf(chosenStart.page) == 0 &&
            hideMode.revealedOn(chosenStart.page) >= at;
        if (beforeShown) {
          _startJudge(
            pageStart,
            corpus.length - 1,
            preRevealed: startAt - pageStart,
          );
        } else {
          ref
              .read(mushafHideModeProvider.notifier)
              .showFrom(chosenStart.page, start: at, count: 0);
          _startJudge(startAt, corpus.length - 1);
        }
        // Begun before it (or further down): looked for on the whole page,
        // the test then from there (see _startWindow).
        final lastRange = ranges[pages.$2] ?? firstRange;
        final pageEnd = corpus.positionOf(lastRange.last);
        if (pageEnd != null) {
          _startWindow = (
            pageStart: pageStart,
            pageEnd: pageEnd,
            uncovered: beforeShown ? startAt - pageStart : 0,
            earlier: true,
          );
          _matcher = _newMatcher()
            ..start(anchor: startAt)
            ..setFocus(pageStart, pageEnd, only: true);
        }
        return;
      }
      locateFrom = startAt;
    }
    if (hideMode.enabled) {
      var already = hideMode.revealedOn(pages!.$1);
      if (pages.$2 != pages.$1 && hideMode.fullyRevealed(pages.$1)) {
        already += hideMode.revealedOn(pages.$2);
      }
      _startJudge(pageStart, _corpus!.length - 1, preRevealed: already);
      // The reciter may begin further down instead: see _startWindow.
      final lastRange = ranges[pages.$2] ?? firstRange;
      final pageEnd = corpus.positionOf(lastRange.last);
      if (pageEnd != null) {
        _startWindow = (
          pageStart: pageStart,
          pageEnd: pageEnd,
          uncovered: already,
          earlier: false,
        );
        // Where on the page is looked for, not taken on trust: the first
        // hidden word could otherwise be "heard" in anything said before
        // the recitation, and a reciter further down found only word by
        // word (owner, 2026-11-02). (The on-device tracker.)
        if (_acousticPosition) {
          _matcher = _newMatcher()
            ..start(anchor: _judge!.expected)
            ..setFocus(_judge!.expected, pageEnd, only: true);
        }
      }
      return;
    }
    // The page is visible: locate the reciter on it — the page(s) on
    // screen only, never the page before or after (owner, 2026-11-02: the
    // basmala before page 600 was fitted as the last words of page 599 and
    // held the reciter for 8 s).
    final lastRange = ranges[pages!.$2] ?? firstRange;
    final anchor = locateFrom ?? pageStart;
    _matcher = _newMatcher()
      ..start(anchor: anchor)
      ..setFocus(
        pageStart,
        corpus.positionOf(lastRange.last) ?? pageStart,
        only: true,
      );
    _judge = null;
    _locating = true;
    state = HifzState(range: state.range, running: true);
    _showLocatingCursor(
      pageStart,
      corpus.positionOf(lastRange.last),
      at: anchor,
    );
  }

  /// Still finding the reciter on the page shown (it is visible): the
  /// cursor on its first word all the same — where a recitation of it
  /// begins — until they are found, wherever on it (owner, 2026-11-09).
  /// ([at]: the cursor's word, a word chosen on the page — else [from].)
  void _showLocatingCursor(int from, int? to, {int? at}) {
    final corpus = _corpus;
    if (corpus == null || to == null || _judge != null || !_locating) return;
    final first = corpus.words[from].ref;
    final cursor = corpus.words[at ?? from].ref;
    final settings = ref.read(hifzSettingsProvider);
    ref
        .read(mushafWordOverlayProvider.notifier)
        .set(
          MushafWordOverlay(
            first: first,
            last: corpus.words[to].ref,
            marks: {
              if (settings.highlightCurrent) cursor: MushafWordMark.current,
            },
            hideUnrevealed: false,
            inks: settings.inks,
          ),
        );
  }

  void _startJudge(int start, int end, {int preRevealed = 0}) {
    final judge = HifzJudge(
      _corpus!,
      start: start,
      end: end,
      config: HifzConfig(strict: ref.read(hifzSettingsProvider).strict),
    )..preReveal(preRevealed);
    _judge = judge;
    _locating = false;
    _matcher = _newMatcher()..start(anchor: judge.expected, trustAnchor: true);
    _publish(const [], running: true);
  }

  /// A new matcher, found again (when lost) only on the page on screen —
  /// both pages of a spread (a browser's, a tablet's) — never a like ayah
  /// on the page before or after (owner, 2026-11-07: a word said as one on
  /// the previous page took the test there). Its callers may narrow it.
  RecitationPositionMatcher _newMatcher() {
    final matcher = _acousticPosition
        ? LocalQuranPositionTracker(
            _corpus!,
            () => _phonemes,
            log: kReleaseMode ? null : (l) => debugPrint('Hifz (acoustic): $l'),
          )
        : QuranStreamMatcher(
            _corpus!,
            log: kReleaseMode ? null : (l) => debugPrint('Hifz: $l'),
          );
    final shown = _shownRange();
    if (shown != null) matcher.setFocus(shown.$1, shown.$2, only: true);
    return matcher;
  }

  /// The corpus positions of the page(s) on screen, first to last word.
  (int, int)? _shownRange() {
    final pages = _visiblePages();
    final corpus = _corpus;
    if (pages == null || corpus == null) return null;
    final ranges = ref.read(mushafPageWordRangesProvider);
    final first = ranges[pages.$1], last = ranges[pages.$2] ?? first;
    if (first == null || last == null) return null;
    final from = corpus.positionOf(first.first);
    final to = corpus.positionOf(last.last);
    return from == null || to == null ? null : (from, to);
  }

  static const WordRef _noWord = (ayahId: 0, wordIndex: 0);

  /// The pages last seen on screen during this test.
  (int, int)? _seenPages;

  /// With the page visible, the reciter must be found again before the
  /// test continues (after turning pages by hand).
  bool _relocating = false;

  /// A page recited to its end and turned back to, hidden again to be
  /// recited once more: its words' verdicts from before. Recited again from
  /// further down than its first word, the words above get theirs back and
  /// the test goes on from there (as a test started mid-page does).
  ({int from, int to, Map<int, HifzVerdict> marked})? _hiddenAgain;

  /// With the page visible, a page turned back to keeps showing its colours
  /// from before while it's recited again — each word's new one replacing
  /// it as it's recited (owner, 2026-11-10: they had all gone at once, as
  /// if lost). Not in hide mode: there the page is hidden again, to be
  /// recited from memory.
  ({Set<int> revealed, Map<int, HifzVerdict> marked})? _keptShown;

  /// A page kept shown ([_keptShown]) given back to [judge]: its words not
  /// recited again revealed, with their verdicts, as before it was turned
  /// back to — when the page is left again, or the recitation ends.
  void _restoreKept(HifzJudge judge) {
    final kept = _keptShown;
    _keptShown = null;
    if (kept == null) return;
    for (final q in kept.revealed) {
      if (judge.revealed.contains(q)) continue;
      judge.revealed.add(q);
      if (kept.marked[q] case final v?) judge.marked[q] = v;
    }
  }

  /// Mistakes awaiting their correction left behind by a page turned, by
  /// the word (position) they are on — marked again when the test comes
  /// back to it.
  final _leftPending = <int, HifzVerdict>{};

  /// When the visible pages change and the expected word is not on them —
  /// the reciter turned the page themselves, rather than the test following
  /// them — the test moves to the new pages: with hide mode on, to their
  /// first hidden word; with the page visible, to wherever the reciter is
  /// found next.
  void _onPagesChanged() {
    final judge = _judge;
    final pages = _visiblePages();
    if (pages == null) return;
    if (judge == null && _locating) {
      // Still finding the reciter: look on the new pages.
      final ranges = ref.read(mushafPageWordRangesProvider);
      final corpus = _corpus;
      final from = corpus?.positionOf(ranges[pages.$1]?.first ?? _noWord);
      final to = corpus?.positionOf(ranges[pages.$2]?.last ?? _noWord);
      if (from != null && to != null) {
        _matcher?.setFocus(from, to, only: true);
        _showLocatingCursor(from, to);
      }
      return;
    }
    if (judge == null || !state.running) return;
    if (pages == _seenPages) return;
    final ranges = ref.read(mushafPageWordRangesProvider);
    final first = ranges[pages.$1], last = ranges[pages.$2];
    if (first == null || last == null) return; // wait for the pages to load
    final before = _seenPages;
    _seenPages = pages;
    final corpus = judge.corpus;
    final from = corpus.positionOf(first.first);
    final to = corpus.positionOf(last.last);
    if (from == null || to == null) return;
    // Lost and found again only on the pages on screen.
    _matcher?.setFocus(from, to, only: true);
    // Still on these pages — or just past their end, the page not yet
    // turned on. Not when turned back to by hand, though: the word after
    // the page then is where the reciter left it (Al-Baqarah's first, once
    // Al-Fatiha was done), and going back to the page is to recite it again
    // (owner, 2026-11-09).
    final turnedBack = before != null && pages.$2 < before.$1;
    if (judge.current >= from &&
        (judge.current <= to || (judge.current == to + 1 && !turnedBack))) {
      return;
    }
    // The same pages laid out anew — a two-page spread narrowed to one
    // (Mushaf mode to Ayah mode mid-recitation): not a page turned by the
    // reciter. Their page is shown again; the test stays where it is.
    if (before != null &&
        pages.$1 <= before.$2 &&
        pages.$2 >= before.$1 &&
        !judge.completed) {
      _showWord(corpus.words[judge.current].ref);
      return;
    }
    _turnedFor = null;
    // Turned back to a page recited to its end, the test past it: it may
    // be recited again — expected from its first word (owner, 2026-11-09;
    // otherwise the test would pass over them, recited, back to where it
    // was) — its words kept shown, with their colours, mistakes too, the
    // ayahs hidden or not (owner, 2026-11-14: once hidden again, all the
    // highlights gone), each replaced as it is recited again. A page left
    // before its end (turned on by hand mid-page) keeps its words and
    // colours: the test goes on from its first word not yet recited.
    // A page kept shown left again: its words back in the test as they
    // were (not lost to the next turn — owner, 2026-11-14, the second turn
    // back found the page hidden, its colours gone).
    _restoreKept(judge);
    _hiddenAgain = null;
    if (turnedBack &&
        judge.current > to &&
        judge.revealed.containsAll([for (var q = from; q <= to; q++) q])) {
      _hiddenAgain = (
        from: from,
        to: to,
        marked: {for (var q = from; q <= to; q++) q: ?judge.marked[q]},
      );
      judge.hideRange(from, to);
    }
    final hideOn = ref.read(mushafHideModeProvider).enabled;
    final again = _hiddenAgain;
    if (again != null) {
      _keptShown = (
        revealed: {for (var q = again.from; q <= again.to; q++) q},
        marked: again.marked,
      );
    }
    // A mistake awaiting its correction, left by a page turned (on or
    // back): still marked when the test comes back to its word (owner,
    // 2026-11-14: mistakes lost going back a page).
    if (judge.pending case final v?) _leftPending[judge.expected] = v;
    void keepWaiting() {
      if (_leftPending.remove(judge.expected) case final v?) {
        judge.pending = v;
      }
    }

    // (A page kept shown — turned back to — is as with the ayahs shown:
    // the reciter looked for on it.)
    if (hideOn && again == null) {
      judge.jumpTo(from);
      keepWaiting();
      _matcher = _newMatcher()
        ..start(anchor: judge.expected, trustAnchor: true);
      _publish(const []);
    } else {
      // The cursor on the page's next word to recite at once (its first,
      // or after what was recited on it already), until the reciter is
      // found on it — wherever on it (owner, 2026-11-09).
      judge.jumpTo(from);
      keepWaiting();
      _publish(const []);
      _relocating = true;
      _matcher = _newMatcher()
        ..start(anchor: from)
        ..setFocus(from, to, only: true);
    }
  }

  /// First and last visible page (the same page outside a spread).
  (int, int)? _visiblePages() {
    final location = ref.read(mushafRecitationTargetProvider)?.location;
    if (location is! QuranLocationPage) return null;
    final spread = ref.read(fullBleedContentProvider);
    final first = firstVisiblePage(location.pageNumber, spread: spread);
    return (first, spread ? first + 1 : first);
  }

  void _onRecognition(LiveRecognitionEvent event) {
    final matcher = _matcher;
    if (matcher is! QuranStreamMatcher || !state.running) return;
    _judgeAll(switch (event) {
      LivePartialTranscript(:final text) => matcher.onPartial(text),
      LiveFinalTranscript(:final text) => matcher.onFinal(text),
      _ => const <QuranMatchEvent>[],
    });
  }

  /// New acoustic frames: the tracker places the words they hold.
  void _onFrames(TimedAcousticFrames chunk) {
    final tracker = _matcher;
    if (tracker is! LocalQuranPositionTracker || !state.running) return;
    final placedBefore = tracker.lastPlacedFrame;
    final out = [
      ...tracker.onFrames(chunk),
      // The audio paused: what was held back is final now.
      if (chunk.last) ...tracker.flush(),
    ];
    if (out.any((e) => e is MatchRelocated) && _judge == null) {
      _inference?.recordLocated();
    }
    // (Placed in this pass, even if a loop starts the next one now.)
    final pass = _pass;
    _judgeAll(out);
    if (tracker.placements.isNotEmpty || chunk.last) {
      _inference?.recordPlacements(
        [...tracker.placements],
        paused: chunk.last,
        pass: pass,
      );
      tracker.placements.clear();
    }
    final placed = tracker.lastPlacedFrame;
    if (placed != null && placed != placedBefore) {
      _inference?.recordFollow(placed - 1);
    }
  }

  /// Hide mode, until the reciter is settled: the page's first word, its
  /// last, and how many of its words were uncovered before the test. A
  /// reciter may begin further down than the first hidden word (a surah
  /// starting mid-page: Al-Hadid after Al-Waqi'a's last ayahs); the tracker
  /// finds them there, and the test starts again at that word — the words
  /// before it left hidden, as they were (owner, 2026-11-03). (Words
  /// uncovered by hand before the test: those up to it given — shown, never
  /// graded — so what is shown stays one run.) Settled once a few words in
  /// a row are accepted.
  ///
  /// [earlier]: from a word chosen on the page, the reciter may begin
  /// before it too (anywhere on the page) — the test then starts there,
  /// the words before that left hidden (owner, 2026-11-14).
  ({int pageStart, int pageEnd, int uncovered, bool earlier})? _startWindow;

  /// A browser's two-page spread: both pages in view, the reciter may go on
  /// to the other one without turning a page. Found there (relocated), the
  /// test moves there as a page turn moves it on a phone — the words before
  /// left hidden, nothing between judged (owner, 2026-11-03).
  void _followAcrossSpread(HifzJudge judge, List<QuranMatchEvent> out) {
    if (!kIsWeb || !out.any((e) => e is MatchRelocated)) return;
    final pages = _visiblePages();
    final expected = judge.expectedRef;
    if (pages == null || pages.$1 == pages.$2 || expected == null) return;
    final heard = out.whereType<WordHeard>().where((h) => h.ref != null);
    if (heard.isEmpty) return;
    final ranges = ref.read(mushafPageWordRangesProvider);
    final at = heard.first.ref!;
    int? onPage(WordRef word) {
      for (final page in [pages.$1, pages.$2]) {
        final range = ranges[page];
        if (range != null &&
            compareWordRefs(word, range.first) >= 0 &&
            compareWordRefs(word, range.last) <= 0) {
          return page;
        }
      }
      return null;
    }

    final from = onPage(expected), to = onPage(at);
    if (from == null || to == null || from == to) return;
    final position = judge.corpus.positionOf(at);
    // Back on the earlier page is going over it again (a review).
    if (position == null || position <= judge.expected) return;
    judge.jumpTo(position);
  }

  /// Words accepted in a row: past this the reciter is settled.
  static const _settledWords = 3;

  void _judgeAll(List<QuranMatchEvent> out) {
    if (_judge == null && _locating) {
      // The first located word starts the test.
      final located = out.whereType<WordHeard>().where((h) => h.ref != null);
      final first = located.isEmpty ? null : located.first.ref;
      final corpus = _corpus;
      final start = first == null ? null : corpus?.positionOf(first);
      if (start == null) return;
      _judge = HifzJudge(
        corpus!,
        start: start,
        end: corpus.length - 1,
        config: HifzConfig(strict: ref.read(hifzSettingsProvider).strict),
      );
      _locating = false;
    }
    final judge = _judge;
    if (judge == null) return;
    final window = _startWindow;
    if (window != null) {
      final heard = out.whereType<WordHeard>().where((h) => h.ref != null);
      final at = heard.isEmpty
          ? null
          : judge.corpus.positionOf(heard.first.ref!);
      if (at != null &&
          at <= window.pageEnd &&
          // (From a word chosen: only before it, and only once heard for
          // sure — a word alone can be one before it of the same sound.)
          (window.earlier
              ? at < judge.expected &&
                    at >= window.pageStart &&
                    !heard.first.provisional &&
                    heard.length >= 3
              : at > judge.expected)) {
        // (The words before it shown: left shown.)
        if (at < judge.expected && window.uncovered == 0) {
          // Begun before the word chosen: hidden from there on instead.
          final pages = _visiblePages();
          final ranges = ref.read(mushafPageWordRangesProvider);
          for (final page in [?pages?.$1, ?pages?.$2]) {
            final range = ranges[page];
            final first = range == null
                ? null
                : judge.corpus.positionOf(range.first);
            final last = range == null
                ? null
                : judge.corpus.positionOf(range.last);
            if (first != null && last != null && at >= first && at <= last) {
              ref
                  .read(mushafHideModeProvider.notifier)
                  .showFrom(page, start: at - first, count: 0);
              break;
            }
          }
        }
        // Further down the page than expected: the test starts again
        // there, clean — the shaky first seconds' marks dropped, the words
        // before left hidden (see _startWindow).
        final fresh = window.uncovered == 0
            ? HifzJudge(
                judge.corpus,
                start: at,
                end: judge.end,
                config: judge.config,
              )
            // Begun before the word chosen, those before it shown: from
            // there, the words before it shown still.
            : window.earlier && at < judge.expected
            ? (HifzJudge(
                judge.corpus,
                start: window.pageStart,
                end: judge.end,
                config: judge.config,
              )..preReveal(at - window.pageStart))
            : window.uncovered == 0
            ? HifzJudge(
                judge.corpus,
                start: at,
                end: judge.end,
                config: judge.config,
              )
            : (HifzJudge(
                judge.corpus,
                start: window.pageStart,
                end: judge.end,
                config: judge.config,
              )..preReveal(math.max(window.uncovered, at - window.pageStart)));
        _judge = fresh;
        _judgeAll(out);
        return;
      }
    }
    final again = _hiddenAgain;
    if (again != null) {
      final heard = out.whereType<WordHeard>().where((h) => h.ref != null);
      final at = heard.isEmpty
          ? null
          : judge.corpus.positionOf(heard.first.ref!);
      if (at != null) {
        _hiddenAgain = null;
        if (at > judge.expected && at <= again.to) {
          // Begun further down: the words above as they were.
          for (var q = again.from; q < at; q++) {
            judge.revealed.add(q);
            if (again.marked[q] case final v?) judge.marked[q] = v;
          }
          judge.jumpTo(at);
        }
      }
    }
    if (_relocating) {
      final located = out.whereType<WordHeard>().where((h) => h.ref != null);
      final at = located.isEmpty
          ? null
          : judge.corpus.positionOf(located.first.ref!);
      if (at == null) return;
      judge.jumpTo(at);
      _relocating = false;
    }
    _followAcrossSpread(judge, out);
    final reviewBefore = judge.reviewing;
    final events = [
      for (final heard in out.whereType<WordHeard>()) ...judge.onHeard(heard),
    ];
    if (_startWindow != null &&
        (judge.counts[HifzVerdict.correct] ?? 0) >= _settledWords) {
      _startWindow = null;
    }
    if (events.isEmpty && state.active && judge.reviewing == reviewBefore) {
      return;
    }
    final mistakes = [
      for (final e in events)
        if ((e.verdict == HifzVerdict.wrong ||
                e.verdict == HifzVerdict.skipped) &&
            e.ref != null)
          e.ref!,
    ];
    if (mistakes.isNotEmpty) _alert(mistakes);
    _publish(events, running: true, paced: _acousticPosition);
    if (!_loopOn()) {
      _followPage();
      _endFinishedRange();
    }
  }

  /// A fixed range — a lesson, a "Test me" question — recited to its end
  /// (not Follow along's turns, which end their own way), or a loop's last
  /// pass done ([loopDone]): the recitation ends, as Stop would, once its
  /// last ayah's pronunciation check is in ([settleAcousticCheck]) — its
  /// results shown, and "Mistakes found" for the last pass's. It was left
  /// listening, nothing more to hear (owner, 2026-11-01; loops 2026-11-08).
  void _endFinishedRange({bool loopDone = false}) {
    final judge = _judge;
    if (judge == null ||
        !judge.completed ||
        state.range == null ||
        (state.loop != null && !loopDone) ||
        _endingRange) {
      return;
    }
    _endingRange = true;
    final lastAyah = state.last?.ayahId;
    unawaited(() async {
      try {
        if (lastAyah != null) {
          await settleAcousticCheck(ref, lastAyah: lastAyah, pass: _pass);
        }
        // The recited words still appearing one after another shown first
        // (ending shows the rest at once).
        for (var i = 0; i < 100 && ref.mounted && _held.isNotEmpty; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
        if (!ref.mounted || _judge != judge) return;
        if (ref.read(recitationSessionControllerProvider).isActive) {
          await ref.read(recitationSessionControllerProvider.notifier).stop();
        }
      } finally {
        _endingRange = false;
      }
    }());
  }

  var _endingRange = false;

  /// Words a mistake alert was given for (once each per recitation — with
  /// a loop, per repetition).
  final _alerted = <(int, WordRef)>{};

  /// Signals a mistake on [words] — vibration or a beep, as set — once
  /// per word.
  void _alert(Iterable<WordRef> words, {int? pass, bool tajweed = false}) {
    final p = pass ?? _pass;
    if (!state.running) return;
    final fresh = [
      for (final w in words)
        if (_alerted.add((p, w))) w,
    ];
    if (fresh.isEmpty) return;
    final settings = ref.read(hifzSettingsProvider);
    // Its hint above the word (owner, 2026-11-16).
    if (settings.mistakeHints) {
      ref.read(mistakeHintProvider.notifier).report(fresh);
    }
    final alert = tajweed ? settings.tajweedAlert : settings.alert;
    if (alert.vibrates) ref.read(hifzHapticsProvider)();
    if (alert.beeps) ref.read(hifzBeepProvider)();
  }

  /// What was heard in place of each word marked wrong, and the words
  /// corrected after a mistake — shown in a word's detail sheet.
  final _heardAt = <WordRef, String>{};
  final _correctedAt = <WordRef>{};

  /// Recited words held back from the page, in order. The streaming model
  /// hears about 1.3 s at a time, so the tracker places two or three words
  /// at once; they are shown one after another over the time until the
  /// next batch, as they were said.
  final _held = <WordRef>[];
  Timer? _pacer;
  DateTime? _lastBatch;

  /// Holds [words] (just revealed by recitation) to show one by one.
  void _pace(List<WordRef> words) {
    final now = DateTime.now();
    final last = _lastBatch;
    _lastBatch = now;
    if (words.isEmpty) return;
    // The time the batch's words took to say: since the last batch.
    final span = last == null
        ? const Duration(milliseconds: 1000)
        : now.difference(last);
    final ms = span.inMilliseconds.clamp(300, 1600);
    final showNow = _held.isEmpty;
    _held.addAll(words);
    if (showNow) _held.removeAt(0);
    _pacer?.cancel();
    if (_held.isEmpty) return;
    final step = Duration(
      milliseconds: (ms / (_held.length + (showNow ? 1 : 0))).round().clamp(
        60,
        600,
      ),
    );
    _pacer = Timer.periodic(step, (timer) {
      if (!ref.mounted) return timer.cancel();
      if (_held.isNotEmpty) _held.removeAt(0);
      if (_held.isEmpty) {
        timer.cancel();
        _pacer = null;
        _followPage();
      }
      _updateOverlay();
    });
  }

  /// Shows every held word at once.
  void _showHeld() {
    _pacer?.cancel();
    _pacer = null;
    _held.clear();
  }

  void _publish(List<HifzEvent> events, {bool? running, bool paced = false}) {
    final shownBefore = state.revealed;
    for (final e in events) {
      final ref = e.ref;
      if (ref == null) continue;
      if (e.verdict == HifzVerdict.wrong && e.heard != null) {
        _heardAt[ref] = e.heard!;
      } else if (e.verdict == HifzVerdict.selfCorrected) {
        _correctedAt.add(ref);
      }
    }
    final judge = _judge!;
    _trackVisibility(judge);
    final corpus = judge.corpus;
    final recent = [...state.recent, ...events];
    state = HifzState(
      range: state.range,
      running: (running ?? state.running) && !judge.completed,
      first: corpus.words[judge.start].ref,
      last: corpus.words[judge.end].ref,
      revealed: {
        for (final p in judge.revealed) corpus.words[p].ref,
        // (A page turned back to: its colours from before, until recited.)
        for (final p in _keptShown?.revealed ?? const <int>{})
          corpus.words[p].ref,
      },
      marked: {
        for (final MapEntry(key: p, value: v)
            in _keptShown?.marked.entries ??
                const <MapEntry<int, HifzVerdict>>[])
          if (!judge.revealed.contains(p)) corpus.words[p].ref: v,
        for (final e in judge.marked.entries) corpus.words[e.key].ref: e.value,
      },
      expected: judge.expectedRef,
      reviewing: judge.reviewing == null
          ? null
          : corpus.words[judge.reviewing!].ref,
      pending: judge.pending,
      counts: Map.of(judge.counts),
      recent: recent.length > 5 ? recent.sublist(recent.length - 5) : recent,
      completed: judge.completed,
      loop: state.loop,
      repetition: state.repetition,
      loopAyah: state.loopAyah,
      ayahRepetition: state.ayahRepetition,
      loopReview: state.loopReview,
    );
    // Recited words appear one after another; a mistake awaiting
    // correction, a review, or words revealed by hand show at once.
    if (paced && judge.pending == null && judge.reviewing == null) {
      _pace([
        for (final p in judge.revealed.toList()..sort())
          if (!shownBefore.contains(corpus.words[p].ref)) corpus.words[p].ref,
      ]);
    } else {
      _showHeld();
    }
    _updateOverlay();
  }

  /// [s] at repetition [repetition] of the loop ([ayah] for ayah by ayah,
  /// [ayahRepetition] its time within a whole-range pass); not in review.
  static HifzState _withLoop(
    HifzState s,
    int repetition,
    VerseRef ayah, {
    int ayahRepetition = 1,
  }) => HifzState(
    range: s.range,
    running: s.running,
    first: s.first,
    last: s.last,
    revealed: s.revealed,
    marked: s.marked,
    expected: s.expected,
    reviewing: s.reviewing,
    pending: s.pending,
    counts: s.counts,
    recent: s.recent,
    completed: s.completed,
    loop: s.loop,
    repetition: repetition,
    loopAyah: (s.loop?.byAyah ?? false) ? ayah : null,
    ayahRepetition: ayahRepetition,
  );

  /// Looping ayah by ayah: the loop's last word (the overlay keeps the
  /// ayahs after the current one hidden up to it).
  WordRef? _loopEnd;

  /// Looping ayah by ayah: the words of the ayahs done (shown in hide mode).
  final _loopDone = <WordRef>{};

  /// After each judged batch: a loop whose range (or ayah) has just been
  /// recited starts it again, or moves on to the next ayah — a strict
  /// loop first checks the pass for mistakes. Returns whether a loop is
  /// running (it then turns the page itself).
  bool _loopOn() {
    final loop = state.loop, range = state.range, judge = _judge;
    final corpus = _corpus;
    if (loop == null || range == null || judge == null || corpus == null) {
      return false;
    }
    if (!judge.completed) {
      _followPage();
      return true;
    }
    if (state.loopReview || _checkingPass) return true;
    // The reciter's own loop: only each ayah's (or the range's) last time
    // is checked (owner, 2026-11-08: not every pass, strict or not).
    if (_ownLoop ? _endsAfter(loop) : loop.strict) {
      _checkingPass = true;
      unawaited(_checkPass(judge));
      return true;
    }
    _nextPass(judge);
    return true;
  }

  /// The pass under way is the last time of its ayah — ayah by ayah (a
  /// whole range's, in its last pass) — or of the whole range: checked
  /// before the loop moves on (owner, 2026-11-08).
  bool _endsAfter(HifzLoop loop) => switch (loop.mode) {
    HifzLoopMode.range when loop.byAyah =>
      state.ayahRepetition >= loop.perAyah && state.repetition >= loop.count,
    _ => state.repetition >= loop.count,
  };

  /// A strict loop's pass being checked for mistakes (the microphone
  /// paused meanwhile).
  var _checkingPass = false;

  /// A strict loop's finished pass: its mistakes — words wrong or skipped,
  /// and the pronunciation check of its last ayah, waited for — hold the
  /// loop in review; without, it goes on.
  Future<void> _checkPass(HifzJudge judge) async {
    final corpus = judge.corpus;
    final pass = _pass;
    final ayahs = {
      for (var p = judge.start; p <= judge.end; p++) corpus.words[p].ref.ayahId,
    };
    final words = judge.marked.values.any(
      (v) =>
          v == HifzVerdict.wrong ||
          v == HifzVerdict.skipped ||
          v == HifzVerdict.selfCorrected,
    );
    final pronunciation = await settleAcousticCheck(
      ref,
      lastAyah: corpus.words[judge.end].ref.ayahId,
      pass: pass,
    );
    if (!ref.mounted || !identical(_judge, judge) || !_checkingPass) return;
    _checkingPass = false;
    // (Tracking only: nothing held on, the loop goes on.)
    final mistake =
        !ref.read(recitationTrackingOnlyProvider) &&
        (words ||
            hasPronunciationMistake(pronunciation, ayahIds: ayahs, pass: pass));
    if (mistake) {
      state = _withLoop(
        state,
        state.repetition,
        state.loopAyah ?? state.range!.from,
        ayahRepetition: state.ayahRepetition,
      ).copyWith(loopReview: true);
      return;
    }
    _nextPass(judge);
    _resume();
  }

  void _resume() {
    final session = ref.read(recitationSessionControllerProvider);
    if (session.phase == RecitationPhase.paused) {
      ref.read(recitationSessionControllerProvider.notifier).resume();
    }
  }

  /// A strict loop in review: the pass once more (not counted).
  void loopTryAgain() {
    final judge = _judge;
    if (!state.loopReview || judge == null) return;
    _again(judge, judge.start, judge.end);
    state = _withLoop(
      state,
      state.repetition,
      state.loopAyah ?? state.range!.from,
      ayahRepetition: state.ayahRepetition,
    );
    _showWord(judge.corpus.words[judge.start].ref);
    _resume();
  }

  /// A strict loop in review: on, as if the pass had no mistakes.
  void loopSkip() {
    final judge = _judge;
    if (!state.loopReview || judge == null) return;
    state = state.copyWith(loopReview: false);
    _nextPass(judge);
    _resume();
  }

  /// The loop's next pass after [judge]'s: the same range or ayah again,
  /// the next ayah, or — a whole range recited ayah by ayah — the range
  /// from its start again. Nothing when the loop is done.
  void _nextPass(HifzJudge judge) {
    final loop = state.loop, range = state.range;
    final corpus = judge.corpus;
    if (loop == null || range == null) return;
    var repetition = state.repetition;
    var ayah = state.loopAyah ?? range.from;
    var ayahRepetition = state.ayahRepetition;
    final last = corpus.verseEndPosition(range.to);
    final afterAyah = corpus.verseEndPosition(ayah)! + 1;
    var restart = false;
    if (loop.mode == HifzLoopMode.range && loop.byAyah) {
      // A pass of the whole range, each ayah perAyah times.
      if (++ayahRepetition > loop.perAyah) {
        ayahRepetition = 1;
        if (last == null || afterAyah > last) {
          if (++repetition > loop.count) {
            if (_ownLoop) _endFinishedRange(loopDone: true); // the loop is done
            return;
          }
          ayah = range.from;
          restart = true;
        } else {
          ayah = corpus.words[afterAyah].verse;
        }
      }
    } else if (++repetition > loop.count) {
      if (loop.mode == HifzLoopMode.range || last == null || afterAyah > last) {
        if (_ownLoop) _endFinishedRange(loopDone: true); // the loop is done
        return;
      }
      ayah = corpus.words[afterAyah].verse;
      repetition = 1;
    }
    final start = loop.byAyah
        ? corpus.verseStartPosition(ayah)
        : corpus.verseStartPosition(range.from);
    final end = loop.byAyah
        ? corpus.verseEndPosition(ayah)
        : corpus.verseEndPosition(range.to);
    if (start == null || end == null) return;
    if (restart) {
      // The whole range again: every ayah hidden again.
      _loopDone.clear();
    } else if (loop.byAyah && ayah != state.loopAyah) {
      // On to the next ayah: the ones done stay shown.
      for (var p = judge.start; p <= judge.end; p++) {
        _loopDone.add(corpus.words[p].ref);
      }
    }
    _again(judge, start, end);
    state = _withLoop(state, repetition, ayah, ayahRepetition: ayahRepetition);
    // Going back to the start is this position's page turn.
    if (_showWord(corpus.words[start].ref)) _turnedFor = start;
  }

  /// Tests [start]..[end] afresh, the next pass: the reciter, who may
  /// already be a word or two into it, is followed from the end of the last
  /// pass's final word.
  void _again(HifzJudge finished, int start, int end) {
    _record(finished);
    final corpus = finished.corpus;
    _judge = HifzJudge(
      corpus,
      start: start,
      end: end,
      config: HifzConfig(strict: ref.read(hifzSettingsProvider).strict),
    );
    _finishedPasses.add((finished, _pass));
    _setPass(_pass + 1);
    _heardAt.clear();
    _correctedAt.clear();
    _turnedFor = null;
    final matcher = _matcher;
    if (matcher is LocalQuranPositionTracker) {
      // Its placements past the finished pass's last word are the new
      // pass's words, placed as whatever follows the range: dropped, and
      // their frames followed again.
      final lastRef = corpus.words[finished.end].ref;
      final at = matcher.placements.lastIndexWhere((w) => w.ref == lastRef);
      final from = at < 0 ? null : matcher.placements[at].end + 1;
      if (at >= 0) {
        matcher.placements.removeRange(at + 1, matcher.placements.length);
      }
      matcher.start(anchor: start, trustAnchor: true, from: from);
    } else {
      matcher?.start(anchor: start, trustAnchor: true);
    }
    _publish(const [], running: true);
  }

  /// The test whose results were last recorded (each test once).
  HifzJudge? _recorded;

  /// The words recited while the page was visible (hide mode off as they
  /// were recited): their ayahs were read, not recited from memory, so
  /// they never count as memorized — whatever hide mode is when the
  /// recitation stops (owner, 2026-11-10: five pages read with the page
  /// visible counted as memorized, hide mode turned on before stopping).
  final _recitedVisible = <int>{};

  /// The words seen recited so far ([_trackVisibility]), and their test.
  final _seenRevealed = <int>{};
  HifzJudge? _seenFor;

  /// Notes, for each word newly recited, whether it was hidden then.
  void _trackVisibility(HifzJudge judge) {
    if (!identical(_seenFor, judge)) {
      _seenFor = judge;
      _seenRevealed.clear();
      _recitedVisible.clear();
    }
    // (Hidden again — a page to recite once more, a loop's next pass:
    // judged anew as they're recited again.)
    _seenRevealed.retainAll(judge.revealed);
    _recitedVisible.retainAll(judge.revealed);
    final hiding = ref.read(mushafHideModeProvider).enabled;
    for (final p in judge.revealed) {
      if (_seenRevealed.add(p) && !hiding) _recitedVisible.add(p);
    }
  }

  /// Records a finished test for memorization: every ayah it covered whole,
  /// graded from its words (wrong, skipped or revealed by hand, corrected,
  /// and this pass's pronunciation mistakes).
  void _record(HifzJudge judge) {
    final sessionId = _sessionId;
    if (identical(_recorded, judge) || sessionId == null) return;
    _recorded = judge;
    final corpus = judge.corpus;
    final pass = _pass;
    final at = ref.read(recitationClockProvider)();
    _trackVisibility(judge);
    // From memory: every word of it recited while hidden.
    final readVisible = {
      for (final p in _recitedVisible) corpus.words[p].ref.ayahId,
    };
    final recorder = ref.read(memorizationRecorderProvider);
    final settle = ref.read(memorizationRecordDelayProvider);
    // Activity: the words heard recited, and the ayahs recited whole.
    final recited = {
      for (final p in judge.revealed)
        if (!judge.given.contains(p)) p,
    };
    if (recited.isNotEmpty) {
      final byAyah = <int, int>{};
      for (final p in recited) {
        final a = corpus.words[p].ref.ayahId;
        byAyah[a] = (byAyah[a] ?? 0) + 1;
      }
      var whole = 0;
      for (final MapEntry(key: a, value: n) in byAyah.entries) {
        final verse = (chapterNo: a ~/ 1000, verseNo: a % 1000);
        final first = corpus.verseStartPosition(verse);
        final last = corpus.verseEndPosition(verse);
        if (first != null && last != null && n >= last - first + 1) whole++;
      }
      ref
          .read(activityStatsProvider.notifier)
          .add(recitedWords: recited.length, recitedAyahs: whole);
    }
    final outcomes = {
      for (final p in judge.revealed)
        if (p >= judge.start && p <= judge.end && !judge.given.contains(p))
          corpus.words[p].ref: switch (judge.marked[p]) {
            HifzVerdict.wrong => WordOutcome.wrong,
            HifzVerdict.skipped => WordOutcome.skipped,
            HifzVerdict.selfCorrected => WordOutcome.selfCorrected,
            _ => WordOutcome.correct,
          },
    };
    int ayahWords(int ayahId) {
      final verse = (chapterNo: ayahId ~/ 1000, verseNo: ayahId % 1000);
      final first = corpus.verseStartPosition(verse);
      final last = corpus.verseEndPosition(verse);
      return first == null || last == null ? 0 : last - first + 1;
    }

    var acoustic = ref.read(acousticVerificationControllerProvider).words;
    unawaited(() async {
      // The last ayah's pronunciation check may still be running: graded
      // on confirmed verdicts once it is done (or a few seconds on).
      if (settle > Duration.zero) {
        await Future<void>.delayed(settle);
        for (var i = 0; i < 20 && ref.mounted; i++) {
          if (ref.read(acousticVerificationControllerProvider).pending == 0) {
            break;
          }
          await Future<void>.delayed(const Duration(milliseconds: 200));
        }
      }
      if (ref.mounted) {
        acoustic = ref.read(acousticVerificationControllerProvider).words;
      }
      final attempts = gradeTest(
        [
          for (final MapEntry(key: w, value: o) in outcomes.entries)
            TestWord(
              w,
              o,
              pronunciationMistake: switch (acoustic[w]) {
                final a? => a.isMistake && !a.provisional && a.pass == pass,
                null => false,
              },
            ),
        ],
        ayahWords: ayahWords,
        sessionId: sessionId,
        at: at,
        hidden: (ayahId) => !readVisible.contains(ayahId),
      );
      // Tracking only: nothing judged, so nothing graded (nor shown).
      if (attempts.isNotEmpty && !ref.read(recitationTrackingOnlyProvider)) {
        await recorder(attempts);
      }
    }());
  }

  /// Shows the page holding [word] if it is not on screen (a loop going
  /// back to its start). Returns whether the page is to change.
  bool _showWord(WordRef word) {
    final pages = _visiblePages();
    final location = ref.read(mushafRecitationTargetProvider)?.location;
    if (pages == null || location is! QuranLocationPage) return false;
    final ranges = ref.read(mushafPageWordRangesProvider);
    final first = ranges[pages.$1], last = ranges[pages.$2];
    if (first != null &&
        last != null &&
        compareWordRefs(word, first.first) >= 0 &&
        compareWordRefs(word, last.last) <= 0) {
      return false;
    }
    // The pages on screen are about to change by request, not by the
    // reciter's hand: the test stays where it is.
    _seenPages = null;
    unawaited(() async {
      final page = await ref
          .read(quranRepositoryProvider)
          .getPageForAyah(mushafId: location.mushafId, ayahId: word.ayahId);
      if (page == null || !ref.mounted) return;
      ref.read(mushafPageTurnRequestsProvider.notifier).toPage(page);
    }());
    return true;
  }

  /// Turns the page when the expected word has moved off what is shown —
  /// forward as recitation continues, back after hiding back.
  void _followPage() {
    // (Once the words recited are all shown.)
    if (_held.isNotEmpty) return;
    final judge = _judge;
    final pages = _visiblePages();
    if (judge == null || judge.completed || pages == null) return;
    final ranges = ref.read(mushafPageWordRangesProvider);
    final first = ranges[pages.$1], last = ranges[pages.$2];
    if (first == null || last == null) return;
    // Follow where the reciter is — the reviewed word when going back.
    final at = judge.current;
    final here = judge.corpus.words[at].ref;
    final turns = ref.read(mushafPageTurnRequestsProvider.notifier);
    if (_turnedFor == at) return;
    if (compareWordRefs(here, last.last) > 0) {
      // On once the page's last words have had their glow.
      _turnedFor = at;
      _turnLater?.cancel();
      _turnLater = Timer(_pageDoneHold, () {
        if (ref.mounted) turns.next();
      });
    } else if (compareWordRefs(here, first.first) < 0) {
      _turnedFor = at;
      _turnLater?.cancel();
      turns.previous();
    }
  }

  /// Carries the test's progress into hide mode: on each rendered page,
  /// the words shown — from the first (words before the test as hide mode
  /// had them; a test begun mid-page leaves those before it hidden) to the
  /// first hidden one after.
  void _syncToHideMode() {
    final judge = _judge;
    final hide = ref.read(mushafHideModeProvider);
    if (judge == null || !hide.enabled) return;
    final corpus = judge.corpus;
    final shown = <int, ({int start, int end})>{};
    for (final MapEntry(key: page, value: range)
        in ref.read(mushafPageWordRangesProvider).entries) {
      final from = corpus.positionOf(range.first);
      final to = corpus.positionOf(range.last);
      if (from == null || to == null || to < judge.start || from > judge.end) {
        continue;
      }
      bool isShown(int q) => q < judge.start
          ? !hide.isWordHidden(page, q - from)
          : judge.revealed.contains(q);
      var start = from;
      while (start <= to && !isShown(start)) {
        start++;
      }
      var end = start;
      while (end <= to && isShown(end)) {
        end++;
      }
      shown[page] = start > to
          ? (start: 0, end: 0)
          : (start: start - from, end: end - from);
    }
    ref.read(mushafHideModeProvider.notifier).setShown(shown);
  }
}

final hifzControllerProvider =
    NotifierProvider.autoDispose<HifzController, HifzState>(HifzController.new);
