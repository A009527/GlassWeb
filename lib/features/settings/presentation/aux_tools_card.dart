import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/home_tab.dart';
import '../../../app/theme.dart';
import '../../../core/models.dart';
import '../../../core/providers.dart';
import '../../../core/snack.dart';
import '../../../widgets/glass/glass.dart';
import '../../dashboard/application/services_controller.dart';
import '../../onboarding/application/rootfs_controller.dart' show describeError;
import '../application/settings_controller.dart';

/// "辅助工具" list: phpMyAdmin, Adminer, Editor, port routes, WebFace,
/// database password change and No-IP dynamic DNS.
class AuxToolsCard extends ConsumerWidget {
  const AuxToolsCard({super.key, required this.settings});

  final EngineSettings settings;

  Future<void> _openWebTool(
    BuildContext context,
    WidgetRef ref,
    String path,
  ) async {
    final services = ref.read(servicesProvider).services;
    bool running(String id) => services.any((s) => s.id == id && s.isRunning);
    final nginxRunning = running('nginx');
    final apacheRunning = running('apache');
    if (!nginxRunning && !apacheRunning) {
      showGlassSnack(context, '请先在仪表盘启动 Nginx 或 Apache');
      return;
    }
    final port = nginxRunning ? settings.nginxPort : settings.apachePort;
    try {
      await ref.read(engineProvider).openUrl('http://127.0.0.1:$port$path');
    } catch (e) {
      if (context.mounted) showGlassSnack(context, describeError(e));
    }
  }

  Future<void> _changePassword(BuildContext context, WidgetRef ref) async {
    final password = await showGlassPrompt(
      context,
      title: '更改数据库密码',
      message: '修改 MariaDB root 密码（需先启动 MariaDB），只能包含字母和数字，至少 8 位。',
      hintText: '新密码',
      confirmLabel: '修改',
    );
    if (password == null || !context.mounted) return;
    if (!RegExp(r'^[A-Za-z0-9]{8,}$').hasMatch(password)) {
      showGlassSnack(context, '密码只能包含字母和数字，至少 8 位');
      return;
    }
    try {
      await ref.read(engineProvider).changeMysqlPassword(password);
      if (!context.mounted) return;
      await ref.read(settingsProvider.notifier).reload();
      if (context.mounted) showGlassSnack(context, '数据库密码已修改');
    } catch (e) {
      if (context.mounted) showGlassSnack(context, describeError(e));
    }
  }

  Future<void> _noipUpdate(BuildContext context, WidgetRef ref) async {
    try {
      final reply = await ref.read(engineProvider).noipUpdate();
      if (context.mounted) showGlassSnack(context, 'No-IP：$reply');
    } catch (e) {
      if (context.mounted) showGlassSnack(context, describeError(e));
    }
  }

  Future<void> _showNoipDialog(BuildContext context, WidgetRef ref) async {
    final saved = await showDialog<bool>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.55),
      builder: (_) => _NoipDialog(settings: settings),
    );
    if (saved == true && context.mounted) {
      showGlassSnack(context, 'No-IP 设置已保存');
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final onSurface = Theme.of(context).colorScheme.onSurface;
    return GlassCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(
                Icons.handyman_outlined,
                size: 18,
                color: GlassColors.amber,
              ),
              const SizedBox(width: 8),
              const Text(
                '辅助工具',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Divider(height: 1, color: Colors.white.withValues(alpha: 0.10)),
          _AuxRow(
            icon: Icons.admin_panel_settings_outlined,
            color: GlassColors.violet,
            title: 'PhpMyAdmin',
            subtitle: '浏览器打开数据库管理页面',
            onTap: () => _openWebTool(context, ref, '/phpmyadmin/'),
          ),
          _AuxRow(
            icon: Icons.storage_rounded,
            color: GlassColors.cyan,
            title: 'Adminer',
            subtitle: '轻量级数据库管理（单文件）',
            onTap: () => _openWebTool(context, ref, '/adminer.php'),
          ),
          _AuxRow(
            icon: Icons.edit_note_rounded,
            color: GlassColors.mint,
            title: 'Editor',
            subtitle: '打开文件管理，编辑站点文件',
            onTap: () => ref.read(homeTabProvider.notifier).select(1),
          ),
          _AuxRow(
            icon: Icons.alt_route_rounded,
            color: GlassColors.amber,
            title: '端口路由',
            subtitle: '把本机端口反向代理到其他地址（经 Nginx）',
            onTap: () => showDialog<void>(
              context: context,
              barrierColor: Colors.black.withValues(alpha: 0.55),
              builder: (_) => const _ProxyRoutesDialog(),
            ),
          ),
          _AuxRow(
            icon: Icons.public_rounded,
            color: GlassColors.cyan,
            title: 'WebFace',
            subtitle: '在浏览器中打开 GlassWeb 导航页',
            onTap: () => _openWebTool(context, ref, '/webface.php'),
          ),
          _AuxRow(
            icon: Icons.password_rounded,
            color: GlassColors.red,
            title: '更改密码',
            subtitle: '修改 MariaDB root 密码',
            onTap: () => _changePassword(context, ref),
          ),
          Container(
            padding: const EdgeInsets.only(top: 10, left: 2, bottom: 2),
            child: Text(
              'No-IP',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: onSurface.withValues(alpha: 0.5),
              ),
            ),
          ),
          _AuxRow(
            icon: Icons.tune_rounded,
            color: GlassColors.violet,
            title: '设置',
            subtitle: '主机名 / 用户名 / 密码',
            onTap: () => _showNoipDialog(context, ref),
          ),
          _AuxRow(
            icon: Icons.sync_rounded,
            color: GlassColors.mint,
            title: '更新IP',
            subtitle: '向 No-IP 上报当前公网 IP',
            onTap: () => _noipUpdate(context, ref),
          ),
        ],
      ),
    );
  }
}

class _AuxRow extends StatelessWidget {
  const _AuxRow({
    required this.icon,
    required this.color,
    required this.title,
    this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final Color color;
  final String title;
  final String? subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final onSurface = Theme.of(context).colorScheme.onSurface;
    return GlassPressable(
      onTap: onTap,
      scale: 0.985,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                color: color.withValues(alpha: 0.14),
                border: Border.all(color: color.withValues(alpha: 0.28)),
              ),
              child: Icon(icon, size: 18, color: color),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (subtitle != null) ...[
                    const SizedBox(height: 2),
                    Text(
                      subtitle!,
                      style: TextStyle(
                        fontSize: 11.5,
                        height: 1.35,
                        color: onSurface.withValues(alpha: 0.55),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            Icon(
              Icons.chevron_right_rounded,
              size: 20,
              color: onSurface.withValues(alpha: 0.45),
            ),
          ],
        ),
      ),
    );
  }
}

class _NoipDialog extends ConsumerStatefulWidget {
  const _NoipDialog({required this.settings});

  final EngineSettings settings;

  @override
  ConsumerState<_NoipDialog> createState() => _NoipDialogState();
}

class _NoipDialogState extends ConsumerState<_NoipDialog> {
  late final TextEditingController _host = TextEditingController(
    text: widget.settings.noipHostname,
  );
  late final TextEditingController _user = TextEditingController(
    text: widget.settings.noipUser,
  );
  late final TextEditingController _pass = TextEditingController(
    text: widget.settings.noipPassword,
  );
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _host.dispose();
    _user.dispose();
    _pass.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(settingsProvider.notifier).apply({
        'noipHostname': _host.text.trim(),
        'noipUser': _user.text.trim(),
        'noipPassword': _pass.text,
      });
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = describeError(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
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
                'No-IP 设置',
                style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 6),
              Text(
                '用于动态域名解析：在 noip.com 创建的 Hostname 与账号（更新时需联网）。',
                style: TextStyle(
                  fontSize: 12,
                  height: 1.45,
                  color: Theme.of(context).colorScheme.onSurface
                      .withValues(alpha: 0.6),
                ),
              ),
              const SizedBox(height: 14),
              GlassTextField(
                controller: _host,
                hintText: '主机名，例如 name.ddns.net',
              ),
              const SizedBox(height: 10),
              GlassTextField(controller: _user, hintText: 'No-IP 用户名 / 邮箱'),
              const SizedBox(height: 10),
              GlassTextField(
                controller: _pass,
                hintText: 'No-IP 密码',
                obscureText: true,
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
                    label: _busy ? '保存中' : '保存',
                    style: GlassButtonStyle.primary,
                    compact: true,
                    onPressed: _busy ? null : _save,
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

class _ProxyRoutesDialog extends ConsumerStatefulWidget {
  const _ProxyRoutesDialog();

  @override
  ConsumerState<_ProxyRoutesDialog> createState() => _ProxyRoutesDialogState();
}

class _ProxyRoutesDialogState extends ConsumerState<_ProxyRoutesDialog> {
  List<ProxyRoute> _routes = const [];
  bool _loading = true;
  bool _busy = false;
  String? _error;
  final TextEditingController _port = TextEditingController();
  final TextEditingController _target = TextEditingController();

  @override
  void initState() {
    super.initState();
    _reload();
  }

  @override
  void dispose() {
    _port.dispose();
    _target.dispose();
    super.dispose();
  }

  Future<void> _reload() async {
    try {
      final routes = await ref.read(engineProvider).listProxyRoutes();
      if (!mounted) return;
      setState(() {
        _routes = routes;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = describeError(e);
      });
    }
  }

  Future<void> _add() async {
    if (_busy) return;
    final port = int.tryParse(_port.text.trim());
    final target = _target.text.trim();
    if (port == null || port < 1024 || port > 65535) {
      setState(() => _error = '监听端口必须在 1024–65535 之间');
      return;
    }
    if (!RegExp(r'^([A-Za-z0-9.\-]+|\[[0-9a-fA-F:]+]):(\d{1,5})$')
        .hasMatch(target)) {
      setState(() => _error = '目标地址格式应为 host:port，例如 127.0.0.1:3000');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(engineProvider).addProxyRoute(port: port, target: target);
      _port.clear();
      _target.clear();
      await _reload();
    } catch (e) {
      if (mounted) setState(() => _error = describeError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _remove(ProxyRoute route) async {
    try {
      await ref.read(engineProvider).removeProxyRoute(route.id);
      await _reload();
    } catch (e) {
      if (mounted) setState(() => _error = describeError(e));
    }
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
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              '端口路由',
              style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 6),
            Text(
              '把本机端口反向代理到其他地址（由 Nginx 提供，需启动 Nginx）。',
              style: TextStyle(
                fontSize: 12,
                height: 1.45,
                color: onSurface.withValues(alpha: 0.6),
              ),
            ),
            const SizedBox(height: 12),
            if (_loading)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 16),
                child: Center(
                  child: SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                ),
              )
            else if (_routes.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(
                  '还没有端口路由',
                  style: TextStyle(
                    fontSize: 12.5,
                    color: onSurface.withValues(alpha: 0.55),
                  ),
                ),
              )
            else
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 160),
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final route in _routes)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                '127.0.0.1:${route.port}  →  ${route.target}',
                                style: const TextStyle(
                                  fontFamily: 'monospace',
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            GlassIconButton(
                              icon: Icons.delete_outline_rounded,
                              tooltip: '删除',
                              size: 32,
                              danger: true,
                              onPressed: () => _remove(route),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            const SizedBox(height: 12),
            Row(
              children: [
                SizedBox(
                  width: 96,
                  child: GlassTextField(
                    controller: _port,
                    hintText: '端口',
                    keyboardType: TextInputType.number,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: GlassTextField(
                    controller: _target,
                    hintText: '目标 host:port，如 127.0.0.1:3000',
                  ),
                ),
              ],
            ),
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(
                _error!,
                style: const TextStyle(fontSize: 12.5, color: GlassColors.red),
              ),
            ],
            const SizedBox(height: 14),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                GlassButton(
                  label: '关闭',
                  style: GlassButtonStyle.ghost,
                  compact: true,
                  onPressed: () => Navigator.of(context).pop(),
                ),
                const SizedBox(width: 10),
                GlassButton(
                  label: _busy ? '添加中' : '添加路由',
                  style: GlassButtonStyle.primary,
                  compact: true,
                  onPressed: _busy ? null : _add,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
