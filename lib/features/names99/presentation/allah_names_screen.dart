import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/localization/generated/app_localizations.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/components/components.dart';
import '../../../core/theme/lazy_fonts.dart';
import '../../../core/theme/tahfeez_content_widths.dart';
import '../../../core/ui/bar_space.dart';
import '../../../quran/domain/search_normalizer.dart';
import '../../athkar/presentation/athkar_screen.dart' show AthkarSearchBar;
import '../../home/presentation/home_sky.dart';
import '../data/allah_names_source.dart';
import '../domain/allah_names.dart';

/// The calligraphy the names are drawn in: Aref Ruqaa (OFL), a Ruqʿah
/// hand — loaded the first time the page opens (lib/core/theme/lazy_fonts).
const kNamesCalligraphy = 'Aref Ruqaa';

/// The 99 names of Allah (owner, 2026-11-30: from the side menu): a square
/// for each — the name in calligraphy, how it is read and what it means in
/// the app's language — searched; tapped, the name large, the others a
/// swipe away.
class AllahNamesScreen extends ConsumerStatefulWidget {
  const AllahNamesScreen({super.key});

  @override
  ConsumerState<AllahNamesScreen> createState() => _AllahNamesScreenState();
}

class _AllahNamesScreenState extends ConsumerState<AllahNamesScreen> {
  final _search = TextEditingController();
  var _query = '';

  @override
  void initState() {
    super.initState();
    ensureFontFamily(kNamesCalligraphy);
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final names = ref.watch(allahNamesProvider);
    return SkyBackdrop(
      child: Scaffold(
        appBar: TahfeezAppBar(
          title: Text(l10n.names99Title),
          centerTitle: false,
        ),
        body: SafeArea(
          top: false,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                maxWidth: TahfeezContentWidth.maxReading,
              ),
              child: Column(
                children: [
                  AthkarSearchBar(
                    controller: _search,
                    query: _query,
                    hint: l10n.names99SearchHint,
                    fieldKey: const ValueKey('names99-search'),
                    onChanged: (q) => setState(() => _query = q),
                  ),
                  Expanded(
                    child: names.when(
                      data: (n) => _NamesGrid(names: n.names, query: _query),
                      loading: () => const TahfeezPageSkeleton(),
                      error: (_, _) => TahfeezErrorView(
                        message: l10n.names99LoadError,
                        onRetry: () => ref.invalidate(allahNamesProvider),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Latin transliterations' marks folded («Raḥmān» found by «rahman»).
const _latinFolds = {
  'ā': 'a',
  'á': 'a',
  'â': 'a',
  'à': 'a',
  'ī': 'i',
  'í': 'i',
  'î': 'i',
  'ì': 'i',
  'ı': 'i',
  'ū': 'u',
  'ú': 'u',
  'û': 'u',
  'ù': 'u',
  'ü': 'u',
  'ḥ': 'h',
  'ḫ': 'h',
  'ṣ': 's',
  'š': 's',
  'ḍ': 'd',
  'ḏ': 'd',
  'ṭ': 't',
  'ṯ': 't',
  'ẓ': 'z',
  'ž': 'z',
  'ġ': 'g',
  'ğ': 'g',
  'ç': 'c',
  'ö': 'o',
  'ō': 'o',
  'ó': 'o',
  'ô': 'o',
  'ē': 'e',
  'é': 'e',
  'è': 'e',
  'ê': 'e',
  'ḳ': 'k',
  'ʿ': '',
  'ʾ': '',
  '’': '',
  "'": '',
  'ʼ': '',
  '‘': '',
  '-': '',
};

String _foldLatin(String s) => [
  for (final r in s.toLowerCase().runes)
    _latinFolds[String.fromCharCode(r)] ?? String.fromCharCode(r),
].join();

/// Whether [name] is what [query] (already trimmed) asks for: its number,
/// its Arabic, how it is read or what it means (in [language] or English).
bool allahNameMatches(AllahName name, String query, String language) {
  if (query.isEmpty) return true;
  if (int.tryParse(query) case final n?) return name.number == n;
  const normalizer = SearchNormalizer();
  final arabic = normalizer.normalizeArabic(query);
  if (arabic.isNotEmpty &&
      normalizer.normalizeArabic(name.arabic).contains(arabic)) {
    return true;
  }
  final q = _foldLatin(query);
  if (q.isEmpty) return false;
  return [
    name.transliterationIn(language),
    name.transliterations['en'],
    name.meaningIn(language),
    name.meanings['en'],
  ].any((t) => t != null && _foldLatin(t).contains(q));
}

class _NamesGrid extends StatelessWidget {
  const _NamesGrid({required this.names, required this.query});

  final List<AllahName> names;
  final String query;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final language = Localizations.localeOf(context).languageCode;
    final shown = [
      for (final n in names)
        if (allahNameMatches(n, query.trim(), language)) n,
    ];
    // Squares, taller as the text grows.
    final scale = MediaQuery.textScalerOf(context).scale(1);
    return CustomScrollView(
      key: const ValueKey('names99-list'),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      slivers: [
        SliverPadding(
          padding: withBarSpace(
            context,
            const EdgeInsets.all(TahfeezSpacing.md),
          ),
          sliver: SliverMainAxisGroup(
            slivers: [
              if (shown.isEmpty)
                SliverToBoxAdapter(
                  child: TahfeezEmptyView(
                    icon: Icons.search_off,
                    message: l10n.searchNoResults(query.trim()),
                  ),
                ),
              SliverGrid.builder(
                gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 180,
                  childAspectRatio: 1 / scale.clamp(1.0, 2.0),
                  crossAxisSpacing: TahfeezSpacing.sm,
                  mainAxisSpacing: TahfeezSpacing.sm,
                ),
                itemCount: shown.length,
                itemBuilder: (context, i) => AllahNameTile(
                  name: shown[i],
                  onTap: () => showAllahName(context, names, shown[i]),
                ),
              ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.only(top: TahfeezSpacing.md),
                  child: Text(
                    l10n.names99Source,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// A name's square: its number, the name in calligraphy, how it is read
/// and what it means.
class AllahNameTile extends StatelessWidget {
  const AllahNameTile({super.key, required this.name, required this.onTap});

  final AllahName name;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final language = Localizations.localeOf(context).languageCode;
    final reading = name.transliterationIn(language);
    final meaning = name.meaningIn(language);
    return TahfeezCard(
      key: ValueKey('names99-${name.number}'),
      padding: const EdgeInsets.all(TahfeezSpacing.smPlus),
      onTap: onTap,
      child: Stack(
        children: [
          PositionedDirectional(top: 0, start: 0, child: _Number(name.number)),
          Column(
            children: [
              const SizedBox(height: TahfeezSpacing.md),
              Expanded(
                child: Center(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: _Calligraphy(name.arabic, size: 38),
                  ),
                ),
              ),
              if (reading != null)
                Text(
                  reading,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: scheme.primary,
                  ),
                ),
              if (meaning != null)
                Text(
                  meaning,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Number extends StatelessWidget {
  const _Number(this.number);

  final int number;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
      padding: const EdgeInsets.symmetric(horizontal: 4),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: scheme.primaryContainer,
        borderRadius: BorderRadius.circular(13),
      ),
      child: Text(
        '$number',
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: scheme.onPrimaryContainer,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

/// [text] in the names' calligraphy, in the theme's primary colour.
class _Calligraphy extends StatelessWidget {
  const _Calligraphy(this.text, {required this.size});

  final String text;
  final double size;

  @override
  Widget build(BuildContext context) => Text(
    text,
    textDirection: TextDirection.rtl,
    textAlign: TextAlign.center,
    maxLines: 1,
    // The calligraphy's own size, whatever the text size setting: the
    // square is scaled to it instead.
    textScaler: TextScaler.noScaling,
    style: TextStyle(
      fontFamily: kNamesCalligraphy,
      fontSize: size,
      height: 1.6,
      color: Theme.of(context).colorScheme.primary,
    ),
  );
}

/// [name] large, in a sheet; the others of [names] a swipe away.
Future<void> showAllahName(
  BuildContext context,
  List<AllahName> names,
  AllahName name,
) => showTahfeezModalBottomSheet<void>(
  context: context,
  builder: (context) =>
      _NameSheet(names: names, initial: names.indexOf(name).clamp(0, 98)),
);

class _NameSheet extends StatefulWidget {
  const _NameSheet({required this.names, required this.initial});

  final List<AllahName> names;
  final int initial;

  @override
  State<_NameSheet> createState() => _NameSheetState();
}

class _NameSheetState extends State<_NameSheet> {
  late final _pages = PageController(initialPage: widget.initial);
  late var _index = widget.initial;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  void _go(int index) => _pages.animateToPage(
    index,
    duration: const Duration(milliseconds: 260),
    curve: Curves.easeOutCubic,
  );

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final count = widget.names.length;
    final scale = MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 2.0);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          height: 330 * scale,
          child: PageView.builder(
            key: const ValueKey('names99-pages'),
            controller: _pages,
            itemCount: count,
            onPageChanged: (i) => setState(() => _index = i),
            itemBuilder: (context, i) => _NamePage(name: widget.names[i]),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(
            TahfeezSpacing.md,
            0,
            TahfeezSpacing.md,
            TahfeezSpacing.md,
          ),
          child: Row(
            children: [
              IconButton(
                key: const ValueKey('names99-previous'),
                tooltip: l10n.commonPrevious,
                onPressed: _index > 0 ? () => _go(_index - 1) : null,
                icon: const Icon(Icons.chevron_left_rounded),
              ),
              Expanded(
                child: Text(
                  l10n.names99Of(widget.names[_index].number),
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.labelLarge,
                ),
              ),
              IconButton(
                key: const ValueKey('names99-next'),
                tooltip: l10n.commonNext,
                onPressed: _index < count - 1 ? () => _go(_index + 1) : null,
                icon: const Icon(Icons.chevron_right_rounded),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _NamePage extends StatelessWidget {
  const _NamePage({required this.name});

  final AllahName name;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final language = Localizations.localeOf(context).languageCode;
    final reading = name.transliterationIn(language);
    final meaning = name.meaningIn(language);
    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: TahfeezSpacing.lg),
      child: Column(
        children: [
          Container(
            margin: const EdgeInsets.symmetric(vertical: TahfeezSpacing.md),
            padding: const EdgeInsets.symmetric(
              horizontal: TahfeezSpacing.lg,
              vertical: TahfeezSpacing.sm,
            ),
            decoration: BoxDecoration(
              color: scheme.primaryContainer.withValues(alpha: 0.45),
              borderRadius: BorderRadius.circular(TahfeezRadii.lg),
            ),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: _Calligraphy(name.arabic, size: 64),
            ),
          ),
          if (reading != null)
            Text(
              reading,
              textAlign: TextAlign.center,
              style: theme.textTheme.headlineSmall?.copyWith(
                color: scheme.primary,
              ),
            ),
          if (meaning != null) ...[
            const SizedBox(height: TahfeezSpacing.sm),
            Text(
              meaning,
              key: ValueKey('names99-meaning-${name.number}'),
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyLarge,
            ),
          ],
        ],
      ),
    );
  }
}
