import '../../khatmah/application/khatmah_controller.dart';
import '../../../quran/application/riwayah.dart';
import '../../guide/app_tips_host.dart';
import '../../guide/guide.dart';

import 'package:flutter/material.dart';

import 'mushaf_zen_mode.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../quran/application/recent_quran_location.dart';
import '../../../quran/domain/models/quran_location.dart';
import '../../recitation/application/recitation_auto_pause.dart';
import '../../recitation/presentation/recitation_controls.dart';
import '../application/mushaf_appearance_controller.dart';
import '../application/mushaf_page_providers.dart';
import '../application/reader_mode.dart';
import '../domain/mushaf_appearance.dart';
import 'mushaf_pager.dart';
import 'mushaf_page_title.dart';
import 'reader_mode_toggle.dart';
import '../application/reading_surah.dart';
import '../../../quran/presentation/quran_unavailable_view.dart';
import '../../../core/theme/components/tahfeez_state_views.dart';

/// Tahfeez's standalone Mushaf (paginated, printed-page-style) reader route
/// — reached from the Quran index's Page tab, with no underlying
/// verse-by-verse [QuranLocation] to anchor to (unlike the Reader's own
/// in-place Mushaf mode, `lib/features/reader/presentation/reader_screen.dart`,
/// which shares the same [MushafPager] this screen wraps in its own
/// Scaffold/AppBar).
class MushafReaderScreen extends ConsumerStatefulWidget {
  const MushafReaderScreen({
    super.key,
    required this.mushafId,
    required this.initialPageNumber,
  });

  final int mushafId;
  final int initialPageNumber;

  @override
  ConsumerState<MushafReaderScreen> createState() => _MushafReaderScreenState();
}

class _MushafReaderScreenState extends ConsumerState<MushafReaderScreen> {
  late int _currentPageNumber = widget.initialPageNumber;

  // Captured up front: `ref` is unusable by the time dispose runs.
  late final AyahModeTarget _target = ref.read(ayahModeTargetProvider.notifier);
  late final ReadingSurah _reading = ref.read(readingSurahProvider.notifier);

  @override
  void initState() {
    super.initState();
    _target;
    _reading;
    // Opened straight on a page (the khatmah, a bookmark…): Home's
    // "Continue Reading" picks up here too.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _recordPage(_currentPageNumber);
    });
  }

  /// [pageNumber] as the last place read (unless it already is).
  void _recordPage(int pageNumber) {
    final location = QuranLocation.page(widget.mushafId, pageNumber);
    final recent = ref.read(recentQuranLocationControllerProvider.notifier);
    if (ref.read(recentQuranLocationControllerProvider) == location) return;
    recent.record(location);
  }

  @override
  void dispose() {
    final target = _target, reading = _reading;
    // An ayah asked into view (Memorize's parts) but not yet shown: no
    // longer asked once this closes; nothing being read.
    Future.microtask(() {
      target.done();
      reading.clear();
    });
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // The khatmah counts the pages read here.
    ref.watch(khatmahProvider.select((_) => 0));
    // A recitation pauses while a sheet, menu or the guide is over the page.
    ref.watch(recitationAutoPauseProvider);
    final colors = ref.watch(mushafAppearanceControllerProvider).colors;
    final mushafAsync = ref.watch(mushafByIdProvider(widget.mushafId));

    // Focus mode: the page alone (and the recitation bar).
    final zen = ref.watch(mushafZenModeProvider);
    return Scaffold(
      backgroundColor: colors.background,
      appBar: zen
          ? null
          : AppBar(
              backgroundColor: colors.background,
              foregroundColor: colors.text,
              titleSpacing: 0,
              title: MushafPageTitle(
                mushafId: widget.mushafId,
                pageNumber: _currentPageNumber,
              ),
              actions: [
                // Hifz mode's feedback settings, beside the reader's own (loop
                // recitation is in the recitation bar).
                const HifzSettingsButton(),
                // The printed page ⇄ Ayah mode.
                const ReaderModeToggle(),
                // Focus mode: the page alone.
                const ZenModeButton(),
                // The guide to the modes (left of the reader's own settings).
                const GuideButton(),
                // The reader's tips, when they fit (nothing shown).
                const AppTipsHost(),
              ],
            ),
      // Reports the page on screen to the app shell's recitation bar.
      body: ZenModeLayer(
        colors: colors,
        child: RecitationMushafAnchor(
          location: QuranLocation.page(widget.mushafId, _currentPageNumber),
          child: mushafAsync.when(
            data: (mushaf) {
              if (mushaf == null) {
                return _unavailable(colors.secondaryText);
              }
              return MushafPager(
                // (Another riwayah: its pages, loaded afresh.)
                key: ValueKey(
                  'mushaf-pager-${ref.watch(riwayahProvider).name}',
                ),
                mushafId: mushaf.id,
                pageCount: mushaf.pageCount,
                initialPageNumber: widget.initialPageNumber,
                onPageChanged: (pageNumber) {
                  setState(() => _currentPageNumber = pageNumber);
                  _recordPage(pageNumber);
                },
              );
            },
            loading: () => TahfeezPageSkeleton(
              color: colors.secondaryText,
              seed: _currentPageNumber,
            ),
            error: (_, _) => _unavailable(colors.secondaryText),
          ),
        ),
      ),
    );
  }

  Widget _unavailable(Color color) {
    return const QuranUnavailableView();
  }
}
