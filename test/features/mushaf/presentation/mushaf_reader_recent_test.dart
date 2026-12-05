import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tahfeez_ai/core/localization/generated/app_localizations.dart';
import 'package:tahfeez_ai/core/storage/storage_providers.dart';
import 'package:tahfeez_ai/features/mushaf/application/mushaf_page_providers.dart';
import 'package:tahfeez_ai/features/mushaf/presentation/mushaf_reader_screen.dart';
import 'package:tahfeez_ai/quran/application/recent_quran_location.dart';
import 'package:tahfeez_ai/quran/domain/models/mushaf_models.dart';
import 'package:tahfeez_ai/quran/domain/models/quran_location.dart';

import '../../../test_helpers/memory_storage.dart';
import '../../../test_helpers/widget_test_overrides.dart';

/// The Mushaf opened straight on a page (the khatmah's Read, a page
/// bookmark) is where Home's "Continue Reading" picks up — a new user's
/// first reading included.
void main() {
  testWidgets('the page opened is recorded as the last place read', (
    tester,
  ) async {
    final pending = Completer<Mushaf?>();
    final container = ProviderContainer(
      overrides: [
        ...tahfeezWidgetTestOverrides(),
        browserStorageProvider.overrideWithValue(MemoryStorage()),
        mushafByIdProvider(1).overrideWith((ref) => pending.future),
      ],
    );
    addTearDown(container.dispose);
    expect(container.read(recentQuranLocationControllerProvider), isNull);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: MushafReaderScreen(mushafId: 1, initialPageNumber: 8),
        ),
      ),
    );
    await tester.pump();

    expect(
      container.read(recentQuranLocationControllerProvider),
      const QuranLocation.page(1, 8),
    );
    await tester.pumpWidget(const SizedBox());
  });
}
