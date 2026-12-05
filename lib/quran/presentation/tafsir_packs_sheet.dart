import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/downloads/resource_download_status.dart';
import '../../core/localization/generated/app_localizations.dart';
import '../../core/theme/app_spacing.dart';
import '../../core/theme/components/tahfeez_bottom_sheet.dart';
import '../../core/theme/components/tahfeez_state_views.dart';
import '../application/tafsir_library_controller.dart';
import '../application/tafsir_selection_controller.dart';
import '../data/import/meaning_pack_store.dart';
import 'meaning_language_names.dart';
import 'meaning_pack_action.dart';
import 'meaning_resource_names.dart';

/// The chosen tafsirs' names in their order, joined by [separator]; `null`
/// for none.
String? tafsirNames(
  WidgetRef ref,
  AppLocalizations l10n, {
  String separator = ', ',
}) {
  final works = {
    for (final t in ref.watch(tafsirLibraryControllerProvider).value ?? [])
      t.work.id: t.work,
  };
  final names = [
    for (final id in ref.watch(tafsirSelectionControllerProvider))
      if (works[id] case final work?) tafsirName(l10n, work),
  ];
  return names.isEmpty ? null : names.join(separator);
}

/// Which tafsirs to show (any number, in the order ticked), each with its
/// language.
void showTafsirPacksSheet(BuildContext context) {
  showTahfeezModalBottomSheet(
    context: context,
    title: AppLocalizations.of(context).readerTafsir,
    builder: (context) => const _TafsirPacksSheetBody(),
  );
}

class _TafsirPacksSheetBody extends ConsumerWidget {
  const _TafsirPacksSheetBody();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final library = ref.watch(tafsirLibraryControllerProvider);
    final active = ref.watch(tafsirSelectionControllerProvider);
    final selection = ref.read(tafsirSelectionControllerProvider.notifier);
    return library.when(
      data: (statuses) {
        final works = [
          for (final s in statuses)
            if (s.state == ResourceDownloadState.completed ||
                s.state == ResourceDownloadState.outdated)
              s.work,
        ];
        if (works.isEmpty) {
          return Padding(
            padding: const EdgeInsets.only(bottom: TahfeezSpacing.lg),
            child: TahfeezEmptyView(
              icon: Icons.menu_book_outlined,
              message: l10n.packsNoTafsir,
            ),
          );
        }
        return ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(
            TahfeezSpacing.sm,
            0,
            TahfeezSpacing.sm,
            TahfeezSpacing.md,
          ),
          children: [
            for (final work in works)
              CheckboxListTile(
                key: ValueKey('tafsir-${work.id}'),
                value: active.contains(work.id),
                onChanged: (_) => selection.toggle(work.id),
                title: Text(tafsirName(l10n, work)),
                subtitle: Text(nativeLanguageName(work.languageCode)),
                // On the phone or not: deleted, or downloaded, from here.
                controlAffinity: ListTileControlAffinity.leading,
                secondary: MeaningPackAction(
                  kind: MeaningPackKind.tafsir,
                  id: work.id,
                ),
              ),
            CheckboxListTile(
              key: const ValueKey('tafsir-none'),
              value: active.isEmpty,
              // Ticked: every tafsir cleared (unticking it does nothing).
              onChanged: (_) {
                if (active.isNotEmpty) selection.select(null);
              },
              title: Text(l10n.settingsTafsirNone),
              controlAffinity: ListTileControlAffinity.leading,
            ),
          ],
        );
      },
      loading: () => const TahfeezLoadingView(),
      error: (_, _) => TahfeezErrorView(
        message: l10n.packsTafsirError,
        onRetry: () => ref.invalidate(tafsirLibraryControllerProvider),
      ),
    );
  }
}
