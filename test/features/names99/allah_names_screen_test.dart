import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tahfeez_ai/features/names99/presentation/allah_names_screen.dart';

import '../../test_helpers/app_menu.dart';
import '../../test_helpers/real_app.dart';

/// The 99 names (owner, 2026-11-30): from the side menu, a square each;
/// searched; tapped, the name large and its meaning, the next a tap away.
void main() {
  setUpAll(RealApp.prepare);

  testWidgets('from the menu: the names, searched, one opened, the next', (
    tester,
  ) async {
    await RealApp.launch(tester, route: '/home');
    await RealApp.settle(tester);
    await openFromMenu(tester, 'names99');
    expect(find.byType(AllahNamesScreen), findsOneWidget);
    expect(find.byKey(const ValueKey('names99-1')), findsOneWidget);

    // Found by its transliteration without its marks.
    await tester.enterText(
      find.byKey(const ValueKey('names99-search')),
      'quddus',
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('names99-4')), findsOneWidget);
    expect(find.byKey(const ValueKey('names99-1')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('names99-4')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('names99-meaning-4')), findsOneWidget);
    expect(find.text('4 of 99'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('names99-next')));
    await tester.pumpAndSettle();
    expect(find.text('5 of 99'), findsOneWidget);
    await RealApp.quit(tester);
  });

  testWidgets('in Arabic: the names alone, nothing under them', (tester) async {
    await RealApp.launch(tester, route: '/names', locale: 'ar');
    await RealApp.settle(tester);
    final tile = find.byKey(const ValueKey('names99-3'));
    expect(tile, findsOneWidget);
    expect(
      find.descendant(of: tile, matching: find.byType(Text)),
      findsNWidgets(2), // its number and the name
    );
    await RealApp.quit(tester);
  });
}
