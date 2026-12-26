import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/theme.dart';
import '../../../core/format.dart';
import '../../../core/models.dart';
import '../../../core/providers.dart';
import '../../../core/snack.dart';
import '../../../widgets/glass/glass.dart';
import '../../onboarding/application/rootfs_controller.dart';
import '../application/settings_controller.dart';
import 'aux_tools_card.dart';

Future<void> _updateSettings(
  BuildContext context,
  WidgetRef ref,
  Map<String, dynamic> values, {
  String? success,
}) async {
  try {
    await ref.read(settingsProvider.notifier).apply(values);
    if (success != null && context.mounted) showGlassSnack(context, success);
  } catch (e) {
    if (context.mounted) showGlassSnack(context, describeError(e));
  }
}

class SettingsPage extends ConsumerWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider).asData?.value;
    final rootfs = ref.watch(rootfsProvider);
    final info = ref.watch(engineInfoProvider).asData?.value;
    final onSurface = Theme.of(context).colorScheme.onSurface;

    return SafeArea(
      bottom: false,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 18, 16, 118),
        children: [
          const Text(
            '设置',
            style: TextStyle(
              fontSize: 28,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.3,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            '端口、网络、后台保活与 rootfs 管理',
            style: TextStyle(
              fontSize: 12.5,
              color: onSurface.withValues(alpha: 0.6),
            ),
          ),
          const SizedBox(height: 16),
          if (settings == null)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 40),
              child: Center(child: CircularProgressIndicator(strokeWidth: 2.4)),
            )
          else ...[
            _PortsCard(settings: settings),
            const SizedBox(height: 12),
            _NetworkCard(settings: settings),
            const SizedBox(height: 12),
            _BackgroundCard(settings: settings),
          ],
          const SizedBox(height: 12),
          _RootfsCard(rootfs: rootfs, info: info),
          if (settings != null) ...[
            const SizedBox(height: 12),
            _FtpCard(settings: settings),
            const SizedBox(height: 12),
            AuxToolsCard(settings: settings),
            const SizedBox(height: 12),
            _DatabaseCard(settings: settings),
          ],
          if (info != null) ...[
            const SizedBox(height: 12),
            _AboutCard(info: info),
          ],
        ],
      ),
    );
  }
}

// ------------------------------------------------------------------ section

class _SectionCard extends StatelessWidget {
  const _SectionCard({
    required this.title,
    required this.icon,
    required this.color,
    required this.child,
  });

  final String title;
  final IconData icon;
  final Color color;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return GlassCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(icon, size: 18, color: color),
              const SizedBox(width: 8),
              Text(
                title,
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          child,
        ],
      ),
    );
  }
}

class _SettingRow extends StatelessWidget {
  const _SettingRow({required this.label, this.subtitle, this.trailing});

  final String label;
  final String? subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final onSurface = Theme.of(context).colorScheme.onSurface;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (subtitle != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    subtitle!,
                    style: TextStyle(
                      fontSize: 11.5,
                      height: 1.4,
                      color: onSurface.withValues(alpha: 0.55),
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (trailing != null) ...[const SizedBox(width: 12), trailing!],
        ],
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final onSurface = Theme.of(context).colorScheme.onSurface;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 82,
            child: Text(
              label,
              style: TextStyle(
                fontSize: 12.5,
                color: onSurface.withValues(alpha: 0.55),
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w500,
                height: 1.4,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// -------------------------------------------------------------------- ports

class _PortsCard extends ConsumerStatefulWidget {
  const _PortsCard({required this.settings});

  final EngineSettings settings;

  @override
  ConsumerState<_PortsCard> createState() => _PortsCardState();
}

class _PortsCardState extends ConsumerState<_PortsCard> {
  late final TextEditingController _nginx = TextEditingController(
    text: '${widget.settings.nginxPort}',
  );
  late final TextEditingController _apache = TextEditingController(
    text: '${widget.settings.apachePort}',
  );
  late final TextEditingController _php = TextEditingController(
    text: '${widget.settings.phpPort}',
  );
  late final TextEditingController _mysql = TextEditingController(
    text: '${widget.settings.mysqlPort}',
  );

  @override
  void dispose() {
    _nginx.dispose();
    _apache.dispose();
    _php.dispose();
    _mysql.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final nginx = int.tryParse(_nginx.text.trim());
    final apache = int.tryParse(_apache.text.trim());
    final php = int.tryParse(_php.text.trim());
    final mysql = int.tryParse(_mysql.text.trim());
    final error = PortValidator.validateAll(
      nginx: nginx,
      apache: apache,
      php: php,
      mysql: mysql,
    );
    if (error != null) {
      showGlassSnack(context, error);
      return;
    }
    await _updateSettings(context, ref, {
      'nginxPort': nginx,
      'apachePort': apache,
      'phpPort': php,
      'mysqlPort': mysql,
    }, success: '端口已保存，重启服务后生效');
  }

  @override
  Widget build(BuildContext context) {
    return _SectionCard(
      title: '端口设置',
      icon: Icons.settings_ethernet_rounded,
      color: GlassColors.cyan,
      child: Column(
        children: [
          _PortField(label: 'Nginx', controller: _nginx),
          _PortField(label: 'Apache', controller: _apache),
          _PortField(label: 'PHP-FPM', controller: _php),
          _PortField(label: 'MariaDB', controller: _mysql),
          const SizedBox(height: 6),
          GlassButton(
            label: '保存端口',
            icon: Icons.save_outlined,
            style: GlassButtonStyle.primary,
            compact: true,
            onPressed: _save,
          ),
        ],
      ),
    );
  }
}

class _PortField extends StatelessWidget {
  const _PortField({required this.label, required this.controller});

  final String label;
  final TextEditingController controller;

  @override
  Widget build(BuildContext context) {
    final onSurface = Theme.of(context).colorScheme.onSurface;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                fontSize: 14,
                color: onSurface.withValues(alpha: 0.85),
              ),
            ),
          ),
          SizedBox(
            width: 118,
            child: GlassTextField(
              controller: controller,
              keyboardType: TextInputType.number,
              textStyle: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                fontFamily: 'monospace',
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ------------------------------------------------------------------ network

class _NetworkCard extends ConsumerWidget {
  const _NetworkCard({required this.settings});

  final EngineSettings settings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return _SectionCard(
      title: '网络',
      icon: Icons.wifi_rounded,
      color: GlassColors.mint,
      child: _SettingRow(
        label: '局域网访问',
        subtitle: '默认只监听 127.0.0.1；开启后同一 Wi-Fi 下的设备可以访问你的站点，请只在可信网络中使用',
        trailing: Switch(
          value: settings.lanEnabled,
          onChanged: (value) async {
            if (value) {
              final confirmed = await showGlassConfirm(
                context,
                title: '开启局域网访问？',
                message:
                    '开启后，同一局域网内的其他设备可以通过你的手机 IP 访问托管的网站（包括数据库接口）。'
                    '请确认当前 Wi-Fi 可信，开启后记得关闭。',
                confirmLabel: '仍然开启',
                danger: true,
              );
              if (confirmed != true || !context.mounted) return;
            }
            await _updateSettings(context, ref, {'lanEnabled': value});
          },
        ),
      ),
    );
  }
}

// --------------------------------------------------------------- background

class _BackgroundCard extends ConsumerWidget {
  const _BackgroundCard({required this.settings});

  final EngineSettings settings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final onSurface = Theme.of(context).colorScheme.onSurface;
    const modes = [('dark', '深色'), ('light', '浅色'), ('system', '跟随系统')];
    return _SectionCard(
      title: '后台与外观',
      icon: Icons.opacity_rounded,
      color: GlassColors.violet,
      child: Column(
        children: [
          _SettingRow(
            label: '保持唤醒',
            subtitle: '服务运行时持有 WakeLock，息屏后仍保持响应（会增加耗电）',
            trailing: Switch(
              value: settings.keepAwake,
              onChanged: (value) =>
                  _updateSettings(context, ref, {'keepAwake': value}),
            ),
          ),
          _SettingRow(
            label: '减弱动态效果',
            subtitle: '关闭背景流体动画与状态脉冲，适合低端设备',
            trailing: Switch(
              value: settings.reducedMotion,
              onChanged: (value) =>
                  _updateSettings(context, ref, {'reducedMotion': value}),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Text(
                '主题',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: onSurface,
                ),
              ),
              const Spacer(),
              for (final mode in modes) ...[
                const SizedBox(width: 6),
                GlassChoiceChip(
                  label: mode.$2,
                  selected: settings.themeMode == mode.$1,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 7,
                  ),
                  fontSize: 12,
                  onTap: () =>
                      _updateSettings(context, ref, {'themeMode': mode.$1}),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

// ------------------------------------------------------------------- rootfs

class _RootfsCard extends ConsumerWidget {
  const _RootfsCard({required this.rootfs, required this.info});

  final RootfsState rootfs;
  final EngineInfo? info;

  Future<void> _repair(BuildContext context, WidgetRef ref) async {
    final confirmed = await showGlassConfirm(
      context,
      title: '修复 / 重装 rootfs？',
      message:
          '将重新下载并校验当前版本的组件包，然后替换现有运行环境。'
          '站点文件与数据库数据不会被修改。',
      confirmLabel: '开始修复',
    );
    if (confirmed != true || !context.mounted) return;
    final error = await ref.read(rootfsProvider.notifier).repair();
    if (error != null && context.mounted) showGlassSnack(context, error);
  }

  Future<void> _rollback(BuildContext context, WidgetRef ref) async {
    final confirmed = await showGlassConfirm(
      context,
      title: '回滚到上一版本？',
      message: '将把 rootfs 恢复到更新前的版本，站点文件与数据库数据保持不变。',
      confirmLabel: '回滚',
      danger: true,
    );
    if (confirmed != true || !context.mounted) return;
    final error = await ref.read(rootfsProvider.notifier).rollback();
    if (!context.mounted) return;
    if (error != null) {
      showGlassSnack(context, error);
    } else {
      showGlassSnack(context, '已回滚到上一版本');
    }
  }

  Future<void> _checkIntegrity(BuildContext context, WidgetRef ref) async {
    final result = await ref.read(rootfsProvider.notifier).checkIntegrity();
    if (result == null || !context.mounted) return;
    if (result.ok) {
      showGlassSnack(context, '完整性校验通过，关键文件与安装时一致');
      return;
    }
    final repair = await showGlassConfirm(
      context,
      title: 'rootfs 校验失败',
      message: result.problems.join('\n'),
      confirmLabel: '立即修复',
      danger: true,
    );
    if (repair == true && context.mounted) await _repair(context, ref);
  }

  Future<void> _importLocal(BuildContext context, WidgetRef ref) async {
    final controller = ref.read(rootfsProvider.notifier);
    final picked = await controller.pickLocalMirror();
    if (!context.mounted) return;
    if (!picked) {
      final error = ref.read(rootfsProvider).error;
      if (error != null) showGlassSnack(context, error);
      return;
    }
    final confirmed = await showGlassConfirm(
      context,
      title: '从本地目录安装？',
      message:
          '将使用所选目录中的 manifest.json 与组件包重新安装数据 rootfs，'
          '站点文件与数据库数据不受影响。',
      confirmLabel: '开始安装',
    );
    if (confirmed != true || !context.mounted) return;
    await controller.install(url: ref.read(rootfsProvider).manifestUrl);
  }

  Future<void> _changeMirror(BuildContext context, WidgetRef ref) async {
    final url = await showGlassPrompt(
      context,
      title: '更换镜像地址',
      message: '填写 rootfs manifest.json 的地址',
      hintText: 'https://…/manifest.json',
      initialValue: rootfs.manifestUrl,
      confirmLabel: '保存',
      keyboardType: TextInputType.url,
    );
    if (url == null || !context.mounted) return;
    if (!url.startsWith('http://') && !url.startsWith('https://')) {
      showGlassSnack(context, '镜像地址必须以 http:// 或 https:// 开头');
      return;
    }
    await _updateSettings(context, ref, {
      'manifestUrl': url,
    }, success: '镜像地址已更新');
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = rootfs.status;
    final onSurface = Theme.of(context).colorScheme.onSurface;
    final progress = rootfs.progress;
    final installing = rootfs.installing;
    final integrity = rootfs.integrity;
    return _SectionCard(
      title: 'rootfs 运行时',
      icon: Icons.inventory_2_outlined,
      color: GlassColors.violet,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _InfoRow(label: '版本', value: status?.installedVersion ?? '未安装'),
          _InfoRow(label: '安装时间', value: formatDateTime(status?.installedAt)),
          _InfoRow(label: '架构', value: status?.arch ?? '-'),
          _InfoRow(
            label: '镜像地址',
            value: rootfs.manifestUrl.isEmpty ? '-' : rootfs.manifestUrl,
          ),
          const SizedBox(height: 8),
          if (installing) ...[
            GlassProgressBar(
              value: progress?.percent == null
                  ? null
                  : progress!.percent! / 100,
            ),
            const SizedBox(height: 8),
            Text(
              '${progress?.phaseLabel ?? '处理中'}：${progress?.message ?? ''}',
              style: TextStyle(
                fontSize: 12,
                color: onSurface.withValues(alpha: 0.7),
              ),
            ),
            const SizedBox(height: 8),
            GlassButton(
              label: '取消',
              style: GlassButtonStyle.ghost,
              compact: true,
              onPressed: () =>
                  ref.read(rootfsProvider.notifier).cancelInstall(),
            ),
          ] else ...[
            if (integrity != null) ...[
              Row(
                children: [
                  Icon(
                    integrity.ok
                        ? Icons.verified_rounded
                        : Icons.gpp_bad_rounded,
                    size: 16,
                    color: integrity.ok ? GlassColors.mint : GlassColors.red,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      integrity.ok
                          ? '最近一次完整性校验通过'
                          : '最近一次校验发现 ${integrity.problems.length} 个问题',
                      style: TextStyle(
                        fontSize: 12,
                        color: integrity.ok
                            ? GlassColors.mint
                            : GlassColors.red,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
            ],
            if (rootfs.error != null) ...[
              Text(
                rootfs.error!,
                style: const TextStyle(
                  fontSize: 12.5,
                  color: GlassColors.red,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 8),
            ],
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                GlassButton(
                  label: '检查完整性',
                  icon: Icons.fact_check_outlined,
                  style: GlassButtonStyle.primary,
                  compact: true,
                  onPressed: () => _checkIntegrity(context, ref),
                ),
                GlassButton(
                  label: '修复 / 重装',
                  icon: Icons.build_circle_outlined,
                  compact: true,
                  onPressed:
                      progress?.phase == 'error' || (status?.installed ?? false)
                      ? () => _repair(context, ref)
                      : null,
                ),
                GlassButton(
                  label: '回滚上一版本',
                  icon: Icons.undo_rounded,
                  compact: true,
                  onPressed: status?.canRollback == true
                      ? () => _rollback(context, ref)
                      : null,
                ),
                GlassButton(
                  label: '从本地目录导入',
                  icon: Icons.folder_open_rounded,
                  compact: true,
                  onPressed: installing
                      ? null
                      : () => _importLocal(context, ref),
                ),
                GlassButton(
                  label: '更换镜像地址',
                  icon: Icons.link_rounded,
                  style: GlassButtonStyle.ghost,
                  compact: true,
                  onPressed: () => _changeMirror(context, ref),
                ),
              ],
            ),
          ],
          if (status?.canRollback == true) ...[
            const SizedBox(height: 8),
            Text(
              '检测到上一版本，可在新版本出现问题时回滚。',
              style: TextStyle(
                fontSize: 11.5,
                color: onSurface.withValues(alpha: 0.5),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

// ----------------------------------------------------------------- database

class _DatabaseCard extends StatefulWidget {
  const _DatabaseCard({required this.settings});

  final EngineSettings settings;

  @override
  State<_DatabaseCard> createState() => _DatabaseCardState();
}

class _DatabaseCardState extends State<_DatabaseCard> {
  bool _obscure = true;

  @override
  Widget build(BuildContext context) {
    final password = widget.settings.mysqlRootPassword;
    return _SectionCard(
      title: '数据库',
      icon: Icons.storage_rounded,
      color: GlassColors.amber,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _InfoRow(label: '主机', value: '127.0.0.1'),
          _InfoRow(label: '端口', value: '${widget.settings.mysqlPort}'),
          _InfoRow(label: '用户名', value: 'root'),
          const SizedBox(height: 4),
          Row(
            children: [
              Text(
                '密码',
                style: TextStyle(
                  fontSize: 12.5,
                  color: Theme.of(context).colorScheme.onSurface
                      .withValues(alpha: 0.55),
                ),
              ),
              const SizedBox(width: 30),
              Expanded(
                child: Text(
                  _obscure ? '••••••••••••••••' : password,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    fontFamily: 'monospace',
                  ),
                ),
              ),
              GlassIconButton(
                icon: _obscure
                    ? Icons.visibility_outlined
                    : Icons.visibility_off_outlined,
                tooltip: _obscure ? '显示密码' : '隐藏密码',
                size: 34,
                onPressed: () => setState(() => _obscure = !_obscure),
              ),
              const SizedBox(width: 6),
              GlassIconButton(
                icon: Icons.copy_rounded,
                tooltip: '复制密码',
                size: 34,
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: password));
                  if (context.mounted) showGlassSnack(context, '已复制 root 密码');
                },
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            '首次初始化 MariaDB 时自动生成的随机密码，示例站点通过环境变量读取，无需手动配置。',
            style: TextStyle(
              fontSize: 11.5,
              height: 1.45,
              color: Theme.of(context).colorScheme.onSurface
                  .withValues(alpha: 0.5),
            ),
          ),
        ],
      ),
    );
  }
}

// -------------------------------------------------------------------- about

class _AboutCard extends StatelessWidget {
  const _AboutCard({required this.info});

  final EngineInfo info;

  @override
  Widget build(BuildContext context) {
    return _SectionCard(
      title: '关于',
      icon: Icons.info_outline_rounded,
      color: GlassColors.cyan,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _InfoRow(label: '版本', value: 'GlassWeb ${info.appVersion}'),
          _InfoRow(
            label: 'ABI',
            value: info.abis.isEmpty ? info.abi : info.abis.join(' / '),
          ),
          _InfoRow(label: '站点目录', value: info.sitesDir),
          _InfoRow(label: '数据目录', value: info.dataDir),
          _InfoRow(label: 'rootfs 目录', value: info.rootfsDir),
          const SizedBox(height: 6),
          Text(
            '免 Root 运行；所有数据保存在应用私有目录，卸载应用时会被一并清除。',
            style: TextStyle(
              fontSize: 11.5,
              height: 1.45,
              color: Theme.of(context).colorScheme.onSurface
                  .withValues(alpha: 0.5),
            ),
          ),
        ],
      ),
    );
  }
}

class _FtpCard extends ConsumerStatefulWidget {
  const _FtpCard({required this.settings});

  final EngineSettings settings;

  @override
  ConsumerState<_FtpCard> createState() => _FtpCardState();
}

class _FtpCardState extends ConsumerState<_FtpCard> {
  late final TextEditingController _port = TextEditingController(
    text: '${widget.settings.ftpPort}',
  );
  late final TextEditingController _user = TextEditingController(
    text: widget.settings.ftpUser,
  );
  late final TextEditingController _pass = TextEditingController(
    text: widget.settings.ftpPassword,
  );
  bool _obscure = true;

  @override
  void dispose() {
    _port.dispose();
    _user.dispose();
    _pass.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final port = int.tryParse(_port.text.trim());
    final user = _user.text.trim();
    final pass = _pass.text;
    if (port == null || port < 1024 || port > 65535) {
      showGlassSnack(context, 'FTP 端口必须在 1024–65535 之间');
      return;
    }
    if (!RegExp(r'^[A-Za-z0-9_.-]{1,32}$').hasMatch(user)) {
      showGlassSnack(context, 'FTP 用户名只能包含字母、数字、点、下划线和短横线');
      return;
    }
    if (pass.length < 4 || pass.length > 64) {
      showGlassSnack(context, 'FTP 密码长度需为 4–64 位');
      return;
    }
    await _updateSettings(context, ref, {
      'ftpPort': port,
      'ftpUser': user,
      'ftpPassword': pass,
    }, success: 'FTP 设置已保存');
  }

  @override
  Widget build(BuildContext context) {
    final onSurface = Theme.of(context).colorScheme.onSurface;
    return _SectionCard(
      title: 'FTP 服务器',
      icon: Icons.import_export_rounded,
      color: GlassColors.mint,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '端口',
                    style: TextStyle(
                      fontSize: 14,
                      color: onSurface.withValues(alpha: 0.85),
                    ),
                  ),
                ),
                SizedBox(
                  width: 118,
                  child: GlassTextField(
                    controller: _port,
                    keyboardType: TextInputType.number,
                    textStyle: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      fontFamily: 'monospace',
                    ),
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '用户名',
                    style: TextStyle(
                      fontSize: 14,
                      color: onSurface.withValues(alpha: 0.85),
                    ),
                  ),
                ),
                SizedBox(
                  width: 160,
                  child: GlassTextField(controller: _user, monospace: true),
                ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: GlassTextField(
                  controller: _pass,
                  obscureText: _obscure,
                  monospace: true,
                  hintText: '密码',
                ),
              ),
              const SizedBox(width: 6),
              GlassIconButton(
                icon: _obscure
                    ? Icons.visibility_outlined
                    : Icons.visibility_off_outlined,
                tooltip: _obscure ? '显示密码' : '隐藏密码',
                size: 38,
                onPressed: () => setState(() => _obscure = !_obscure),
              ),
              const SizedBox(width: 6),
              GlassIconButton(
                icon: Icons.copy_rounded,
                tooltip: '复制密码',
                size: 38,
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: _pass.text));
                  if (context.mounted) showGlassSnack(context, '已复制 FTP 密码');
                },
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            'FTP 客户端连接 127.0.0.1:<端口>，根目录为站点目录（sites），可读写；'
            '开启局域网访问时同一 Wi-Fi 的设备也可连接。启动后会在仪表盘 FTP 卡片显示地址。',
            style: TextStyle(
              fontSize: 11.5,
              height: 1.45,
              color: onSurface.withValues(alpha: 0.5),
            ),
          ),
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerLeft,
            child: GlassButton(
              label: '保存 FTP 设置',
              icon: Icons.save_outlined,
              style: GlassButtonStyle.primary,
              compact: true,
              onPressed: _save,
            ),
          ),
        ],
      ),
    );
  }
}
