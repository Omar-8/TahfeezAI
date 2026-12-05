import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// Opens the side menu (☰ on the tab on screen) and its [entry]: `qibla`,
/// `bookmarks`, `settings` or `about` (owner, 2026-11-20: Settings left the
/// tab bar for the menu).
Future<void> openFromMenu(WidgetTester tester, String entry) async {
  await tester.tap(find.byKey(const ValueKey('app-menu')).hitTestable().first);
  await tester.pumpAndSettle();
  // (Scrolled to it first: the menu runs past a phone's height, and its
  // list builds only the entries in view.)
  await tester.scrollUntilVisible(
    find.byKey(ValueKey('menu-$entry')),
    120,
    scrollable: find
        .ancestor(
          of: find.byKey(const ValueKey('menu-qibla')),
          matching: find.byType(Scrollable),
        )
        .first,
  );
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(ValueKey('menu-$entry')));
  await tester.pumpAndSettle();
}
