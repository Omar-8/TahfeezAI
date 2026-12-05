import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tahfeez_ai/features/guide/guide.dart';
import 'package:tahfeez_ai/features/recitation/application/recitation_auto_pause.dart';
import 'package:tahfeez_ai/features/recitation/application/recitation_session_controller.dart';
import 'package:tahfeez_ai/features/recitation/domain/recitation_session.dart';

class _Session extends RecitationSessionController {
  @override
  RecitationSessionState build() =>
      const RecitationSessionState(phase: RecitationPhase.listening);

  @override
  void pause() {
    if (state.phase == RecitationPhase.listening) {
      state = state.copyWith(phase: RecitationPhase.paused);
    }
  }

  @override
  void resume() {
    if (state.phase == RecitationPhase.paused) {
      state = state.copyWith(phase: RecitationPhase.listening);
    }
  }

  @override
  Future<RecitationSession?> stop() async {
    state = const RecitationSessionState();
    return null;
  }
}

/// A sheet, menu or the guide over the page while reciting: paused, and
/// on again once all are closed (owner, 2026-12-05).
void main() {
  late ValueNotifier<int> popups;
  late ProviderContainer c;

  setUp(() {
    popups = ValueNotifier(0);
    c = ProviderContainer(
      overrides: [
        openPopupsProvider.overrideWithValue(popups),
        recitationSessionControllerProvider.overrideWith(_Session.new),
      ],
    );
    c.listen(recitationAutoPauseProvider, (_, _) {});
    c.listen(recitationSessionControllerProvider, (_, _) {});
  });
  tearDown(() => c.dispose());

  RecitationPhase phase() => c.read(recitationSessionControllerProvider).phase;
  Future<void> set(int open) async {
    popups.value = open;
    await Future<void>.delayed(Duration.zero);
  }

  test('a sheet opened: paused; closed: on again', () async {
    await set(1);
    expect(phase(), RecitationPhase.paused);
    await set(0);
    expect(phase(), RecitationPhase.listening);
  });

  test('a sheet over a sheet: on again only when both are closed', () async {
    await set(1);
    await set(2);
    await set(1);
    expect(phase(), RecitationPhase.paused);
    await set(0);
    expect(phase(), RecitationPhase.listening);
  });

  test('paused by the reader before: stays paused', () async {
    c.read(recitationSessionControllerProvider.notifier).pause();
    await set(1);
    await set(0);
    expect(phase(), RecitationPhase.paused);
  });

  test('stopped from the sheet: not started again', () async {
    await set(1);
    await c.read(recitationSessionControllerProvider.notifier).stop();
    await set(0);
    expect(phase(), RecitationPhase.idle);
  });

  test('the guide opened: paused; closed: on again', () async {
    c.read(guideProvider.notifier).start(GuideTour.tipPageTheme);
    await Future<void>.delayed(Duration.zero);
    expect(phase(), RecitationPhase.paused);
    c.read(guideProvider.notifier).next();
    expect(c.read(guideProvider), isNull);
    await Future<void>.delayed(Duration.zero);
    expect(phase(), RecitationPhase.listening);
  });

  test('a sheet opened while not reciting: nothing to resume', () async {
    await c.read(recitationSessionControllerProvider.notifier).stop();
    await set(1);
    await set(0);
    expect(phase(), RecitationPhase.idle);
  });
}
