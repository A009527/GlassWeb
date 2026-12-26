import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glassweb/app/app.dart';
import 'package:glassweb/core/models.dart';
import 'package:glassweb/core/providers.dart';
import 'package:glassweb/features/dashboard/application/stats_provider.dart';
import 'package:glassweb/features/dashboard/presentation/service_card.dart';
import 'package:glassweb/widgets/glass/glass.dart';
import 'package:material_ui/material_ui.dart';

import 'fakes.dart';

Widget _app(FakeEngineClient engine) {
  return ProviderScope(
    overrides: [
      engineProvider.overrideWithValue(engine),
      statsProvider.overrideWith(
        (ref) => Stream<SystemStats>.value(
          const SystemStats(cpuPercent: 1.5, memoryMb: 64, runningCount: 0),
        ),
      ),
    ],
    child: const GlassWebApp(),
  );
}

Future<void> _setTallSurface(WidgetTester tester) async {
  await tester.binding.setSurfaceSize(const Size(600, 1500));
  addTearDown(() => tester.binding.setSurfaceSize(null));
}

/// Pumps past the splash intro (SplashScreen.introDuration) and the first
/// frames of the destination page.
Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 1500));
  await tester.pump(const Duration(milliseconds: 300));
  await tester.pump(const Duration(milliseconds: 300));
}

void main() {
  testWidgets('plays the animated splash before showing the app', (
    tester,
  ) async {
    await _setTallSurface(tester);
    final engine = FakeEngineClient();
    addTearDown(engine.dispose);

    await tester.pumpWidget(_app(engine));
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('本地 Web 服务器套件'), findsOneWidget);
    expect(find.byType(ServiceCard), findsNothing);

    await _settle(tester);
    expect(find.byType(ServiceCard), findsNWidgets(3));
    expect(find.text('本地 Web 服务器套件'), findsNothing);
  });

  testWidgets(
    'installs the bundled data rootfs automatically on first launch',
    (tester) async {
      await _setTallSurface(tester);
      final engine = FakeEngineClient(installed: false);
      addTearDown(engine.dispose);

      await tester.pumpWidget(_app(engine));
      await _settle(tester);
      await _settle(tester);

      expect(engine.installed, isTrue);
      expect(engine.lastInstallUrl, 'asset://bundled');
      expect(find.byType(ServiceCard), findsNWidgets(3));
    },
  );

  testWidgets('shows a retry screen when the bundled install fails', (
    tester,
  ) async {
    await _setTallSurface(tester);
    final engine = FakeEngineClient(installed: false)..installError = '内置数据损坏';
    addTearDown(engine.dispose);

    await tester.pumpWidget(_app(engine));
    await _settle(tester);

    expect(find.text('运行环境初始化失败'), findsOneWidget);
    expect(find.text('内置数据损坏'), findsOneWidget);
    expect(find.byType(ServiceCard), findsNothing);

    engine.installError = null;
    await tester.tap(find.text('重试'));
    await _settle(tester);
    await _settle(tester);

    expect(engine.installed, isTrue);
    expect(find.byType(ServiceCard), findsNWidgets(3));
  });

  testWidgets('shows the footer navigation and service cards when installed', (
    tester,
  ) async {
    await _setTallSurface(tester);
    final engine = FakeEngineClient();
    addTearDown(engine.dispose);

    await tester.pumpWidget(_app(engine));
    await _settle(tester);

    expect(find.byType(ServiceCard), findsNWidgets(3));
    expect(find.byIcon(Icons.dashboard_rounded), findsOneWidget);
    expect(find.byIcon(Icons.folder_outlined), findsOneWidget);
    expect(find.byIcon(Icons.terminal_outlined), findsOneWidget);
    expect(find.byIcon(Icons.settings_outlined), findsOneWidget);
    // Sites section: default site with clickable Nginx/Apache address chips.
    expect(find.text('新增网站'), findsOneWidget);
    expect(find.text('默认站点'), findsOneWidget);
    expect(find.text('Nginx :8080'), findsOneWidget);
    expect(find.text('Apache :8081'), findsOneWidget);
    expect(find.byIcon(Icons.link_rounded), findsWidgets);
    expect(find.text('全部启动'), findsOneWidget);
    expect(find.text('全部停止'), findsOneWidget);

    IndexedStack stack() =>
        tester.widget<IndexedStack>(find.byType(IndexedStack));
    expect(stack().index, 0);

    await tester.tap(find.byIcon(Icons.folder_outlined));
    await _settle(tester);
    expect(stack().index, 1);

    await tester.tap(find.byIcon(Icons.terminal_outlined));
    await _settle(tester);
    expect(stack().index, 2);

    await tester.tap(find.byIcon(Icons.settings_outlined));
    await _settle(tester);
    expect(stack().index, 3);
  });
  testWidgets('adds a new website from the dashboard', (tester) async {
    await _setTallSurface(tester);
    final engine = FakeEngineClient();
    addTearDown(engine.dispose);

    await tester.pumpWidget(_app(engine));
    await _settle(tester);

    await tester.ensureVisible(find.text('新增网站'));
    await tester.tap(find.text('新增网站'));
    await _settle(tester);

    final fields = find.descendant(
      of: find.byType(Dialog),
      matching: find.byType(TextField),
    );
    expect(fields, findsNWidgets(3));
    await tester.enterText(fields.at(0), 'Blog');
    await tester.enterText(fields.at(1), 'blog');
    await tester.tap(find.widgetWithText(GlassButton, '添加'));
    await _settle(tester);

    expect(engine.sites, hasLength(1));
    expect(engine.sites.first.name, 'Blog');
    expect(engine.sites.first.dir, 'blog');
    expect(find.text('Blog'), findsOneWidget);
  });

  testWidgets('starts and stops a service from its card', (tester) async {
    await _setTallSurface(tester);
    final engine = FakeEngineClient();
    addTearDown(engine.dispose);

    await tester.pumpWidget(_app(engine));
    await _settle(tester);

    final nginxCard = find.byType(ServiceCard).first;
    expect(
      find.descendant(of: nginxCard, matching: find.textContaining('已停止')),
      findsOneWidget,
    );

    await tester.tap(
      find.descendant(
        of: nginxCard,
        matching: find.byIcon(Icons.play_arrow_rounded),
      ),
    );
    await _settle(tester);

    expect(engine.services.first.status, ServiceStatus.running);
    expect(
      find.descendant(of: nginxCard, matching: find.textContaining('运行中')),
      findsOneWidget,
    );

    await tester.tap(
      find.descendant(of: nginxCard, matching: find.byIcon(Icons.stop_rounded)),
    );
    await _settle(tester);

    expect(engine.services.first.status, ServiceStatus.stopped);
    expect(
      find.descendant(of: nginxCard, matching: find.textContaining('已停止')),
      findsOneWidget,
    );
  });

  testWidgets('starts all services with the quick action', (tester) async {
    await _setTallSurface(tester);
    final engine = FakeEngineClient();
    addTearDown(engine.dispose);

    await tester.pumpWidget(_app(engine));
    await _settle(tester);

    await tester.tap(find.text('全部启动'));
    await _settle(tester);

    expect(
      engine.services.every((s) => s.status == ServiceStatus.running),
      isTrue,
    );
    expect(find.byType(ServiceCard), findsNWidgets(3));
  });
}
