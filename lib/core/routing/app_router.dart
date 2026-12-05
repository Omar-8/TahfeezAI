import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../app/foundation_demo_screen.dart';
import '../../app/shell/app_shell.dart';
import '../../features/bookmarks/presentation/bookmarks_screen.dart';
import '../../features/home/presentation/home_screen.dart';
import '../../features/memorize/presentation/memorize_screen.dart';
import '../../features/athkar/presentation/athkar_category_screen.dart';
import '../../features/habits/presentation/habit_catalog_screen.dart';
import '../../features/habits/presentation/habit_counter_screen.dart';
import '../../features/habits/presentation/habit_detail_screen.dart';
import '../../features/habits/presentation/habit_template_screen.dart';
import '../../features/habits/presentation/habits_screen.dart';
import '../../features/home/presentation/hijri_calendar_screen.dart';
import '../../features/names99/presentation/allah_names_screen.dart';
import '../../features/prayer/presentation/prayer_screen.dart';
import '../../features/athkar/presentation/athkar_look.dart';
import '../../features/athkar/presentation/athkar_screen.dart';
import '../../features/duas/domain/duas.dart';
import '../../features/duas/presentation/duas_screen.dart';
import '../../features/qibla/presentation/qibla_screen.dart';
import '../../features/quran/presentation/quran_index_screen.dart';
import '../../features/search/presentation/search_screen.dart';
import '../../features/settings/presentation/about_screen.dart';
import '../../features/settings/presentation/settings_screen.dart';
import '../theme/components/tahfeez_bottom_sheet.dart'
    show TahfeezPopupObserver;
import '../theme/gallery/component_gallery_screen.dart';
import '../../quran/application/recent_quran_location.dart';
import '../../quran/domain/quran_location_path.dart';
import '../storage/storage_providers.dart';
import 'app_routes.dart';
import 'last_screen.dart';
import 'quran_location_routing.dart';
import 'tahfeez_page.dart';

export 'app_routes.dart';

part 'app_router.g.dart';

@Riverpod(keepAlive: true)
GoRouter appRouter(Ref ref) {
  final router = GoRouter(
    navigatorKey: rootNavigatorKey,
    // Sheets and dialogs over the page: see TahfeezModalSheetActivity.
    observers: [TahfeezPopupObserver()],
    // Where the app was when it last closed (or was closed by the phone
    // in the background), else Home.
    initialLocation: ref.read(restoredScreenProvider) ?? AppRoutes.home,
    // A home-screen widget's link (tahfeezwidget://open?route=…), handed to
    // the router as the app opens: Home — the widget's own screen is opened
    // over it (HomeWidgetsPublisher), not an error page first.
    redirect: (context, state) =>
        state.uri.scheme == 'tahfeezwidget' ||
            state.uri.queryParameters.containsKey('homeWidget') ||
            state.uri.path == '/open' ||
            // A widget's link as Android hands it to the router at a cold
            // start ("/?route=/duas"): Home, the widget's screen then
            // pushed over it (a red "no routes" flashed before, 2026-11-23).
            (state.uri.path == '/' &&
                state.uri.queryParameters.containsKey('route'))
        ? AppRoutes.home
        : null,
    routes: [
      StatefulShellRoute(
        // The tabs cross-fade (as indexedStack's, each kept alive, the
        // hidden ones' tickers off).
        navigatorContainerBuilder: (context, navigationShell, children) =>
            FadingBranches(
              index: navigationShell.currentIndex,
              children: children,
            ),
        builder: (context, state, navigationShell) => AppShell(
          navigationShell: navigationShell,
          // The shell needs the *active* branch's location (see
          // `fullBleedContentProvider` on why it may only honor a spread's
          // width request while the Quran branch is on screen).
          // The topmost screen's, a pushed one (a Mushaf opened from Home)
          // included.
          currentLocation: GoRouter.of(context).state.uri.path,
        ),
        branches: [
          StatefulShellBranch(
            // (Menus open in a tab's own navigator.)
            observers: [TahfeezPopupObserver()],
            routes: [
              GoRoute(
                path: AppRoutes.home,
                builder: (context, state) => const HomeScreen(),
                // What Home opens stays in Home's tab: back returns to it.
                routes: quranLocationRoutes(),
              ),
            ],
          ),
          StatefulShellBranch(
            // (Menus open in a tab's own navigator.)
            observers: [TahfeezPopupObserver()],
            routes: [
              GoRoute(
                path: AppRoutes.quran,
                builder: (context, state) => const QuranIndexScreen(),
                routes: [
                  ...quranLocationRoutes(),
                  GoRoute(
                    path: 'search',
                    builder: (context, state) => const SearchScreen(),
                  ),
                  GoRoute(
                    path: 'bookmarks',
                    pageBuilder: (context, state) =>
                        tahfeezPage(state, const BookmarksScreen()),
                  ),
                ],
              ),
            ],
          ),
          StatefulShellBranch(
            // (Menus open in a tab's own navigator.)
            observers: [TahfeezPopupObserver()],
            routes: [
              GoRoute(
                path: AppRoutes.memorize,
                builder: (context, state) => MemorizeScreen(
                  tab: state.uri.queryParameters['tab'] == 'progress'
                      ? MemorizeTab.progress
                      : MemorizeTab.plan,
                ),
                routes: [
                  ...quranLocationRoutes(),
                  // The progress, once its own page: its tab now.
                  GoRoute(
                    path: 'progress',
                    redirect: (context, state) =>
                        '${AppRoutes.memorize}?tab=progress',
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
      // Over the tabs, from the side menu (owner, 2026-11-20): back returns
      // to the tab they were opened from.
      GoRoute(
        path: AppRoutes.settings,
        pageBuilder: (context, state) =>
            tahfeezPage(state, const SettingsScreen()),
        routes: [
          GoRoute(
            path: 'about',
            pageBuilder: (context, state) =>
                tahfeezPage(state, const AboutScreen()),
          ),
        ],
      ),
      GoRoute(
        path: AppRoutes.qibla,
        pageBuilder: (context, state) =>
            tahfeezPage(state, const QiblaScreen()),
      ),
      // Prayer times (owner, 2026-11-21: the side menu and Home).
      GoRoute(
        path: AppRoutes.prayer,
        pageBuilder: (context, state) =>
            tahfeezPage(state, const PrayerScreen()),
      ),
      // The Hijri calendar (owner, 2026-11-21: from Home's date).
      GoRoute(
        path: AppRoutes.hijriCalendar,
        pageBuilder: (context, state) =>
            tahfeezPage(state, const HijriCalendarScreen()),
      ),
      // The 99 names of Allah (owner, 2026-11-30: from the side menu).
      GoRoute(
        path: AppRoutes.allahNames,
        pageBuilder: (context, state) =>
            tahfeezPage(state, const AllahNamesScreen()),
      ),
      // Habits (owner, 2026-11-21): today's and their progress; adding
      // one (ready-made, or one's own); one habit; a wird counted.
      GoRoute(
        path: AppRoutes.habits,
        pageBuilder: (context, state) =>
            tahfeezPage(state, const HabitsScreen()),
        routes: [
          // (Before ':id': "add" and "new" are no habit's id.)
          GoRoute(
            path: 'add',
            pageBuilder: (context, state) =>
                tahfeezPage(state, const HabitCatalogScreen()),
          ),
          GoRoute(
            path: 'new',
            pageBuilder: (context, state) =>
                tahfeezPage(state, const HabitNewScreen()),
          ),
          GoRoute(
            path: 'template/:template',
            pageBuilder: (context, state) => tahfeezPage(
              state,
              HabitTemplateScreen(id: state.pathParameters['template']!),
            ),
          ),
          GoRoute(
            path: ':id',
            pageBuilder: (context, state) => tahfeezPage(
              state,
              HabitDetailScreen(id: state.pathParameters['id']!),
            ),
            routes: [
              GoRoute(
                path: 'count',
                pageBuilder: (context, state) => tahfeezPage(
                  state,
                  HabitCounterScreen(
                    id: state.pathParameters['id']!,
                    day: state.uri.queryParameters['day'] ?? '',
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
      // Athkar (owner, 2026-11-21): its chapters; one chapter (its athkar
      // as tiles); its athkar one after another, from one (`?at=`).
      GoRoute(
        path: AppRoutes.athkar,
        pageBuilder: (context, state) =>
            tahfeezPage(state, const AthkarScreen()),
        routes: [
          // (Before ':id': "section" is not a chapter's number.)
          GoRoute(
            path: 'section/:name',
            pageBuilder: (context, state) => tahfeezPage(
              state,
              AthkarSectionScreen(
                group: AthkarGroup.values.firstWhere(
                  (g) => g.name == state.pathParameters['name'],
                  orElse: () => AthkarGroup.daily,
                ),
              ),
            ),
          ),
          GoRoute(
            path: ':id',
            pageBuilder: (context, state) => tahfeezPage(
              state,
              AthkarCategoryScreen(
                categoryId: int.tryParse(state.pathParameters['id']!) ?? 0,
              ),
            ),
            routes: [
              GoRoute(
                path: 'read',
                pageBuilder: (context, state) => tahfeezPage(
                  state,
                  AthkarReaderScreen(
                    categoryId: int.tryParse(state.pathParameters['id']!) ?? 0,
                    start:
                        int.tryParse(state.uri.queryParameters['at'] ?? '') ??
                        0,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
      // Duas (owner, 2026-11-23): its sections; one section's duas.
      GoRoute(
        path: AppRoutes.duas,
        pageBuilder: (context, state) => tahfeezPage(state, const DuasScreen()),
        routes: [
          GoRoute(
            path: 'hadith/:book/:number',
            pageBuilder: (context, state) => tahfeezPage(
              state,
              HadithDuaScreen(
                book: state.pathParameters['book']!,
                number: state.pathParameters['number']!,
              ),
            ),
          ),
          GoRoute(
            path: ':group',
            pageBuilder: (context, state) => tahfeezPage(
              state,
              DuaGroupScreen(
                group: DuaGroup.values.firstWhere(
                  (g) => g.name == state.pathParameters['group'],
                  orElse: () => DuaGroup.health,
                ),
              ),
            ),
          ),
        ],
      ),
      GoRoute(
        path: AppRoutes.debugFoundation,
        builder: (context, state) => const FoundationDemoScreen(),
      ),
      GoRoute(
        path: AppRoutes.debugGallery,
        builder: (context, state) => const ComponentGalleryScreen(),
      ),
    ],
  );
  // Any navigation (a tab, a screen opened or closed) puts the keyboard
  // away: a field left focused would otherwise bring it back each time its
  // screen is shown again (the Quran tab's search).
  void unfocus() => FocusManager.instance.primaryFocus?.unfocus();
  router.routerDelegate.addListener(unfocus);
  // The screen saved as it changes (last_screen.dart) — in the reader, the
  // place being read (its page, as the reader records it), not the place
  // it was opened at.
  final storage = ref.read(browserStorageProvider);
  String? saved;
  void save(String location) {
    if (location == saved || !restorableScreen(location)) return;
    saved = location;
    unawaited(storage.setString(lastScreenKey, location).catchError((_) {}));
  }

  String current() => router.routerDelegate.currentConfiguration.uri.toString();
  void screenChanged() => save(current());
  router.routerDelegate.addListener(screenChanged);
  ref.listen(recentQuranLocationControllerProvider, (_, place) {
    final now = current();
    if (place == null || !isQuranLocationPath(now)) return;
    save('/${Uri.parse(now).pathSegments.first}/${quranLocationPath(place)}');
  });
  ref.onDispose(() {
    router.routerDelegate.removeListener(unfocus);
    router.routerDelegate.removeListener(screenChanged);
    // Released with its scope (the app keeps it for good; a test's scope
    // ends, and a router left registered with the binding would hold all
    // it reached).
    router.dispose();
  });
  return router;
}

/// The shell's tabs, each kept alive: the one shown fades in (160 ms), the
/// one before hidden at once. Only the shown one's tickers run
/// — a Mushaf in another tab knows it is out of sight.
class FadingBranches extends StatefulWidget {
  const FadingBranches({
    super.key,
    required this.index,
    required this.children,
  });

  final int index;
  final List<Widget> children;

  @override
  State<FadingBranches> createState() => _FadingBranchesState();
}

class _FadingBranchesState extends State<FadingBranches>
    with SingleTickerProviderStateMixin {
  late final _fade = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 160),
    value: 1,
  );
  late final _opacity = CurvedAnimation(parent: _fade, curve: Curves.easeOut);

  @override
  void didUpdateWidget(FadingBranches old) {
    super.didUpdateWidget(old);
    if (old.index == widget.index) return;
    // The phone's "remove animations": straight to the tab.
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
      _fade.value = 1;
    } else {
      _fade.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _opacity.dispose();
    _fade.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final index = widget.index;
    // The one shown last (on top); each keyed, so moving it keeps it.
    final order = [
      for (var i = 0; i < widget.children.length; i++)
        if (i != index) i,
      index,
    ];
    return Stack(
      fit: StackFit.expand,
      children: [
        for (final i in order)
          KeyedSubtree(
            key: ValueKey(i),
            // The tab left hidden at once: two screens drawn through each
            // other (their see-through skies) read as a glitch — the new one
            // simply fades in on the page.
            child: Offstage(
              offstage: i != index,
              child: TickerMode(
                enabled: i == index,
                // Always wrapped (the same tree shown or not, so nothing
                // is rebuilt), only the shown one's opacity moving.
                child: FadeTransition(
                  opacity: i == index ? _opacity : kAlwaysCompleteAnimation,
                  child: widget.children[i],
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// The app's root navigator (prompts shown above every screen).
final rootNavigatorKey = GlobalKey<NavigatorState>();
