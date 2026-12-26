import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/theme.dart';
import '../../../core/snack.dart';
import '../../../widgets/glass/glass.dart';
import '../../onboarding/application/rootfs_controller.dart';
import '../application/services_controller.dart';
import '../application/stats_provider.dart';
import 'service_card.dart';
import 'sites_section.dart';

class DashboardPage extends ConsumerWidget {
  const DashboardPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final services = ref.watch(servicesProvider);
    final rootfs = ref.watch(rootfsProvider);
    final onSurface = Theme.of(context).colorScheme.onSurface;

    final runningCount = services.services.where((s) => s.isRunning).length;
    final bulkBusy = services.busy.contains('*');

    Future<void> runAction(Future<String?> Function() action) async {
      final error = await action();
      if (error != null && context.mounted) showGlassSnack(context, error);
    }

    return SafeArea(
      bottom: false,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 18, 16, 118),
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      '仪表盘',
                      style: TextStyle(
                        fontSize: 28,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.3,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'rootfs ${rootfs.status?.installedVersion ?? '-'}'
                      '${rootfs.status?.arch != null ? ' · ${rootfs.status!.arch}' : ''}',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: onSurface.withValues(alpha: 0.6),
                      ),
                    ),
                  ],
                ),
              ),
              GlassIconButton(
                icon: Icons.refresh_rounded,
                tooltip: '刷新',
                onPressed: () {
                  ref.read(servicesProvider.notifier).refresh();
                  ref.read(rootfsProvider.notifier).refresh();
                },
              ),
            ],
          ),
          const SizedBox(height: 16),
          _OverviewCard(
            runningCount: runningCount,
            totalCount: services.services.length,
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: GlassButton(
                  label: '全部启动',
                  icon: Icons.play_arrow_rounded,
                  style: GlassButtonStyle.primary,
                  expand: true,
                  onPressed: bulkBusy
                      ? null
                      : () => runAction(
                          ref.read(servicesProvider.notifier).startAll,
                        ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: GlassButton(
                  label: '全部停止',
                  icon: Icons.stop_rounded,
                  expand: true,
                  onPressed: bulkBusy
                      ? null
                      : () => runAction(
                          ref.read(servicesProvider.notifier).stopAll,
                        ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 22),
          Row(
            children: [
              Text(
                '服务',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: onSurface.withValues(alpha: 0.85),
                ),
              ),
              const Spacer(),
              if (bulkBusy)
                const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
            ],
          ),
          const SizedBox(height: 10),
          if (!services.loaded)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 40),
              child: Center(child: CircularProgressIndicator(strokeWidth: 2.4)),
            )
          else
            for (final service in services.services)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: ServiceCard(
                  info: service,
                  busy: services.busy.contains(service.id) || bulkBusy,
                ),
              ),
          const SizedBox(height: 10),
          const SitesSection(),
        ],
      ),
    );
  }
}

/// CPU/memory stats live in their own widget so the 2-second polling tick only
/// rebuilds this card, not the whole dashboard (service cards, sites list ...).
class _OverviewCard extends ConsumerWidget {
  const _OverviewCard({required this.runningCount, required this.totalCount});

  final int runningCount;
  final int totalCount;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final stats = ref.watch(statsProvider);
    final cpu = stats.asData?.value.cpuPercent ?? 0;
    final memory = stats.asData?.value.memoryMb ?? 0;
    return GlassCard(
      child: Row(
        children: [
          Expanded(
            child: _Stat(
              icon: Icons.power_settings_new_rounded,
              color: GlassColors.mint,
              label: '运行中',
              value: '$runningCount / $totalCount',
            ),
          ),
          Expanded(
            child: _Stat(
              icon: Icons.memory_rounded,
              color: GlassColors.cyan,
              label: 'CPU',
              value: '${cpu.toStringAsFixed(1)}%',
            ),
          ),
          Expanded(
            child: _Stat(
              icon: Icons.speed_rounded,
              color: GlassColors.violet,
              label: '内存',
              value: '${memory.toStringAsFixed(0)} MB',
            ),
          ),
        ],
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat({
    required this.icon,
    required this.color,
    required this.label,
    required this.value,
  });

  final IconData icon;
  final Color color;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final onSurface = Theme.of(context).colorScheme.onSurface;
    return Column(
      children: [
        Icon(icon, size: 20, color: color),
        const SizedBox(height: 6),
        Text(
          value,
          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          style: TextStyle(
            fontSize: 11.5,
            color: onSurface.withValues(alpha: 0.55),
          ),
        ),
      ],
    );
  }
}
