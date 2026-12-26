import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../features/dashboard/presentation/dashboard_page.dart';
import '../features/files/presentation/files_page.dart';
import '../features/logs/presentation/logs_page.dart';
import '../features/onboarding/application/rootfs_controller.dart';
import '../features/settings/application/settings_controller.dart';
import '../features/settings/presentation/settings_page.dart';
import '../features/splash/presentation/splash_screen.dart';
import '../widgets/glass/glass.dart';
import 'app_lifecycle.dart';
import 'home_tab.dart';
import 'theme.dart';

class GlassWebApp extends ConsumerStatefulWidget {
  const GlassWebApp({super.key});

  @override
  ConsumerState<GlassWebApp> createState() => _GlassWebAppState();
}

class _GlassWebAppState extends ConsumerState<GlassWebApp>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Pause stats polling, log flushes and animations in the background so that
    // switching back from recents is smooth.
    ref
        .read(appResumedProvider.notifier)
        .set(state == AppLifecycleState.resumed);
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider);
    final mode = settings.asData?.value.themeMode ?? 'dark';
    final themeMode = switch (mode) {
      'light' => ThemeMode.light,
      'system' => ThemeMode.system,
      _ => ThemeMode.dark,
    };
    return MaterialApp(
      title: 'GlassWeb',
      debugShowCheckedModeBanner: false,
      theme: buildGlassTheme(Brightness.light),
      darkTheme: buildGlassTheme(Brightness.dark),
      themeMode: themeMode,
      // Dark backdrop behind every route so no bright frame can flash while the
      // first screen (or any route transition) is being built.
      builder: (context, child) => ColoredBox(
        color: const Color(0xFF0B1026),
        child: child ?? const SizedBox.shrink(),
      ),
      home: const AppGate(),
    );
  }
}

/// Decides what to show on launch: the animated splash (kept up while the
/// bundled data rootfs installs on first launch), the home shell once the
/// rootfs is ready, or a retry screen if the bundled install fails.
class AppGate extends ConsumerStatefulWidget {
  const AppGate({super.key});

  @override
  ConsumerState<AppGate> createState() => _AppGateState();
}

class _AppGateState extends ConsumerState<AppGate> {
  bool _introDone = false;
  Timer? _introTimer;
  bool _bootStarted = false;
  bool _bundledMissing = false;

  @override
  void initState() {
    super.initState();
    // The animated intro plays while the bundled rootfs installs in the background.
    _introTimer = Timer(SplashScreen.introDuration, () {
      if (mounted) setState(() => _introDone = true);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _bootstrap();
    });
  }

  @override
  void dispose() {
    _introTimer?.cancel();
    super.dispose();
  }

  Future<void> _bootstrap() async {
    if (_bootStarted) return;
    _bootStarted = true;
    final started = await ref.read(rootfsProvider.notifier).prepareBundled();
    if (!started && mounted) {
      setState(() => _bundledMissing = true);
    }
  }

  void _retry() {
    _bootStarted = false;
    _bundledMissing = false;
    _bootstrap();
  }

  @override
  Widget build(BuildContext context) {
    final rootfs = ref.watch(rootfsProvider);
    // Warm up settings so the shell and first-run install share the saved prefs.
    ref.watch(settingsProvider);

    if (!_introDone) return const SplashScreen();

    if (rootfs.installed) return const HomeShell();

    final progress = rootfs.progress;
    final installing = rootfs.installing || (progress?.isRunning ?? false);

    // First launch: install the data rootfs bundled in the APK silently.
    if (!_bootStarted && !installing) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _bootstrap();
      });
    }

    if (!installing && rootfs.error != null) {
      return _StartupError(message: rootfs.error!, onRetry: _retry);
    }
    if (!installing && _bundledMissing) {
      return _StartupError(message: '未找到内置运行环境数据', onRetry: _retry);
    }
    // Still installing: keep the animated splash (its orbit keeps moving) so
    // there is only one continuous launch animation, not splash + spinner page.
    return const SplashScreen();
  }
}

class _StartupError extends StatelessWidget {
  const _StartupError({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return GlassBackground(
      animate: false,
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: SafeArea(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: GlassCard(
                padding: const EdgeInsets.all(22),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.error_outline_rounded,
                      size: 34,
                      color: GlassColors.red,
                    ),
                    const SizedBox(height: 12),
                    const Text(
                      '运行环境初始化失败',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      message,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 13.5,
                        height: 1.5,
                        color: Theme.of(context).colorScheme.onSurface
                            .withValues(alpha: 0.75),
                      ),
                    ),
                    const SizedBox(height: 18),
                    GlassButton(
                      label: '重试',
                      icon: Icons.refresh_rounded,
                      style: GlassButtonStyle.primary,
                      compact: true,
                      onPressed: onRetry,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class HomeShell extends ConsumerWidget {
  const HomeShell({super.key});

  static const _destinations = [
    GlassNavDestination(
      icon: Icons.dashboard_outlined,
      activeIcon: Icons.dashboard_rounded,
      label: '仪表盘',
    ),
    GlassNavDestination(
      icon: Icons.folder_outlined,
      activeIcon: Icons.folder_rounded,
      label: '文件',
    ),
    GlassNavDestination(
      icon: Icons.terminal_outlined,
      activeIcon: Icons.terminal_rounded,
      label: '日志',
    ),
    GlassNavDestination(
      icon: Icons.settings_outlined,
      activeIcon: Icons.settings_rounded,
      label: '设置',
    ),
  ];

  static const _pages = [
    DashboardPage(),
    FilesPage(),
    LogsPage(),
    SettingsPage(),
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final reducedMotion = ref.watch(reducedMotionProvider);
    final index = ref.watch(homeTabProvider);
    final resumed = ref.watch(appResumedProvider);
    return TickerMode(
      enabled: resumed,
      child: GlassBackground(
        animate: !reducedMotion && !MediaQuery.disableAnimationsOf(context),
        child: Scaffold(
          backgroundColor: Colors.transparent,
          extendBody: true,
          body: IndexedStack(
            index: index,
            children: [for (final page in _pages) RepaintBoundary(child: page)],
          ),
          bottomNavigationBar: GlassNavBar(
            destinations: _destinations,
            currentIndex: index,
            onChanged: (value) =>
                ref.read(homeTabProvider.notifier).select(value),
            // Backdrop blur on the always-visible nav bar is the one blur we keep,
            // unless the user asked for reduced motion or the system disabled animations.
            blurSigma:
                (reducedMotion || MediaQuery.disableAnimationsOf(context))
                ? 0
                : 20,
          ),
        ),
      ),
    );
  }
}
