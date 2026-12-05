import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/storage/storage_providers.dart';
import '../../../core/ui/full_bleed_content.dart';
import '../../../memorization/application/memorization_progress.dart'
    show milestoneProvider;
import '../../../memorization/domain/milestones.dart' show KhatmahMilestone;
import '../../../memorization/application/memorization_today.dart'
    show memorizationClockProvider;
import '../../../quran/domain/models/quran_location.dart';
import '../../mushaf/application/mushaf_hide_mode.dart' show firstVisiblePage;
import '../../recitation/application/mushaf_recitation_target.dart';
import '../domain/khatmah.dart';
import '../domain/khatmah_history.dart';

const _key = 'khatmah.v1';
const _historyKey = 'khatmah.completed.v1';

/// The khatmah in progress (`null`: none), kept in the app's storage (so a
/// backup carries it). A page counts as read — both pages of a two-page
/// spread — when turned on from (forward) after at least [dwell] on screen,
/// or once on screen for [onScreen]: opened and left mid-page, it is still
/// the page to read on from (owner, 2026-12-05: 20 s alone marked page 57
/// read as its recitation began, and the khatmah opened 58). Leafing past
/// pages doesn't count.
class KhatmahController extends AsyncNotifier<Khatmah?> {
  /// The least time on a page for turning on from it to count it read.
  static const dwell = Duration(seconds: 20);

  /// How long a page stays on screen to count as read without turning on.
  static const onScreen = Duration(minutes: 2);

  Timer? _dwellTimer, _timer;

  /// The page(s) on screen, and whether they have been for [dwell].
  List<int>? _shown;
  var _dwelled = false;

  String get _today => khatmahDay(ref.read(memorizationClockProvider)());

  @override
  Future<Khatmah?> build() async {
    ref.onDispose(() {
      _timer?.cancel();
      _dwellTimer?.cancel();
    });
    ref.listen(
      mushafRecitationTargetProvider.select((t) => t?.location),
      (_, location) => _onScreen(location),
      fireImmediately: true,
    );
    final stored = await ref.read(browserStorageProvider).getString(_key);
    if (stored == null) return null;
    try {
      return Khatmah.fromJson(jsonDecode(stored));
    } on FormatException {
      return null;
    }
  }

  /// [location] on screen: the page(s) before it read if turned on from
  /// after [dwell]; its own once there for [onScreen].
  void _onScreen(QuranLocation? location) {
    final before = _shown, dwelled = _dwelled;
    _timer?.cancel();
    _dwellTimer?.cancel();
    _timer = _dwellTimer = null;
    _shown = null;
    _dwelled = false;
    if (location is! QuranLocationPage) return;
    final spread = ref.read(fullBleedContentProvider);
    final first = firstVisiblePage(location.pageNumber, spread: spread);
    final pages = spread ? [first, first + 1] : [location.pageNumber];
    if (before != null && dwelled && pages.first > before.last) {
      unawaited(read(before));
    }
    if (before != null && _same(before, pages)) {
      // The same page(s) again (a rebuild, the spread unchanged): its time
      // on screen goes on.
      _dwelled = dwelled;
    }
    _shown = pages;
    if (!_dwelled) _dwellTimer = Timer(dwell, () => _dwelled = true);
    _timer = Timer(onScreen, () => read(pages));
  }

  static bool _same(List<int> a, List<int> b) =>
      a.length == b.length && a.first == b.first;

  Future<void> _save(Khatmah? khatmah) async {
    final before = state.value;
    state = AsyncData(khatmah);
    // Its last page read: celebrated, over whatever is on screen.
    if (khatmah != null &&
        before?.start == khatmah.start &&
        before!.readOn.length < khatmah.total &&
        khatmah.readOn.length >= khatmah.total) {
      ref
          .read(milestoneProvider.notifier)
          .celebrate(KhatmahMilestone(khatmah.start));
      await ref
          .read(khatmahHistoryProvider.notifier)
          .add(CompletedKhatmah.of(khatmah));
    }
    final storage = ref.read(browserStorageProvider);
    if (khatmah == null) {
      await storage.remove(_key);
    } else {
      await storage.setString(_key, jsonEncode(khatmah.toJson()));
    }
  }

  /// A new khatmah from today, to finish in [days] days (any before it
  /// replaced).
  Future<void> start(int days) =>
      _save(Khatmah(start: _today, days: days.clamp(1, 3650)));

  /// The khatmah to finish in [days] days from its start.
  Future<void> setDays(int days) async {
    final k = await future;
    if (k != null) await _save(k.copyWith(days: days.clamp(1, 3650)));
  }

  /// [pages] read today (no khatmah: nothing).
  Future<void> read(Iterable<int> pages) async {
    final k = await future;
    if (k == null) return;
    final next = k.reading(pages, _today);
    if (!identical(next, k)) await _save(next);
  }

  /// Every page up to [page] read (on paper, elsewhere).
  Future<void> readThrough(int page) async {
    final k = await future;
    if (k != null) await _save(k.readThrough(page, _today));
  }

  Future<void> end() => _save(null);
}

final khatmahProvider = AsyncNotifierProvider<KhatmahController, Khatmah?>(
  KhatmahController.new,
);

/// Today's share of the khatmah; `null` without one.
final khatmahTodayProvider = Provider<KhatmahToday?>((ref) {
  final k = ref.watch(khatmahProvider).value;
  if (k == null) return null;
  return k.today(khatmahDay(ref.read(memorizationClockProvider)()));
});

/// The khatmahs completed, oldest first — kept in the app's storage (so a
/// backup carries them), one per khatmah (by its first day). A khatmah
/// completed before this was kept, and still the one in progress, is
/// counted too.
class KhatmahHistoryController extends AsyncNotifier<List<CompletedKhatmah>> {
  @override
  Future<List<CompletedKhatmah>> build() async {
    final storage = ref.read(browserStorageProvider);
    final stored = await storage.getString(_historyKey);
    var done = <CompletedKhatmah>[];
    if (stored != null) {
      try {
        done = [
          for (final e in jsonDecode(stored) as List)
            ?CompletedKhatmah.fromJson(e),
        ];
      } on FormatException {
        done = [];
      } on TypeError {
        done = [];
      }
    }
    final current = await ref.read(khatmahProvider.future);
    if (current != null &&
        current.readOn.length >= current.total &&
        done.every((d) => d.start != current.start)) {
      done = [...done, CompletedKhatmah.of(current)];
      // Kept, or it would go once another khatmah is started.
      await _store(done);
    }
    return done;
  }

  Future<void> _store(List<CompletedKhatmah> done) => ref
      .read(browserStorageProvider)
      .setString(_historyKey, jsonEncode([for (final d in done) d.toJson()]));

  /// [khatmah] completed (once: not again for the same first day).
  Future<void> add(CompletedKhatmah khatmah) async {
    final done = await future;
    if (done.any((d) => d.start == khatmah.start)) return;
    final next = [...done, khatmah];
    state = AsyncData(next);
    await _store(next);
  }
}

final khatmahHistoryProvider =
    AsyncNotifierProvider<KhatmahHistoryController, List<CompletedKhatmah>>(
      KhatmahHistoryController.new,
    );
