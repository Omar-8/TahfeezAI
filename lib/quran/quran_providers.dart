import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart' show Provider;

import '../core/database/database_connection.dart';
import 'application/riwayah.dart';
import 'application/warsh_pages.dart';
import 'data/quran_database.dart';
import 'data/repositories/drift_quran_repository.dart';
import 'data/repositories/warsh_paged_quran_repository.dart';
import 'domain/repositories/quran_repository.dart';

part 'quran_providers.g.dart';

/// The canonical Quran database connection, opened through the same
/// cross-platform helper the core app database uses
/// (`lib/core/database/database_connection.dart`) — see
/// `docs/ARCHITECTURE.md` §4 for why this is its own database rather than a
/// table added to the core one.
@Riverpod(keepAlive: true)
QuranDatabase quranDatabase(Ref ref) {
  final db = QuranDatabase(openConnection(databaseName: 'quran'));
  ref.onDispose(db.close);
  return db;
}

/// The app-wide [QuranRepository]. UI and application code should depend on
/// this provider (or, in tests, override it), never construct
/// [DriftQuranRepository] directly.
///
/// Warsh chosen: the same, paged as the Warsh mushaf is
/// ([WarshPagedQuranRepository]).
@Riverpod(keepAlive: true)
QuranRepository quranRepository(Ref ref) {
  final db = ref.watch(quranDatabaseProvider);
  if (ref.watch(riwayahProvider) == Riwayah.warsh) {
    return WarshPagedQuranRepository(
      db,
      () => ref.read(warshPagesProvider.future),
      text: () => ref.read(riwayahTextProvider.future),
    );
  }
  return DriftQuranRepository(db);
}

/// The app's own (Hafs) text, whichever riwayah is chosen: for what is
/// not the reader's — the home screen's ayah and widget, the duas, a
/// reference's preview — and what is matched against Hafs (a word's
/// gloss), drawn in fonts that do not have Warsh's marks.
final hafsQuranRepositoryProvider = Provider<QuranRepository>(
  (ref) => ref.watch(riwayahProvider) == Riwayah.hafs
      ? ref.watch(quranRepositoryProvider)
      : DriftQuranRepository(ref.watch(quranDatabaseProvider)),
);
