import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';

import '../core/app_state.dart';
import '../core/models.dart';
import '../features/auth/recovery_codes_screen.dart';
import '../features/auth/splash_screen.dart';
import '../features/auth/welcome_screen.dart';
import '../features/calls/calls_screen.dart';
import '../features/chats/chats_screen.dart';
import '../features/chats/conversation_screen.dart';
import '../features/chats/new_chat_screen.dart';
import '../features/circles/circle_screen.dart';
import '../features/circles/circles_screen.dart';
import '../features/discover/discover_screen.dart';
import '../features/discover/requests_screen.dart';
import '../features/profile/profile_screen.dart';
import '../features/settings/app_lock_screen.dart';
import '../features/settings/permissions_screen.dart';
import '../features/settings/settings_screen.dart';
import '../features/settings/storage_screen.dart';
import '../features/settings/wallpaper_screen.dart';
import '../features/stories/create_story_screen.dart';
import '../features/stories/stories_screen.dart';
import '../features/stories/story_viewer.dart';
import '../design/wallpaper.dart';
import 'shell.dart';
import 'swipe_tabs.dart';

GoRouter buildRouter(AppState state) {
  final marks = TabMarks();
  return GoRouter(
    initialLocation: '/chats',
    refreshListenable: state,
    // A link to a page that does not exist (or no longer does) opens Chats.
    onException: (context, s, router) => router.go('/chats'),
    redirect: (context, s) {
      final loc = s.matchedLocation;
      final atWelcome = loc.startsWith('/welcome');
      switch (state.status) {
        case AuthStatus.unknown:
        case AuthStatus.unreachable:
          return loc == '/splash' ? null : '/splash';
        case AuthStatus.signedOut:
          return atWelcome ? null : '/welcome';
        case AuthStatus.recovery:
          return loc == '/welcome/recover' ? null : '/welcome/recover';
        case AuthStatus.signedIn:
          if (state.pendingRecoveryCodes != null) return loc == '/recovery-codes' ? null : '/recovery-codes';
          if (atWelcome || loc == '/splash' || loc == '/recovery-codes') return '/chats';
          return null;
      }
    },
    routes: [
      GoRoute(path: '/splash', builder: (c, s) => const SplashScreen()),
      GoRoute(
        path: '/welcome',
        pageBuilder: (c, s) => NoTransitionPage<void>(key: s.pageKey, child: const WelcomeScreen()),
        routes: [
          GoRoute(path: 'recover', builder: (c, s) => const RecoverScreen()),
          GoRoute(path: 'setup', builder: (c, s) => const SetupScreen()),
          GoRoute(path: 'create', builder: (c, s) => const CreateAccountScreen()),
        ],
      ),
      GoRoute(
        path: '/intro',
        pageBuilder: (c, s) => CustomTransitionPage<void>(
          key: s.pageKey,
          transitionsBuilder: (context, animation, secondary, child) => FadeTransition(opacity: animation, child: child),
          child: const IntroPreviewScreen(),
        ),
      ),
      GoRoute(path: '/recovery-codes', builder: (c, s) => const RecoveryCodesScreen()),
      // The five sections side by side (swipe between them). Each is built
      // ahead, so the one a swipe reveals is already there.
      StatefulShellRoute(
        builder: (context, routerState, shell) => HomeShell(shell: shell, marks: marks),
        navigatorContainerBuilder: (context, shell, children) =>
            SwipeTabs(shell: shell, marks: marks, backdrop: const ChatWallpaper(underTabBar: true), children: children),
        branches: [
          StatefulShellBranch(preload: true, routes: [GoRoute(path: '/chats', builder: (c, s) => const ChatsScreen())]),
          StatefulShellBranch(preload: true, routes: [GoRoute(path: '/stories', builder: (c, s) => const StoriesScreen())]),
          StatefulShellBranch(preload: true, routes: [GoRoute(path: '/discover', builder: (c, s) => const DiscoverScreen())]),
          StatefulShellBranch(preload: true, routes: [GoRoute(path: '/circles', builder: (c, s) => const CirclesScreen())]),
          StatefulShellBranch(preload: true, routes: [GoRoute(path: '/profile', builder: (c, s) => const ProfileScreen())]),
        ],
      ),
      GoRoute(path: '/chat/:id', builder: (c, s) => ConversationScreen(conversationId: s.pathParameters['id']!)),
      GoRoute(path: '/new-chat', builder: (c, s) => const NewChatScreen()),
      GoRoute(
        path: '/story-view/:index',
        // See-through, so a Story pulled down shows the screen it came from.
        pageBuilder: (c, s) => CustomTransitionPage<void>(
          key: s.pageKey,
          opaque: false,
          transitionDuration: const Duration(milliseconds: 320),
          reverseTransitionDuration: const Duration(milliseconds: 260),
          transitionsBuilder: (context, animation, secondary, child) => FadeTransition(
            opacity: animation,
            child: ScaleTransition(
              scale: Tween<double>(begin: 0.94, end: 1).animate(CurvedAnimation(parent: animation, curve: const Cubic(0.32, 0.72, 0, 1))),
              child: child,
            ),
          ),
          child: StoryViewerScreen(
            groups: s.extra is List<StoryGroup> ? s.extra! as List<StoryGroup> : null,
            startIndex: int.tryParse(s.pathParameters['index'] ?? '') ?? 0,
          ),
        ),
      ),
      GoRoute(path: '/story-new', builder: (c, s) => const CreateStoryScreen()),
      GoRoute(path: '/circle/:id', builder: (c, s) => CircleScreen(circleId: s.pathParameters['id']!)),
      GoRoute(path: '/circle-new', builder: (c, s) => const CreateCircleScreen()),
      GoRoute(path: '/person/:id', builder: (c, s) => ProfileScreen(accountId: s.pathParameters['id'])),
      GoRoute(path: '/u/:handle', builder: (c, s) => ProfileScreen(handle: s.pathParameters['handle'])),
      GoRoute(path: '/requests', builder: (c, s) => const RequestsScreen()),
      GoRoute(path: '/settings', builder: (c, s) => const SettingsScreen()),
      GoRoute(path: '/settings/permissions', builder: (c, s) => const PermissionsScreen()),
      GoRoute(path: '/settings/lock', builder: (c, s) => const AppLockScreen()),
      GoRoute(path: '/settings/storage', builder: (c, s) => const StorageScreen()),
      GoRoute(path: '/settings/wallpaper', builder: (c, s) => const WallpaperScreen()),
      GoRoute(path: '/edit-profile', builder: (c, s) => const EditProfileScreen()),
      GoRoute(path: '/calls', builder: (c, s) => const CallsScreen()),
    ],
  );
}
