import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/theme.dart';
import '../../../core/format.dart';
import '../../../core/models.dart';
import '../../../core/providers.dart';
import '../../../core/snack.dart';
import '../../onboarding/application/rootfs_controller.dart' show describeError;
import '../../../widgets/glass/glass.dart';
import '../../logs/application/logs_controller.dart';
import '../application/services_controller.dart';

class ServiceCard extends ConsumerStatefulWidget {
  const ServiceCard({super.key, required this.info, required this.busy});

  final ServiceInfo info;
  final bool busy;

  @override
  ConsumerState<ServiceCard> createState() => _ServiceCardState();
}

class _ServiceCardState extends ConsumerState<ServiceCard> {
  bool _expanded = false;

  IconData _iconFor(String id) => switch (id) {
    'nginx' => Icons.public_rounded,
    'apache' => Icons.http_rounded,
    'ftp' => Icons.import_export_rounded,
    'php' => Icons.code_rounded,
    'mysql' => Icons.storage_rounded,
    _ => Icons.dns_rounded,
  };

  Color _colorFor(ServiceStatus status, Color onSurface) => switch (status) {
    ServiceStatus.running => GlassColors.mint,
    ServiceStatus.starting || ServiceStatus.stopping => GlassColors.amber,
    ServiceStatus.error => GlassColors.red,
    ServiceStatus.stopped => onSurface.withValues(alpha: 0.38),
  };

  Future<void> _act(Future<String?> Function() action) async {
    final error = await action();
    if (error != null && mounted) showGlassSnack(context, error);
  }

  Future<void> _openAddress(String id, int port) async {
    // FTP addresses have no browser target; copy them instead.
    if (id == 'ftp') {
      await Clipboard.setData(ClipboardData(text: 'ftp://127.0.0.1:$port'));
      if (mounted) showGlassSnack(context, '已复制 ftp://127.0.0.1:$port');
      return;
    }
    try {
      await ref.read(engineProvider).openUrl('http://127.0.0.1:$port');
    } catch (e) {
      if (mounted) showGlassSnack(context, describeError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final info = widget.info;
    final onSurface = Theme.of(context).colorScheme.onSurface;
    final statusColor = _colorFor(info.status, onSurface);
    final controller = ref.read(servicesProvider.notifier);
    final running = info.isRunning;

    return GlassCard(
      padding: EdgeInsets.zero,
      tint: info.status == ServiceStatus.error ? GlassColors.red : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
            child: Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(14),
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [
                        Colors.white.withValues(alpha: 0.16),
                        Colors.white.withValues(alpha: 0.05),
                      ],
                    ),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.18),
                    ),
                  ),
                  child: Icon(_iconFor(info.id), size: 22, color: statusColor),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text(
                            info.name,
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(width: 8),
                          StatusDot(
                            color: statusColor,
                            pulsing: running || info.isBusy || widget.busy,
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${info.status.label} · 端口 ${info.port}'
                        '${info.pid != null && running ? ' · PID ${info.pid}' : ''}',
                        style: TextStyle(
                          fontSize: 12.5,
                          color: onSurface.withValues(alpha: 0.62),
                        ),
                      ),
                    ],
                  ),
                ),
                if (widget.busy)
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 12),
                    child: SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2.2),
                    ),
                  )
                else
                  Row(
                    children: [
                      GlassIconButton(
                        icon: running
                            ? Icons.stop_rounded
                            : Icons.play_arrow_rounded,
                        tooltip: running ? '停止' : '启动',
                        size: 38,
                        color: running ? GlassColors.amber : GlassColors.mint,
                        onPressed: () => _act(
                          () => running
                              ? controller.stop(info.id)
                              : controller.start(info.id),
                        ),
                      ),
                      const SizedBox(width: 6),
                      GlassIconButton(
                        icon: Icons.restart_alt_rounded,
                        tooltip: '重启',
                        size: 38,
                        onPressed: info.status == ServiceStatus.stopped
                            ? null
                            : () => _act(() => controller.restart(info.id)),
                      ),
                    ],
                  ),
              ],
            ),
          ),
          if (running &&
              (info.id == 'nginx' || info.id == 'apache' || info.id == 'ftp'))
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: GlassPressable(
                onTap: () => _openAddress(info.id, info.port),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 9,
                  ),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(14),
                    color: GlassColors.cyan.withValues(alpha: 0.12),
                    border: Border.all(
                      color: GlassColors.cyan.withValues(alpha: 0.35),
                    ),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.link_rounded,
                        size: 16,
                        color: GlassColors.cyan,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          info.id == 'ftp'
                              ? 'ftp://127.0.0.1:${info.port}'
                              : 'http://127.0.0.1:${info.port}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: GlassColors.cyan,
                            decoration: TextDecoration.underline,
                          ),
                        ),
                      ),
                      const Icon(
                        Icons.open_in_browser_rounded,
                        size: 16,
                        color: GlassColors.cyan,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          if (info.lastError != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(
                    Icons.error_outline_rounded,
                    size: 15,
                    color: GlassColors.red,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      info.lastError!,
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: GlassColors.red,
                        height: 1.4,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          Divider(height: 1, color: Colors.white.withValues(alpha: 0.08)),
          GlassPressable(
            onTap: () => setState(() => _expanded = !_expanded),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              child: Row(
                children: [
                  Icon(
                    Icons.terminal_rounded,
                    size: 15,
                    color: onSurface.withValues(alpha: 0.6),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    '最近日志',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: onSurface.withValues(alpha: 0.7),
                    ),
                  ),
                  const Spacer(),
                  Icon(
                    _expanded
                        ? Icons.expand_less_rounded
                        : Icons.expand_more_rounded,
                    size: 20,
                    color: onSurface.withValues(alpha: 0.6),
                  ),
                ],
              ),
            ),
          ),
          AnimatedSize(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            child: _expanded
                ? Container(
                    margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                    padding: const EdgeInsets.all(10),
                    constraints: const BoxConstraints(maxHeight: 170),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.28),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.08),
                      ),
                    ),
                    // Only subscribes to the log stream while expanded, so log
                    // traffic never rebuilds collapsed cards.
                    child: _RecentLogs(serviceId: info.id),
                  )
                : const SizedBox.shrink(),
          ),
        ],
      ),
    );
  }
}

/// Shows the last 20 log lines for a service. Lives in its own widget so the
/// log subscription only exists while the card is expanded.
class _RecentLogs extends ConsumerWidget {
  const _RecentLogs({required this.serviceId});

  final String serviceId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final onSurface = Theme.of(context).colorScheme.onSurface;
    final logs = ref.watch(logsProvider).of(serviceId);
    final recent = logs.length > 20 ? logs.sublist(logs.length - 20) : logs;
    return SingleChildScrollView(
      reverse: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (recent.isEmpty)
            Text(
              '暂无日志，启动服务后会实时显示',
              style: TextStyle(
                fontSize: 12,
                color: onSurface.withValues(alpha: 0.45),
              ),
            )
          else
            for (final entry in recent)
              Text(
                previewLine(entry.line),
                style: TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 11.5,
                  height: 1.45,
                  color: onSurface.withValues(alpha: 0.85),
                ),
              ),
        ],
      ),
    );
  }
}
