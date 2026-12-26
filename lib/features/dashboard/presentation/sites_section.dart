import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/files_nav.dart';
import '../../../app/home_tab.dart';
import '../../../app/theme.dart';
import '../../../core/providers.dart';
import '../../../core/snack.dart';
import '../../../widgets/glass/glass.dart';
import '../../onboarding/application/rootfs_controller.dart' show describeError;
import '../../settings/application/settings_controller.dart';
import '../application/sites_controller.dart';

/// "网站" section on the dashboard: the default site plus user-defined sites.
class SitesSection extends ConsumerWidget {
  const SitesSection({super.key});

  Future<void> _open(BuildContext context, WidgetRef ref, String url) async {
    try {
      await ref.read(engineProvider).openUrl(url);
    } catch (e) {
      if (context.mounted) showGlassSnack(context, describeError(e));
    }
  }

  /// Opens the Files tab rooted at the given site folder ("" = default site).
  void _openFiles(WidgetRef ref, String dir) {
    ref.read(filesPathProvider.notifier).open(dir);
    ref.read(homeTabProvider.notifier).select(1);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sites = ref.watch(sitesProvider);
    final settings = ref.watch(settingsProvider).asData?.value;
    final onSurface = Theme.of(context).colorScheme.onSurface;
    final nginxPort = settings?.nginxPort ?? 8080;
    final apachePort = settings?.apachePort ?? 8081;
    final lanEnabled = settings?.lanEnabled ?? false;

    final usedPorts = <int>{
      nginxPort,
      apachePort,
      settings?.phpPort ?? 9000,
      settings?.mysqlPort ?? 3306,
      for (final site in sites.sites) site.port,
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Text(
              '网站',
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: onSurface.withValues(alpha: 0.85),
              ),
            ),
            const Spacer(),
            GlassButton(
              label: '新增网站',
              icon: Icons.add_rounded,
              style: GlassButtonStyle.primary,
              compact: true,
              onPressed: sites.busy
                  ? null
                  : () => showDialog<void>(
                      context: context,
                      barrierColor: Colors.black.withValues(alpha: 0.55),
                      builder: (_) => _AddSiteDialog(usedPorts: usedPorts),
                    ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        _SiteCard(
          title: '默认站点',
          subtitle: '目录 sites/ · Nginx :$nginxPort · Apache :$apachePort',
          chips: [
            ('http://127.0.0.1:$nginxPort', 'Nginx :$nginxPort'),
            ('http://127.0.0.1:$apachePort', 'Apache :$apachePort'),
          ],
          onOpen: (url) => _open(context, ref, url),
          onFiles: () => _openFiles(ref, ''),
        ),
        for (final site in sites.sites) ...[
          const SizedBox(height: 10),
          _SiteCard(
            title: site.name,
            subtitle:
                '${site.engine == 'apache' ? 'Apache' : 'Nginx'} · 目录 sites/${site.dir}',
            chips: [
              (
                'http://127.0.0.1:${site.port}',
                '${site.engine == 'apache' ? 'Apache' : 'Nginx'} :${site.port}',
              ),
            ],
            onOpen: (url) => _open(context, ref, url),
            onFiles: () => _openFiles(ref, site.dir),
            onDelete: () async {
              final confirmed = await showGlassConfirm(
                context,
                title: '删除网站「${site.name}」？',
                message: '将同时删除网站配置、目录 sites/${site.dir} 及其中的全部文件，无法恢复。',
                confirmLabel: '删除',
                danger: true,
              );
              if (confirmed != true || !context.mounted) return;
              final error = await ref
                  .read(sitesProvider.notifier)
                  .remove(site.id, deleteFiles: true);
              if (context.mounted) {
                showGlassSnack(context, error ?? '已删除网站「${site.name}」及其文件夹');
              }
            },
          ),
        ],
        if (lanEnabled) ...[
          const SizedBox(height: 8),
          Text(
            '局域网已开启：同一 Wi-Fi 下的设备可用本机 IP 访问以上地址',
            style: TextStyle(
              fontSize: 11.5,
              color: onSurface.withValues(alpha: 0.5),
            ),
          ),
        ],
      ],
    );
  }
}

class _SiteCard extends StatelessWidget {
  const _SiteCard({
    required this.title,
    required this.subtitle,
    required this.chips,
    required this.onOpen,
    required this.onFiles,
    this.onDelete,
  });

  final String title;
  final String subtitle;

  /// (url, label) pairs. Tapping a label opens the url in the browser.
  final List<(String, String)> chips;
  final ValueChanged<String> onOpen;
  final VoidCallback onFiles;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final onSurface = Theme.of(context).colorScheme.onSurface;
    return GlassCard(
      padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
      radius: 22,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  color: GlassColors.violet.withValues(alpha: 0.14),
                  border: Border.all(
                    color: GlassColors.violet.withValues(alpha: 0.3),
                  ),
                ),
                child: const Icon(
                  Icons.language_rounded,
                  size: 20,
                  color: GlassColors.violet,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.5,
                        height: 1.4,
                        color: onSurface.withValues(alpha: 0.55),
                      ),
                    ),
                  ],
                ),
              ),
              GlassIconButton(
                icon: Icons.folder_open_rounded,
                tooltip: '管理网站文件',
                size: 34,
                color: GlassColors.cyan,
                onPressed: onFiles,
              ),
              if (onDelete != null) ...[
                const SizedBox(width: 6),
                GlassIconButton(
                  icon: Icons.delete_outline_rounded,
                  tooltip: '删除网站',
                  size: 34,
                  danger: true,
                  onPressed: onDelete,
                ),
              ],
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final (url, label) in chips)
                GlassPressable(
                  onTap: () => onOpen(url),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(12),
                      color: GlassColors.cyan.withValues(alpha: 0.12),
                      border: Border.all(
                        color: GlassColors.cyan.withValues(alpha: 0.35),
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.link_rounded,
                          size: 14,
                          color: GlassColors.cyan,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          label,
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: GlassColors.cyan,
                          ),
                        ),
                        const SizedBox(width: 4),
                        const Icon(
                          Icons.open_in_new_rounded,
                          size: 12,
                          color: GlassColors.cyan,
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _AddSiteDialog extends ConsumerStatefulWidget {
  const _AddSiteDialog({required this.usedPorts});

  final Set<int> usedPorts;

  @override
  ConsumerState<_AddSiteDialog> createState() => _AddSiteDialogState();
}

class _AddSiteDialogState extends ConsumerState<_AddSiteDialog> {
  final TextEditingController _name = TextEditingController();
  final TextEditingController _dir = TextEditingController();
  late final TextEditingController _port;
  String _engine = 'nginx';
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    var suggestion = 8082;
    while (widget.usedPorts.contains(suggestion)) {
      suggestion++;
    }
    _port = TextEditingController(text: '$suggestion');
  }

  @override
  void dispose() {
    _name.dispose();
    _dir.dispose();
    _port.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    final name = _name.text.trim();
    final dir = _dir.text.trim();
    final port = int.tryParse(_port.text.trim());
    String? error;
    if (name.isEmpty) {
      error = '请填写网站名称';
    } else if (!RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]{0,40}$').hasMatch(dir)) {
      error = '目录名只能包含字母、数字、点、下划线和短横线';
    } else if (port == null || port < 1024 || port > 65535) {
      error = '端口必须在 1024–65535 之间';
    } else if (widget.usedPorts.contains(port)) {
      error = '端口 $port 已被占用';
    }
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final message = await ref
        .read(sitesProvider.notifier)
        .add(name: name, dir: dir, port: port!, engine: _engine);
    if (!mounted) return;
    if (message != null) {
      setState(() {
        _busy = false;
        _error = message;
      });
      return;
    }
    Navigator.of(context).pop();
    showGlassSnack(context, '已添加网站「$name」，服务已重新加载');
  }

  @override
  Widget build(BuildContext context) {
    final onSurface = Theme.of(context).colorScheme.onSurface;
    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20),
      child: GlassCard(
        radius: 28,
        padding: const EdgeInsets.all(20),
        blurSigma: 20,
        solid: true,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                '新增网站',
                style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 6),
              Text(
                '每个网站使用独立端口，站点根目录位于 sites/<目录名>。',
                style: TextStyle(
                  fontSize: 12,
                  height: 1.45,
                  color: onSurface.withValues(alpha: 0.6),
                ),
              ),
              const SizedBox(height: 14),
              GlassTextField(
                controller: _name,
                hintText: '网站名称，例如 Blog',
                autofocus: true,
              ),
              const SizedBox(height: 10),
              GlassTextField(controller: _dir, hintText: '目录名，例如 blog'),
              const SizedBox(height: 10),
              GlassTextField(
                controller: _port,
                hintText: '端口（1024–65535）',
                keyboardType: TextInputType.number,
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Text(
                    '服务器',
                    style: TextStyle(
                      fontSize: 13.5,
                      color: onSurface.withValues(alpha: 0.8),
                    ),
                  ),
                  const Spacer(),
                  GlassChoiceChip(
                    label: 'Nginx',
                    selected: _engine == 'nginx',
                    fontSize: 12.5,
                    onTap: () => setState(() => _engine = 'nginx'),
                  ),
                  const SizedBox(width: 8),
                  GlassChoiceChip(
                    label: 'Apache',
                    selected: _engine == 'apache',
                    fontSize: 12.5,
                    onTap: () => setState(() => _engine = 'apache'),
                  ),
                ],
              ),
              if (_error != null) ...[
                const SizedBox(height: 10),
                Text(
                  _error!,
                  style: const TextStyle(
                    fontSize: 12.5,
                    color: GlassColors.red,
                  ),
                ),
              ],
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  GlassButton(
                    label: '取消',
                    style: GlassButtonStyle.ghost,
                    compact: true,
                    onPressed: _busy ? null : () => Navigator.of(context).pop(),
                  ),
                  const SizedBox(width: 10),
                  GlassButton(
                    label: _busy ? '添加中' : '添加',
                    style: GlassButtonStyle.primary,
                    compact: true,
                    onPressed: _busy ? null : _submit,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
