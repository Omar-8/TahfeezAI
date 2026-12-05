import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/components/tahfeez_bottom_sheet.dart';
import '../../guide/guide.dart';
import 'recitation_session_controller.dart';

/// What opens over the page while a recitation listens — a sheet, dialog,
/// menu or the app menu ([openPopupsProvider]), or the guide — pauses it,
/// and it goes on by itself once all of them are closed (owner,
/// 2026-12-05). Only a pause it made itself is undone: one from the pause
/// button, a call or the app hidden stays.
///
/// Each source counts when it opens: a recitation started while it is up
/// (the guide's practice steps) is left alone.
class RecitationAutoPause extends Notifier<void> {
  bool _popups = false, _guide = false;

  /// This paused the recitation (and it is still paused for it).
  bool _paused = false;

  @override
  void build() {
    final popups = ref.watch(openPopupsProvider);
    void onPopups() => _set(popups: popups.value > 0);
    popups.addListener(onPopups);
    ref.onDispose(() => popups.removeListener(onPopups));
    _popups = popups.value > 0;
    _guide = ref.read(guideProvider) != null;
    ref.listen(guideProvider, (_, next) => _set(guide: next != null));
    // Paused or stopped by other means: no longer this one's to undo.
    ref.listen(recitationSessionControllerProvider.select((s) => s.phase), (
      _,
      phase,
    ) {
      if (phase != RecitationPhase.paused) _paused = false;
    });
  }

  void _set({bool? popups, bool? guide}) {
    final opened = (popups == true && !_popups) || (guide == true && !_guide);
    _popups = popups ?? _popups;
    _guide = guide ?? _guide;
    // Out of the navigator's (or a build's) update first.
    scheduleMicrotask(() {
      if (!ref.mounted) return;
      final session = ref.read(recitationSessionControllerProvider.notifier);
      final phase = ref.read(recitationSessionControllerProvider).phase;
      if (opened && phase == RecitationPhase.listening) {
        session.pause();
        _paused = true;
      } else if (!_popups && !_guide && _paused) {
        _paused = false;
        if (phase == RecitationPhase.paused) session.resume();
      }
    });
  }
}

/// How many sheets, dialogs, menus and drawers are open
/// ([TahfeezModalSheetActivity.openCount]).
final openPopupsProvider = Provider<ValueListenable<int>>(
  (ref) => TahfeezModalSheetActivity.openCount,
);

/// Watched by the Mushaf reader while it is up.
final recitationAutoPauseProvider =
    NotifierProvider.autoDispose<RecitationAutoPause, void>(
      RecitationAutoPause.new,
    );
