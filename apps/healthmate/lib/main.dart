import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'core/database/providers.dart';
import 'core/services/app_update_service.dart';
import 'features/ai_export/ai_export_page.dart';
import 'features/onboarding/onboarding_page.dart';
import 'features/profile/profile_page.dart';
import 'features/settings/settings_page.dart';
import 'features/splash/splash_page.dart';
import 'features/timeline/timeline_page.dart';
import 'shared/theme/app_theme.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(
    const ProviderScope(
      child: HealthMateApp(),
    ),
  );
}

class HealthMateApp extends ConsumerWidget {
  const HealthMateApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(appStringsProvider);
    final fontSizePref = ref.watch(fontSizeProvider);
    final themePref = ref.watch(themeModeProvider);
    final scale = switch (fontSizePref) {
      FontSizePreference.standard => 1.0,
      FontSizePreference.large => 1.2,
      FontSizePreference.huge => 1.4,
    };

    return MaterialApp(
      title: s.appTitle,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: themePref.themeMode,
      debugShowCheckedModeBanner: false,
      builder: (context, child) {
        final mediaQuery = MediaQuery.of(context);
        return MediaQuery(
          data: mediaQuery.copyWith(
            textScaler: TextScaler.linear(scale),
          ),
          child: child ?? const SizedBox.shrink(),
        );
      },
      initialRoute: '/splash',
      routes: {
        '/splash': (_) => const SplashPage(),
        '/onboarding': (_) => const OnboardingPage(),
        '/home': (_) => const MainShell(),
      },
    );
  }
}

/// 主界面壳（底部导航：记录 / 档案 / AI / 设置）
class MainShell extends ConsumerStatefulWidget {
  const MainShell({super.key});

  @override
  ConsumerState<MainShell> createState() => _MainShellState();
}

class _MainShellState extends ConsumerState<MainShell> {
  int _currentIndex = 0;

  final List<Widget> _pages = const [
    TimelinePage(),
    ProfilePage(),
    AiExportPage(),
    SettingsPage(),
  ];

  @override
  void initState() {
    super.initState();
    Future.microtask(() {
      ref.read(aiConfigProvider.notifier).ensureLoaded();
      ref.read(skipExternalAiGuideProvider);
      ref.read(languageProvider);
      ref.read(themeModeProvider);
      _checkAppUpdateSilently();
    });
  }

  Future<void> _checkAppUpdateSilently() async {
    final prefs = ref.read(appPrefsStoreProvider);
    final service = AppUpdateService(
      readPref: prefs.read,
      writePref: prefs.write,
    );
    final release = await service.checkForAutoUpdate();
    if (release == null || !mounted) return;
    await showAppUpdateDialog(
      context,
      release,
      isEnglish: ref.read(appStringsProvider).isEnglish,
      service: service,
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(appStringsProvider);

    return Scaffold(
      body: IndexedStack(
        index: _currentIndex,
        children: _pages,
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _currentIndex,
        onDestinationSelected: (i) => setState(() => _currentIndex = i),
        destinations: [
          NavigationDestination(
            icon: const Icon(Icons.timeline_outlined),
            selectedIcon: const Icon(Icons.timeline),
            label: s.recordsTab,
          ),
          NavigationDestination(
            icon: const Icon(Icons.person_outline),
            selectedIcon: const Icon(Icons.person),
            label: s.profileTab,
          ),
          NavigationDestination(
            icon: const Icon(Icons.auto_awesome_outlined),
            selectedIcon: const Icon(Icons.auto_awesome),
            label: s.aiTab,
          ),
          NavigationDestination(
            icon: const Icon(Icons.settings_outlined),
            selectedIcon: const Icon(Icons.settings),
            label: s.settingsTab,
          ),
        ],
      ),
    );
  }
}
