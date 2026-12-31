import 'package:material_ui/material_ui.dart';

import 'core/network/community_api.dart';
import 'core/network/community_public.dart';
import 'core/network/community_session.dart';
import 'core/storage/local_store.dart';
import 'core/storage/settings_controller.dart';
import 'core/theme/noctwave_theme.dart';
import 'features/community.dart';
import 'features/community_account.dart';
import 'features/devices/devices_page.dart';
import 'features/lock/lock_screen.dart';
import 'features/profile/profile_page.dart';

/// Корневая навигация, тема под систему,
/// блокировка входа при заданном PIN/биометрии.
class NoctwaveApp extends StatelessWidget {
  const NoctwaveApp({super.key, required this.store});

  final LocalStore store;

  @override
  Widget build(BuildContext context) {
    final controller = SettingsController(store);
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final s = controller.settings;
        final accent = Color(s.accentColorValue);
        final themeMode = switch (s.themeMode) {
          'dark' => ThemeMode.dark,
          'light' => ThemeMode.light,
          _ => ThemeMode.system,
        };
        return MaterialApp(
          title: 'Noctwave',
          builder: (context, child) => GestureDetector(
            behavior: HitTestBehavior.translucent,
            onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
            child: child,
          ),
          debugShowCheckedModeBanner: false,
          themeMode: themeMode,
          theme: buildNoctwaveTheme(
            colors: NoctwaveColors.light,
            accent: accent,
          ),
          darkTheme: buildNoctwaveTheme(
            colors: NoctwaveColors.dark,
            accent: accent,
          ),
          home: _LockGate(
            controller: controller,
            child: RootShell(controller: controller),
          ),
        );
      },
    );
  }
}

/// Обёртка блокировки: показывает LockScreen, пока вход не подтверждён.
class _LockGate extends StatefulWidget {
  const _LockGate({required this.controller, required this.child});

  final SettingsController controller;
  final Widget child;

  @override
  State<_LockGate> createState() => _LockGateState();
}

class _LockGateState extends State<_LockGate> {
  bool _unlocked = false;

  bool get _needsLock {
    final s = widget.controller.settings;
    return s.appPinHash != null || s.biometricUnlock;
  }

  @override
  Widget build(BuildContext context) {
    if (!_needsLock || _unlocked) return widget.child;
    return LockScreen(
      settings: widget.controller.settings,
      onUnlocked: () => setState(() => _unlocked = true),
    );
  }
}

class RootShell extends StatefulWidget {
  const RootShell({super.key, required this.controller});

  final SettingsController controller;

  @override
  State<RootShell> createState() => _RootShellState();
}

class _RootShellState extends State<RootShell> {
  int _index = 0;
  static const preview = bool.fromEnvironment('COMMUNITY_PREVIEW');
  static const guestKey = String.fromEnvironment(
    'COMMUNITY_PUBLISHABLE_KEY',
    defaultValue: communityPublicKey,
  );
  static const showCommunity = preview || guestKey != '';
  late final guest = preview ? null : CommunityApi(guestKey);
  bool opened = false;
  String? nick;
  final session = CommunitySession();
  bool editing = false;

  @override
  void initState() {
    super.initState();
    if (showCommunity && !preview) {
      session.addListener(_changed);
      session.restore();
    }
  }

  void _changed() => setState(() => nick = session.nick);
  @override
  void dispose() {
    session.dispose();
    super.dispose();
  }

  Future<void> account() async {
    if (!preview) {
      if (editing) return;
      editing = true;
      try {
        await manageCommunityAccount(context, session);
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text(CommunityError.describe(e))));
        }
      } finally {
        editing = false;
      }
      return;
    }
    final result = await editCommunityAccount(context, nick);
    if (mounted && result != null) {
      setState(() => nick = result.isEmpty ? null : result);
    }
  }

  List<Widget> get _pages => <Widget>[
    DevicesPage(store: widget.controller.store),
    if (showCommunity)
      opened
          ? CommunityPage(
              nick: nick,
              account: account,
              guest: guest,
              session: preview ? null : session,
              store: widget.controller.store,
            )
          : const SizedBox.shrink(),
    ProfilePage(
      controller: widget.controller,
      community: showCommunity
          ? ListTile(
              leading: const Icon(Icons.groups_rounded),
              title: Text(nick == null ? 'Подключить сообщество' : '@$nick'),
              subtitle: Text(
                !preview
                    ? (nick == null
                          ? 'Вход через Telegram'
                          : 'Сообщество · профиль и публикации')
                    : nick == null
                    ? 'Демо · вход через Telegram'
                    : 'Сообщество · демо-профиль',
              ),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: account,
            )
          : null,
    ),
  ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: IndexedStack(index: _index, children: _pages),
      bottomNavigationBar: ClipRRect(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
        child: NavigationBar(
          selectedIndex: _index,
          onDestinationSelected: (i) => setState(() {
            _index = i;
            if (i == 1) opened = true;
          }),
          destinations: const <NavigationDestination>[
            NavigationDestination(
              icon: Icon(Icons.graphic_eq_rounded),
              selectedIcon: Icon(Icons.graphic_eq_rounded),
              label: 'Устройства',
            ),
            if (showCommunity)
              NavigationDestination(
                icon: Icon(Icons.groups_outlined),
                selectedIcon: Icon(Icons.groups_rounded),
                label: 'Сообщество',
              ),
            NavigationDestination(
              icon: Icon(Icons.person_outline_rounded),
              selectedIcon: Icon(Icons.person_rounded),
              label: 'Профиль',
            ),
          ],
        ),
      ),
    );
  }
}
