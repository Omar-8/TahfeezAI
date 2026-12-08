import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tahfeez_ai/core/routing/app_router.dart';
import 'package:tahfeez_ai/core/theme/components/components.dart';
import 'package:tahfeez_ai/features/mushaf/application/reader_mode.dart';
import 'package:tahfeez_ai/features/recitation/application/hifz_controller.dart';
import 'package:tahfeez_ai/features/recitation/application/live_recognition_controller.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:tahfeez_ai/features/mushaf/application/mushaf_quran_engine_providers.dart';
import 'package:tahfeez_ai/quran/application/riwayah.dart';
import 'package:tahfeez_ai/quran/application/warsh_pages.dart';

import '../test_helpers/real_app.dart';

/// Hafs and Warsh switched back and forth, in the whole app: the reader
/// (both modes) redrawn each time, every screen still opening, recitation
/// (tracking only under Warsh) still offered.
void main() {
  setUpAll(RealApp.prepare);
  tearDownAll(RealApp.close);

  bool deviceOnly(Object error) =>
      error is MissingPluginException ||
      '$error'.contains('MissingPluginException') ||
      '$error'.contains('No implementation found for method');

  final warshWord = find.byKey(const ValueKey('warsh-word-0'));

  /// Frames run (in real time too) until no page is left loading — at
  /// most ten seconds.
  Future<void> drawn(WidgetTester tester) async {
    final placeholder = find.byType(TahfeezPageSkeleton, skipOffstage: false);
    var quiet = 0;
    for (var i = 0; i < 50 && quiet < 5; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pump(const Duration(milliseconds: 200));
      quiet = placeholder.evaluate().isEmpty ? quiet + 1 : 0;
    }
    expect(placeholder, findsNothing, reason: 'pages drawn');
  }

  /// [riwayah] chosen, its files loaded (in real time, as on a device),
  /// the app settled.
  Future<void> choose(
    WidgetTester tester,
    ProviderContainer app,
    Riwayah riwayah,
  ) async {
    await app.read(riwayahProvider.notifier).set(riwayah);
    await tester.runAsync(() async {
      if (riwayah == Riwayah.warsh) {
        await app.read(warshPagesProvider.future);
        await app.read(riwayahTextProvider.future);
      }
      await app.read(mushafQuranEngineBackendProvider.future);
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    // The pages drawn (their text and font loading in real time, the
    // pages beside too): no placeholder left, a while running.
    final placeholder = find.byType(TahfeezPageSkeleton, skipOffstage: false);
    var quiet = 0;
    for (var i = 0; i < 200 && quiet < 5; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pump(const Duration(milliseconds: 200));
      quiet = placeholder.evaluate().isEmpty ? quiet + 1 : 0;
    }
    expect(placeholder, findsNothing, reason: 'pages drawn');
    await RealApp.settle(tester);
  }

  for (final mode in ReaderMode.values) {
    testWidgets('the reader in ${mode.name} mode: switched three times', (
      tester,
    ) async {
      final app = await RealApp.launch(
        tester,
        route: '/quran/surah/36',
        mode: mode,
      );
      RealApp.fits(tester, 'opens', ignore: deviceOnly);
      for (var round = 0; round < 3; round++) {
        await choose(tester, app, Riwayah.warsh);
        RealApp.fits(tester, 'Warsh, round $round', ignore: deviceOnly);
        expect(app.read(quranTextFontProvider), warshFontFamily);
        if (mode == ReaderMode.mushaf) expect(warshWord, findsWidgets);
        // Recitation offered, judging nothing.
        expect(app.read(liveRecognitionEnabledProvider), isTrue);
        expect(find.byKey(const ValueKey('hifz-settings')), findsOneWidget);
        expect(app.read(hifzSettingsProvider).showMistakes, isFalse);

        await choose(tester, app, Riwayah.hafs);
        RealApp.fits(tester, 'Hafs, round $round', ignore: deviceOnly);
        expect(warshWord, findsNothing);
        expect(app.read(quranTextFontProvider), isNot(warshFontFamily));
        expect(app.read(hifzSettingsProvider).showMistakes, isTrue);
      }
      await RealApp.quit(tester);
    });
  }

  testWidgets('under Warsh, every main screen opens', (tester) async {
    final app = await RealApp.launch(tester, riwayah: Riwayah.warsh);
    RealApp.fits(tester, 'home', ignore: deviceOnly);
    for (final route in [
      '/quran',
      '/quran/bookmarks',
      '/quran/search',
      '/memorize',
      '/memorize/progress',
      '/settings',
      '/settings/about',
      '/quran/surah/2',
      '/quran/surah/114',
      '/home',
    ]) {
      app.read(appRouterProvider).go(route);
      await RealApp.settle(tester);
      RealApp.fits(tester, route, ignore: deviceOnly);
    }
    await RealApp.quit(tester);
  });

  testWidgets("the Hifz settings under Warsh: the note, and Hafs's choices "
      'kept', (tester) async {
    final app = await RealApp.launch(tester, route: '/quran/surah/36');
    final hifz = app.read(hifzSettingsProvider.notifier);
    hifz.update(
      app.read(hifzSettingsProvider).copyWith(alert: MistakeAlert.both),
    );
    await choose(tester, app, Riwayah.warsh);
    expect(app.read(hifzSettingsProvider).alert, MistakeAlert.off);
    // A setting changed under Warsh: kept; what Warsh turns off, as was.
    hifz.update(
      app.read(hifzSettingsProvider).copyWith(highlightCurrent: false),
    );
    await tester.tap(find.byKey(const ValueKey('hifz-settings')));
    await RealApp.settle(tester);
    RealApp.fits(tester, 'the sheet', ignore: deviceOnly);
    expect(find.byKey(const ValueKey('hifz-tracking-only')), findsOneWidget);
    await tester.binding.handlePopRoute();
    await RealApp.settle(tester);

    await choose(tester, app, Riwayah.hafs);
    final back = app.read(hifzSettingsProvider);
    expect(back.alert, MistakeAlert.both);
    expect(back.showMistakes, isTrue);
    expect(back.highlightCurrent, isFalse);
    await RealApp.quit(tester);
  });

  testWidgets('choosing Warsh in the settings: told mistakes are not '
      'detected; back to Hafs: not', (tester) async {
    final app = await RealApp.launch(tester, route: '/quran/surah/36');
    await tester.tap(find.byKey(const ValueKey('hifz-settings')));
    await RealApp.settle(tester);
    // The appearance tab, where the riwayah is chosen.
    await tester.tap(
      find
          .descendant(
            of: find.byKey(const ValueKey('hifz-settings-tabs')),
            matching: find.byType(Tab),
          )
          .last,
    );
    await RealApp.settle(tester);
    await tester.tap(find.byKey(const ValueKey('riwayah-warsh')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const ValueKey('riwayah-warsh-dialog')), findsOneWidget);
    expect(app.read(riwayahProvider), Riwayah.warsh);
    await tester.tap(find.byKey(const ValueKey('riwayah-warsh-dialog-ok')));
    await drawn(tester);
    RealApp.fits(tester, 'Warsh chosen', ignore: deviceOnly);
    expect(find.byKey(const ValueKey('riwayah-warsh-dialog')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('riwayah-hafs')));
    await drawn(tester);
    RealApp.fits(tester, 'Hafs chosen', ignore: deviceOnly);
    expect(app.read(riwayahProvider), Riwayah.hafs);
    expect(find.byKey(const ValueKey('riwayah-warsh-dialog')), findsNothing);
    await RealApp.quit(tester);
  });
}
