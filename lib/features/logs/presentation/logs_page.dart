import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/home_tab.dart';
import '../../../app/theme.dart';
import '../../../core/format.dart';
import '../../../core/models.dart';
import '../../../core/providers.dart';
import '../../../widgets/glass/glass.dart';
import '../../onboarding/application/rootfs_controller.dart' show describeError;
import '../application/logs_controller.dart';

class _LogTab {
  const _LogTab(this.id, this.label);
  final String? id; // null => terminal
  final String label;
}

const _tabs = [
  _LogTab('nginx', 'Nginx'),
  _LogTab('php', 'PHP-FPM'),
  _LogTab('mysql', 'MariaDB'),
  _LogTab(null, '终端'),
];

/// Live service logs plus a restricted shell running inside the rootfs.
class LogsPage extends ConsumerStatefulWidget {
  const LogsPage({super.key});

  @override
  ConsumerState<LogsPage> createState() => _LogsPageState();
}

class _LogsPageState extends ConsumerState<LogsPage> {
  int _tab = 0;
  final TextEditingController _input = TextEditingController();
  final ScrollController _terminalScroll = ScrollController();
  final List<String> _terminalLines = [];
  bool _running = false;

  @override
  void dispose() {
    _input.dispose();
    _terminalScroll.dispose();
    super.dispose();
  }

  void _appendTerminal(String line) {
    _terminalLines.add(line);
    if (_terminalLines.length > 400) {
      _terminalLines.removeRange(0, _terminalLines.length - 400);
    }
  }

  void _scrollTerminalToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_terminalScroll.hasClients) {
        _terminalScroll.jumpTo(_terminalScroll.position.maxScrollExtent);
      }
    });
  }

  Future<void> _runCommand() async {
    final command = _input.text.trim();
    if (command.isEmpty || _running) return;
    setState(() {
      _running = true;
      _input.clear();
      _appendTerminal('\$ $command');
    });
    _scrollTerminalToBottom();
    try {
      final result = await ref.read(engineProvider).runTerminal(command);
      if (!mounted) return;
      setState(() {
        if (result.stdout.trimRight().isNotEmpty) {
          _appendTerminal(result.stdout.trimRight());
        }
        if (result.stderr.trimRight().isNotEmpty) {
          _appendTerminal('[stderr] ${result.stderr.trimRight()}');
        }
        _appendTerminal(
          result.timedOut ? '[超时，已终止]' : '[exit ${result.exitCode}]',
        );
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _appendTerminal('[错误] ${describeError(e)}'));
    } finally {
      if (mounted) {
        setState(() => _running = false);
        _scrollTerminalToBottom();
      }
    }
  }

  Future<void> _cancelCommand() async {
    try {
      await ref.read(engineProvider).cancelTerminal();
    } catch (_) {
      // Ignore: the command may have just finished.
    }
  }

  @override
  Widget build(BuildContext context) {
    final onSurface = Theme.of(context).colorScheme.onSurface;
    final tab = _tabs[_tab];
    // Only subscribe to the log stream while this tab is actually visible:
    // LogsPage stays alive inside the IndexedStack, and watching the stream while
    // hidden used to rebuild the page on every log line.
    final visible = ref.watch(homeTabProvider) == 2;
    final logs = (visible && tab.id != null) ? ref.watch(logsProvider) : null;

    return SafeArea(
      bottom: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 18, 16, 10),
            child: Row(
              children: [
                const Expanded(
                  child: Text(
                    '日志与终端',
                    style: TextStyle(
                      fontSize: 28,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.3,
                    ),
                  ),
                ),
                if (tab.id != null)
                  GlassButton(
                    label: '清空',
                    icon: Icons.delete_sweep_outlined,
                    style: GlassButtonStyle.ghost,
                    compact: true,
                    onPressed: () =>
                        ref.read(logsProvider.notifier).clear(tab.id!),
                  )
                else if (_terminalLines.isNotEmpty)
                  GlassButton(
                    label: '清屏',
                    icon: Icons.clear_all_rounded,
                    style: GlassButtonStyle.ghost,
                    compact: true,
                    onPressed: () => setState(_terminalLines.clear),
                  ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (var i = 0; i < _tabs.length; i++) ...[
                    GlassChoiceChip(
                      label: _tabs[i].label,
                      selected: i == _tab,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 9,
                      ),
                      onTap: () => setState(() => _tab = i),
                    ),
                    if (i != _tabs.length - 1) const SizedBox(width: 8),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 100),
              child: tab.id == null
                  ? _buildTerminal(onSurface)
                  : _buildLogs(
                      tab.id!,
                      logs?.of(tab.id!) ?? const [],
                      onSurface,
                      logs?.revision ?? 0,
                    ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLogs(
    String serviceId,
    List<LogEntry> entries,
    Color onSurface,
    int revision,
  ) {
    if (entries.isEmpty) {
      return GlassCard(
        padding: const EdgeInsets.all(24),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.article_outlined,
                size: 38,
                color: onSurface.withValues(alpha: 0.5),
              ),
              const SizedBox(height: 10),
              Text(
                '暂无日志',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: onSurface.withValues(alpha: 0.8),
                ),
              ),
              const SizedBox(height: 4),
              Text(
                '启动服务后，输出会实时显示在这里',
                style: TextStyle(
                  fontSize: 12.5,
                  color: onSurface.withValues(alpha: 0.55),
                ),
              ),
            ],
          ),
        ),
      );
    }
    return GlassCard(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      radius: 22,
      child: _LogListView(
        entries: entries,
        onSurface: onSurface,
        revision: revision,
      ),
    );
  }

  Widget _buildTerminal(Color onSurface) {
    return Column(
      children: [
        Expanded(
          child: GlassCard(
            padding: const EdgeInsets.all(12),
            radius: 22,
            child: _terminalLines.isEmpty
                ? Center(
                    child: Text(
                      '在 rootfs 环境中执行命令（如 nginx -v、php -v、busybox ls）\n命令以应用自身权限运行，不需要也不可能获取 Root。',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 12.5,
                        height: 1.6,
                        color: onSurface.withValues(alpha: 0.55),
                      ),
                    ),
                  )
                : SingleChildScrollView(
                    controller: _terminalScroll,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (final line in _terminalLines)
                          SelectableText(
                            line,
                            style: TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 12,
                              height: 1.45,
                              color: line.startsWith('\$')
                                  ? GlassColors.cyan
                                  : (line.startsWith('[')
                                        ? onSurface.withValues(alpha: 0.6)
                                        : onSurface.withValues(alpha: 0.9)),
                            ),
                          ),
                      ],
                    ),
                  ),
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: GlassTextField(
                controller: _input,
                hintText: '输入命令…',
                monospace: true,
                readOnly: _running,
                textInputAction: TextInputAction.send,
                onSubmitted: (_) => _runCommand(),
              ),
            ),
            const SizedBox(width: 8),
            if (_running)
              GlassButton(
                label: '取消',
                icon: Icons.stop_rounded,
                style: GlassButtonStyle.danger,
                compact: true,
                onPressed: _cancelCommand,
              )
            else
              GlassButton(
                label: '运行',
                icon: Icons.play_arrow_rounded,
                style: GlassButtonStyle.primary,
                compact: true,
                onPressed: _runCommand,
              ),
          ],
        ),
      ],
    );
  }
}

/// Chronological log list: lines start at the top and new entries keep the view
/// pinned to the bottom (unless the user scrolled up to read older output).
class _LogListView extends StatefulWidget {
  const _LogListView({
    required this.entries,
    required this.onSurface,
    required this.revision,
  });

  final List<LogEntry> entries;
  final Color onSurface;

  /// Bumped on every flush; entries.length alone stops changing once the
  /// 300-line buffer is full.
  final int revision;

  @override
  State<_LogListView> createState() => _LogListViewState();
}

class _LogListViewState extends State<_LogListView> {
  final ScrollController _controller = ScrollController();
  bool _followTail = true;

  @override
  void didUpdateWidget(covariant _LogListView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.revision != oldWidget.revision ||
        widget.entries.length != oldWidget.entries.length) {
      final follow = _followTail;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !follow || !_controller.hasClients) return;
        _controller.jumpTo(_controller.position.maxScrollExtent);
      });
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final onSurface = widget.onSurface;
    return NotificationListener<ScrollNotification>(
      onNotification: (notification) {
        if (_controller.hasClients) {
          final position = _controller.position;
          _followTail = position.pixels >= position.maxScrollExtent - 24;
        }
        return false;
      },
      child: ListView.builder(
        controller: _controller,
        padding: EdgeInsets.zero,
        itemCount: widget.entries.length,
        itemBuilder: (context, index) {
          final line = widget.entries[index].line;
          final lower = line.toLowerCase();
          Color color = onSurface.withValues(alpha: 0.86);
          if (lower.contains('error') ||
              lower.contains('fatal') ||
              lower.contains('denied')) {
            color = GlassColors.red;
          } else if (lower.contains('warn')) {
            color = GlassColors.amber;
          }
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Text(
              previewLine(line, maxChars: 600),
              style: TextStyle(
                fontFamily: 'monospace',
                fontSize: 11.5,
                height: 1.45,
                color: color,
              ),
            ),
          );
        },
      ),
    );
  }
}
