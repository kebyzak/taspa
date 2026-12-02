import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'phosphor.dart';
import '../core/backend_config.dart';
import '../core/offline_store.dart';
import '../features/auth/account_page.dart';
import '../features/auth/auth_cubit.dart';
import '../features/catalog/data/catalog_repository.dart';
import '../features/catalog/presentation/catalog_cubit.dart';
import '../features/catalog/presentation/discover_page.dart';
import '../features/catalog/presentation/title_detail_page.dart';
import '../features/library/data/library_repository.dart';
import '../features/library/home_widget.dart';
import '../features/library/presentation/library_page.dart';
import '../features/notifications/inbox_page.dart';
import '../features/notifications/notifications.dart';
import '../features/social/data/social_repository.dart';
import '../features/social/presentation/insights.dart';
import '../features/social/presentation/must_import.dart';
import '../features/social/presentation/people.dart';
import '../features/social/presentation/reviews.dart';
import 'theme.dart';

class TaspaApp extends StatefulWidget {
  const TaspaApp({super.key, required this.client});

  final SupabaseClient client;

  @override
  State<TaspaApp> createState() => _TaspaAppState();
}

class _TaspaAppState extends State<TaspaApp> with WidgetsBindingObserver {
  late final _account = AccountCubit(widget.client, _offline);
  final _offline = OfflineStore();
  late final _catalog = CatalogRepository(widget.client, _offline);
  late final _library = LibraryRepository(widget.client, _offline);
  late final _inbox = InboxRepository(widget.client);
  late final _push = AndroidPush(_inbox);
  late final _social = SocialRepository(widget.client);
  String? _pendingNotice;
  StreamSubscription<Uri>? _links;
  Timer? _syncTimer;
  Timer? _widgetTimer;
  final _widgetTriggers = <StreamSubscription<void>>[];
  String? _cacheOwner;
  late final GoRouter _router = GoRouter(
    initialLocation: '/discover',
    routes: [
      GoRoute(path: '/shows', redirect: (context, state) => '/library'),
      GoRoute(path: '/want', redirect: (context, state) => '/library'),
      GoRoute(path: '/following', redirect: (context, state) => '/feed'),
      StatefulShellRoute.indexedStack(
        builder: (context, state, shell) => _Tabs(shell: shell),
        branches: [
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/discover',
                builder: (context, state) => const DiscoverPage(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/library',
                builder: (context, state) => LibraryTab(
                  movies: state.uri.queryParameters['tab'] == 'movies',
                ),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/feed',
                builder: (context, state) => const FollowingPage(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/profile',
                builder: (context, state) => BlocBuilder<AccountCubit, Account>(
                  builder: (context, account) =>
                      account.phase == AccountPhase.ready
                      ? PersonPage(
                          id: account.userId!,
                          key: ValueKey(account.userId),
                          inTab: true,
                        )
                      : AccountPage(returnTo: state.extra as String?),
                ),
              ),
            ],
          ),
        ],
      ),
      GoRoute(
        path: '/account',
        builder: (context, state) => PageWidth(
          PageWidth.reading,
          child: Scaffold(
            appBar: AppBar(),
            body: AccountPage(returnTo: state.extra as String?),
          ),
        ),
      ),
      GoRoute(
        path: '/help',
        builder: (context, state) =>
            const PageWidth(PageWidth.reading, child: _HelpPage()),
      ),
      GoRoute(
        path: '/import-must',
        builder: (context, state) =>
            const PageWidth(PageWidth.reading, child: MustImportPage()),
      ),
      GoRoute(
        path: '/movies',
        builder: (context, state) => PageWidth(
          PageWidth.wide,
          child: Scaffold(
            appBar: AppBar(title: const Text('Watched movies')),
            body: const LibraryPage(section: LibrarySection.watchedMovies),
          ),
        ),
      ),
      GoRoute(
        path: '/notifications',
        builder: (context, state) => PageWidth(
          PageWidth.reading,
          child: InboxPage(
            initialId: state.uri.queryParameters['notice'],
            key: ValueKey(state.uri.queryParameters['notice']),
          ),
        ),
      ),
      GoRoute(
        path: '/notification-settings',
        builder: (context, state) => const PageWidth(
          PageWidth.reading,
          child: NotificationSettingsPage(),
        ),
      ),
      GoRoute(
        path: '/people',
        builder: (context, state) =>
            const PageWidth(PageWidth.reading, child: PeopleSearchPage()),
      ),
      GoRoute(
        path: '/people/:id/library',
        builder: (context, state) => _viewerPage(
          context,
          PageWidth(
            PageWidth.wide,
            child: PersonLibraryPage(id: state.pathParameters['id']!),
          ),
        ),
      ),
      GoRoute(
        path: '/people/:id',
        builder: (context, state) => _viewerPage(
          context,
          PageWidth(
            PageWidth.wide,
            child: PersonPage(id: state.pathParameters['id']!),
          ),
        ),
      ),
      GoRoute(
        path: '/people/:id/insights',
        builder: (context, state) => _viewerPage(
          context,
          PageWidth(
            PageWidth.profile,
            child: InsightsPage(id: state.pathParameters['id']!),
          ),
        ),
      ),
      GoRoute(
        path: '/people/:id/:list',
        builder: (context, state) => PageWidth(
          PageWidth.reading,
          child: RelationshipPage(
            id: state.pathParameters['id'] == 'me'
                ? _account.state.userId ?? ''
                : state.pathParameters['id']!,
            kind: state.pathParameters['list']!,
          ),
        ),
      ),
      GoRoute(
        path: '/blocked-people',
        builder: (context, state) => PageWidth(
          PageWidth.reading,
          child: RelationshipPage(
            id: _account.state.userId ?? '',
            kind: 'blocked',
          ),
        ),
      ),
      GoRoute(
        path: '/reviews/:id',
        builder: (context, state) => _viewerPage(
          context,
          PageWidth(
            PageWidth.reading,
            child: ReviewDetailPage(id: state.pathParameters['id']!),
          ),
        ),
      ),
      GoRoute(
        path: '/review-list',
        builder: (context, state) => PageWidth(
          PageWidth.reading,
          child: ReviewListPage(
            titleId: state.uri.queryParameters['title'],
            seasonId: state.uri.queryParameters['season'],
            author: state.uri.queryParameters['author'],
          ),
        ),
      ),
      GoRoute(
        path: '/find',
        builder: (context, state) => PageWidth(
          PageWidth.wide,
          child: SearchResultsPage(query: state.uri.queryParameters['q'] ?? ''),
        ),
      ),
      GoRoute(
        path: '/search',
        builder: (context, state) => BlocProvider(
          create: (context) => CatalogCubit(_catalog),
          child: const PageWidth(PageWidth.wide, child: CatalogResultsPage()),
        ),
      ),
      GoRoute(
        path: '/trending/:kind',
        builder: (context, state) {
          final kind = _kind(state.pathParameters['kind']);
          if (kind == null) return const _UnavailableRoute();
          final shelf =
              BrowseShelf.values
                  .where(
                    (value) => value.name == state.uri.queryParameters['shelf'],
                  )
                  .firstOrNull ??
              BrowseShelf.trending;
          final genre = int.tryParse(state.uri.queryParameters['genre'] ?? '');
          return BlocProvider(
            create: (context) =>
                CatalogCubit(_catalog, kind: kind, shelf: shelf, genre: genre)
                  ..load(),
            child: PageWidth(
              PageWidth.wide,
              child: CatalogResultsPage(kind: kind, shelf: shelf),
            ),
          );
        },
      ),
      GoRoute(
        path: '/genres',
        builder: (context, state) =>
            const PageWidth(PageWidth.wide, child: GenrePage()),
      ),
      GoRoute(
        path: '/credits/:id',
        builder: (context, state) {
          final id = int.tryParse(state.pathParameters['id'] ?? '');
          return id == null || id <= 0
              ? const _UnavailableRoute()
              : PageWidth(PageWidth.wide, child: FilmographyPage(id: id));
        },
      ),
      GoRoute(
        path: '/shared-title/:id',
        builder: (context, state) {
          final id = state.pathParameters['id']!;
          return _shareId.hasMatch(id)
              ? TitleDetailPage(titleId: id, key: ValueKey(id))
              : const _UnavailableRoute();
        },
      ),
      GoRoute(
        path: '/titles/:kind/:id',
        builder: (context, state) {
          final kind = _kind(state.pathParameters['kind']);
          final id = int.tryParse(state.pathParameters['id'] ?? '');
          return kind == null || id == null || id <= 0
              ? const _UnavailableRoute()
              : TitleDetailPage(
                  kind: kind,
                  tmdbId: id,
                  key: ValueKey((kind, id)),
                );
        },
      ),
    ],
    errorBuilder: (context, state) => const _UnavailableRoute(),
  );

  MediaKind? _kind(String? value) => switch (value) {
    'movie' => MediaKind.movie,
    'show' => MediaKind.show,
    _ => null,
  };

  static final _shareId = RegExp(
    r'^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$',
    caseSensitive: false,
  );

  Widget _viewerPage(BuildContext context, Widget page) =>
      BlocBuilder<AccountCubit, Account>(
        buildWhen: (before, after) =>
            before.userId != after.userId || before.phase != after.phase,
        builder: (context, account) => KeyedSubtree(
          key: ValueKey((account.userId, account.phase)),
          child: page,
        ),
      );

  void _openLink(Uri link) {
    if (mounted && link.scheme == 'com.taspa.taspa' && link.host == 'library') {
      _router.go('/library');
      return;
    }
    if (!mounted ||
        link.scheme != 'com.taspa.taspa' ||
        link.host != 'share' ||
        link.pathSegments.length != 2) {
      return;
    }
    final [kind, id] = link.pathSegments;
    final tmdb = RegExp(r'^[1-9][0-9]{0,9}$').hasMatch(id);
    if (!tmdb && !_shareId.hasMatch(id)) return;
    final target = switch (kind) {
      'm' when tmdb => '/titles/movie/$id',
      's' when tmdb => '/titles/show/$id',
      'title' when !tmdb => '/shared-title/$id',
      'review' when !tmdb => '/reviews/$id',
      _ => null,
    };
    if (target != null && _router.state.uri.path != target) {
      _router.push(target);
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _syncTimer = Timer.periodic(
      const Duration(seconds: 30),
      (_) => _syncLibrary(),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(_push.attach(_openNotice));
      _syncLibrary();
      _refreshWidget();
      _widgetTriggers.addAll([
        _library.changes.listen((_) => _refreshWidget()),
        _push.changes.listen((_) => _refreshWidget()),
      ]);
      _links = AppLinks().uriLinkStream.listen(
        _openLink,
        onError: (Object _) {},
      );
    });
  }

  void _openNotice(String id) {
    if (!mounted) return;
    if (_account.state.phase != AccountPhase.ready) {
      _pendingNotice = id;
      return;
    }
    _pendingNotice = null;
    final location = Uri(
      path: '/notifications',
      queryParameters: {'notice': id},
    ).toString();
    if (_router.state.uri.path == '/notifications') {
      _router.replace(location);
    } else {
      _router.push(location);
    }
  }

  void _refreshPush() {
    if (_account.state.phase == AccountPhase.ready) {
      unawaited(_push.refreshBinding().catchError((Object _) {}));
    }
  }

  void _refreshWidget() {
    if (!WatchNextWidget.supported) return;
    _widgetTimer?.cancel();
    _widgetTimer = Timer(
      const Duration(seconds: 2),
      () => unawaited(
        WatchNextWidget.refresh(_library).catchError((Object _) {}),
      ),
    );
  }

  void _syncLibrary() {
    final state = _account.state;
    if (state.phase == AccountPhase.ready && state.userId != null) {
      unawaited(_library.sync(state.userId!).catchError((Object _) {}));
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(
        resumeSession().whenComplete(() {
          if (!mounted) return;
          _refreshPush();
          _syncLibrary();
          _refreshWidget();
        }),
      );
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _widgetTimer?.cancel();
    for (final trigger in _widgetTriggers) {
      unawaited(trigger.cancel());
    }
    unawaited(_push.dispose());
    unawaited(_links?.cancel());
    _syncTimer?.cancel();
    unawaited(_library.dispose());
    _router.dispose();
    _account.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MultiRepositoryProvider(
    providers: [
      RepositoryProvider.value(value: _offline),
      RepositoryProvider.value(value: _catalog),
      RepositoryProvider.value(value: _library),
      RepositoryProvider.value(value: _inbox),
      RepositoryProvider.value(value: _push),
      RepositoryProvider.value(value: _social),
    ],
    child: BlocProvider.value(
      value: _account,
      child: BlocListener<AccountCubit, Account>(
        listenWhen: (previous, current) =>
            previous.phase != current.phase ||
            previous.userId != current.userId,
        listener: (context, state) {
          final previous = _cacheOwner;
          if (state.userId != previous) {
            _cacheOwner = state.userId;
            if (previous != null) {
              unawaited(
                _offline.forgetCache(previous).catchError((Object _) {}),
              );
            }
          }
          PaintingBinding.instance.imageCache.clear();
          PaintingBinding.instance.imageCache.clearLiveImages();
          if (state.phase == AccountPhase.recovery &&
              _router.state.uri.path != '/account') {
            _router.push('/account', extra: '/profile');
          }
          _refreshWidget();
          if (state.phase == AccountPhase.ready) {
            _refreshPush();
            _syncLibrary();
            if (_pendingNotice case final id?) _openNotice(id);
          }
        },
        child: MaterialApp.router(
          title: 'Taspa',
          debugShowCheckedModeBanner: false,
          theme: taspaTheme(),
          routerConfig: _router,
          builder: (context, child) => _Frame(router: _router, child: child!),
        ),
      ),
    ),
  );
}

class _Tabs extends StatelessWidget {
  const _Tabs({required this.shell});

  final StatefulNavigationShell shell;

  static const _labels = ['Discover', 'Library', 'Feed', 'Profile'];
  static const _widths = [
    PageWidth.wide,
    PageWidth.wide,
    PageWidth.wide,
    PageWidth.wide,
  ];

  @override
  Widget build(BuildContext context) {
    final tab = shell.currentIndex;
    final wide = isWide(context);
    return PageWidth(
      _widths[tab],
      child: Scaffold(
        appBar: AppBar(
          title: tab == 0 && !wide
              ? SvgPicture.asset(
                  'assets/brand/wordmark_ivory.svg',
                  width: 96,
                  semanticsLabel: 'Taspa',
                )
              : Text(_labels[tab]),
          actions: [
            if (tab == 2)
              IconButton(
                tooltip: 'Find people',
                onPressed: () => context.push('/people'),
                icon: const Icon(PhosphorIconsRegular.userPlus),
              ),
            if (!wide)
              if (context.watch<AccountCubit>().state case Account(
                phase: AccountPhase.ready,
                :final userId,
              ))
                _InboxBell(key: ValueKey(userId)),
            const SizedBox(width: 4),
          ],
        ),
        body: SafeArea(top: false, bottom: false, child: shell),
        bottomNavigationBar: wide
            ? null
            : _TabBar(
                current: tab,
                onTab: (index) =>
                    shell.goBranch(index, initialLocation: index == tab),
                onAdd: () => showSearchSheet(context),
              ),
      ),
    );
  }
}

class _FrameSafeBuilder extends StatefulWidget {
  const _FrameSafeBuilder({required this.listenable, required this.builder});

  final Listenable listenable;
  final TransitionBuilder builder;

  @override
  State<_FrameSafeBuilder> createState() => _FrameSafeBuilderState();
}

class _FrameSafeBuilderState extends State<_FrameSafeBuilder> {
  @override
  void initState() {
    super.initState();
    widget.listenable.addListener(_changed);
  }

  @override
  void dispose() {
    widget.listenable.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    final scheduler = SchedulerBinding.instance;
    scheduler.addPostFrameCallback((_) {
      if (mounted) setState(() {});
    });
    scheduler.ensureVisualUpdate();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, null);
}

String _currentPath(GoRouter router) {
  final matches = router.routerDelegate.currentConfiguration;
  return matches.isEmpty ? '' : matches.uri.path;
}

class _Frame extends StatefulWidget {
  const _Frame({required this.router, required this.child});

  final GoRouter router;
  final Widget child;

  @override
  State<_Frame> createState() => _FrameState();
}

class _FrameState extends State<_Frame> {
  final _searchFocus = FocusNode(debugLabel: 'Top bar search');
  final _pages = GlobalKey(debugLabel: 'Pages');

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_key);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_key);
    _searchFocus.dispose();
    super.dispose();
  }

  bool _key(KeyEvent event) {
    final keyboard = HardwareKeyboard.instance;
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.keyK ||
        !(keyboard.isControlPressed || keyboard.isMetaPressed) ||
        !mounted ||
        !isWide(context)) {
      return false;
    }
    _searchFocus.requestFocus();
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final pages = KeyedSubtree(key: _pages, child: widget.child);
    if (!isWide(context)) return pages;
    final theme = Theme.of(context);
    return ColoredBox(
      color: canvasColor,
      child: Row(
        children: [
          _SideNav(router: widget.router),
          const VerticalDivider(width: 1),
          Expanded(
            child: Column(
              children: [
                InheritedGoRouter(
                  goRouter: widget.router,
                  child: Overlay.wrap(
                    child: _TopBar(router: widget.router, focus: _searchFocus),
                  ),
                ),
                const Divider(height: 1),
                Expanded(
                  child: Theme(
                    data: theme.copyWith(
                      appBarTheme: theme.appBarTheme.copyWith(
                        toolbarHeight: 80,
                        titleTextStyle: theme.appBarTheme.titleTextStyle!
                            .copyWith(fontSize: 30, height: 1.15),
                      ),
                    ),
                    child: pages,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _TopBar extends StatefulWidget {
  const _TopBar({required this.router, required this.focus});

  final GoRouter router;
  final FocusNode focus;

  @override
  State<_TopBar> createState() => _TopBarState();
}

class _TopBarState extends State<_TopBar> {
  final _field = TextEditingController();
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    widget.router.routerDelegate.addListener(_routed);
  }

  @override
  void dispose() {
    widget.router.routerDelegate.removeListener(_routed);
    _debounce?.cancel();
    _field.dispose();
    super.dispose();
  }

  void _routed() {
    if (_currentPath(widget.router) == '/find' || _field.text.isEmpty) return;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (mounted && _currentPath(widget.router) != '/find') _field.clear();
    });
  }

  void _search(String text, {bool now = false}) {
    _debounce?.cancel();
    void open() {
      final query = text.trim();
      final location = Uri(
        path: '/find',
        queryParameters: query.isEmpty ? null : {'q': query},
      ).toString();
      if (_currentPath(widget.router) == '/find') {
        widget.router.replace<void>(location);
      } else {
        widget.router.push<void>(location);
      }
    }

    if (now) {
      open();
    } else {
      _debounce = Timer(const Duration(milliseconds: 300), open);
    }
  }

  @override
  Widget build(BuildContext context) {
    final account = context.watch<AccountCubit>().state;
    return Material(
      color: canvasColor,
      child: SizedBox(
        height: 68,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Row(
            children: [
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 520),
                    child: CallbackShortcuts(
                      bindings: {
                        const SingleActivator(LogicalKeyboardKey.escape): () {
                          _field.clear();
                          widget.focus.unfocus();
                        },
                      },
                      child: TextField(
                        controller: _field,
                        focusNode: widget.focus,
                        textInputAction: TextInputAction.search,
                        onChanged: _search,
                        onSubmitted: (text) => _search(text, now: true),
                        decoration: const InputDecoration(
                          isDense: true,
                          contentPadding: EdgeInsets.symmetric(vertical: 12),
                          prefixIcon: Icon(
                            PhosphorIconsRegular.magnifyingGlass,
                            size: 20,
                          ),
                          hintText: 'Search movies, shows and people',
                          suffixIcon: Padding(
                            padding: EdgeInsets.only(right: 14),
                            child: Align(
                              alignment: Alignment.centerRight,
                              widthFactor: 1,
                              heightFactor: 1,
                              child: Text(
                                'Ctrl K',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: Color(0xff6b7580),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 16),
              if (account case Account(
                phase: AccountPhase.ready,
                :final userId,
                :final handle,
              )) ...[
                _InboxBell(key: ValueKey(userId)),
                const SizedBox(width: 12),
                Semantics(
                  button: true,
                  label: 'Your profile',
                  excludeSemantics: true,
                  child: InkWell(
                    onTap: () => widget.router.go('/profile'),
                    customBorder: const CircleBorder(),
                    child: Padding(
                      padding: const EdgeInsets.all(2),
                      child: Avatar(handle ?? '', size: 36, userId: userId),
                    ),
                  ),
                ),
              ] else
                FilledButton(
                  onPressed: () => widget.router.push('/account'),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(48, 40),
                  ),
                  child: const Text('Sign in'),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SideNav extends StatelessWidget {
  const _SideNav({required this.router});

  final GoRouter router;

  static const _paths = ['/discover', '/library', '/feed', '/profile'];
  static const _shape = RoundedRectangleBorder(
    borderRadius: BorderRadius.all(Radius.circular(12)),
  );

  Widget _item(int index, int current) {
    final (icon, selectedIcon, label) = _TabBar._tabs[index];
    final selected = index == current;
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Semantics(
        button: true,
        selected: selected,
        label: label,
        excludeSemantics: true,
        child: Material(
          color: selected ? selectedColor : Colors.transparent,
          shape: _shape,
          child: InkWell(
            onTap: () => router.go(_paths[index]),
            customBorder: _shape,
            hoverColor: pressedColor,
            child: SizedBox(
              height: 48,
              child: Row(
                children: [
                  const SizedBox(width: 14),
                  Icon(
                    selected ? selectedIcon : icon,
                    size: 22,
                    color: selected ? coralColor : mutedColor,
                  ),
                  const SizedBox(width: 14),
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: selected ? inkColor : mutedColor,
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

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 240,
    child: Material(
      color: canvasColor,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        child: _FrameSafeBuilder(
          listenable: router.routerDelegate,
          builder: (context, _) {
            final current = _paths.indexWhere(_currentPath(router).startsWith);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  height: 68,
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Padding(
                      padding: const EdgeInsets.only(left: 14),
                      child: InkWell(
                        onTap: () => router.go('/discover'),
                        child: SvgPicture.asset(
                          'assets/brand/wordmark_ivory.svg',
                          width: 100,
                          semanticsLabel: 'Taspa, go to Discover',
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                for (var i = 0; i < _paths.length; i++) _item(i, current),
                const Spacer(),
                TextButton(
                  onPressed: () => router.push('/help'),
                  style: TextButton.styleFrom(
                    foregroundColor: mutedColor,
                    alignment: Alignment.centerLeft,
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                  ),
                  child: const Text('About Taspa'),
                ),
              ],
            );
          },
        ),
      ),
    ),
  );
}

class _InboxBell extends StatefulWidget {
  const _InboxBell({super.key});

  @override
  State<_InboxBell> createState() => _InboxBellState();
}

class _InboxBellState extends State<_InboxBell> with WidgetsBindingObserver {
  int _unread = 0;
  late final StreamSubscription<void> _pushes;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _pushes = context.read<AndroidPush>().changes.listen((_) => _load());
    _load();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _pushes.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final unread = await context.read<InboxRepository>().unread();
      if (mounted) setState(() => _unread = unread);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: _unread == 0 ? 'Notifications' : 'Notifications, $_unread unread',
    onPressed: () async {
      await context.push('/notifications');
      _load();
    },
    icon: Badge.count(
      count: _unread,
      isLabelVisible: _unread > 0,
      backgroundColor: const Color(0xffff3b30),
      textColor: Colors.white,
      child: const Icon(PhosphorIconsRegular.bell),
    ),
  );
}

class _TabBar extends StatelessWidget {
  const _TabBar({
    required this.current,
    required this.onTab,
    required this.onAdd,
  });

  final int current;
  final ValueChanged<int> onTab;
  final VoidCallback onAdd;

  static const _tabs = [
    (PhosphorIconsRegular.compass, PhosphorIconsFill.compass, 'Discover'),
    (PhosphorIconsRegular.filmStrip, PhosphorIconsFill.filmStrip, 'Library'),
    (PhosphorIconsRegular.lightning, PhosphorIconsFill.lightning, 'Feed'),
    (PhosphorIconsRegular.user, PhosphorIconsFill.user, 'Profile'),
  ];

  Widget _tab(int index) {
    final (icon, selectedIcon, label) = _tabs[index];
    final selected = index == current;
    final color = selected ? inkColor : mutedColor;
    return Expanded(
      child: Semantics(
        button: true,
        selected: selected,
        label: label,
        excludeSemantics: true,
        child: InkResponse(
          onTap: () => onTab(index),
          splashFactory: NoSplash.splashFactory,
          highlightColor: Colors.transparent,
          child: SizedBox(
            height: 64,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  selected ? selectedIcon : icon,
                  size: 24,
                  color: selected ? coralColor : color,
                ),
                const SizedBox(height: 4),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    color: color,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: const BoxDecoration(
      color: surfaceColor,
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    child: SafeArea(
      top: false,
      minimum: const EdgeInsets.only(bottom: 4),
      child: Container(
        height: 72,
        padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
        child: Row(
          children: [
            _tab(0),
            _tab(1),
            Expanded(
              child: Center(
                child: Semantics(
                  button: true,
                  label: 'Search and add a title',
                  excludeSemantics: true,
                  child: Material(
                    color: coralColor,
                    shape: const CircleBorder(),
                    child: InkWell(
                      onTap: onAdd,
                      customBorder: const CircleBorder(),
                      splashFactory: NoSplash.splashFactory,
                      highlightColor: Colors.transparent,
                      child: const SizedBox(
                        width: 44,
                        height: 44,
                        child: Icon(
                          PhosphorIconsBold.plus,
                          color: onCoralColor,
                          size: 24,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            _tab(2),
            _tab(3),
          ],
        ),
      ),
    ),
  );
}

class _HelpPage extends StatelessWidget {
  const _HelpPage();

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('About Taspa')),
    body: ListView(
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 32),
      children: [
        Text(
          'Your film and TV diary',
          style: Theme.of(context).textTheme.headlineSmall,
        ),
        const SizedBox(height: 24),
        for (final (icon, text) in const [
          (
            PhosphorIconsRegular.checkCircle,
            'Log movies and rewatches with or without a date.',
          ),
          (
            PhosphorIconsRegular.bookmarkSimple,
            'Save titles to Want for later.',
          ),
          (
            PhosphorIconsRegular.playCircle,
            'Continue Watching shows the next episode — one tap to mark it.',
          ),
          (
            PhosphorIconsRegular.users,
            'Follow friends. You choose who sees your library, ratings and reviews.',
          ),
        ])
          Padding(
            padding: const EdgeInsets.only(bottom: 20),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(icon, size: 22, color: coralColor),
                const SizedBox(width: 16),
                Expanded(
                  child: Text(text, style: const TextStyle(height: 1.45)),
                ),
              ],
            ),
          ),
        const SizedBox(height: 16),
        Text(
          'Catalog data and imagery from TMDB. This product uses the TMDB API but is not endorsed or certified by TMDB.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    ),
  );
}

class _UnavailableRoute extends StatelessWidget {
  const _UnavailableRoute();

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(),
    body: Center(
      child: TextButton(
        onPressed: () => context.go('/discover'),
        child: const Text('Back to Taspa'),
      ),
    ),
  );
}
