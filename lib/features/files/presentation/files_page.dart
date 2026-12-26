import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../../app/files_nav.dart';
import '../../../app/theme.dart';
import '../../../core/engine_client.dart';
import '../../../core/format.dart';
import '../../../core/models.dart';
import '../../../core/providers.dart';
import '../../../core/snack.dart';
import '../../../widgets/glass/glass.dart';
import 'file_editor_page.dart';

/// File browser rooted at the site document root (data/sites).
class FilesPage extends ConsumerStatefulWidget {
  const FilesPage({super.key});

  @override
  ConsumerState<FilesPage> createState() => _FilesPageState();
}

class _FilesPageState extends ConsumerState<FilesPage> {
  String _path = '';
  Future<List<FileEntry>>? _future;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _path = ref.read(filesPathProvider);
    _reload();
  }

  void _reload() {
    setState(() {
      _future = ref.read(engineProvider).listDir(_path);
    });
  }

  void _enter(String path) {
    ref.read(filesPathProvider.notifier).open(path);
    setState(() {
      _path = path;
      _future = ref.read(engineProvider).listDir(_path);
    });
  }

  String _join(String dir, String name) => dir.isEmpty ? name : '$dir/$name';

  Future<void> _runGuarded(
    Future<void> Function() action, {
    String? success,
  }) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
      if (success != null && mounted) showGlassSnack(context, success);
      if (mounted) _reload();
    } catch (e) {
      if (mounted) {
        showGlassSnack(
          context,
          e is EngineException ? e.message : e.toString(),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _createEntry() async {
    final kind = await showDialog<String>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.55),
      builder: (ctx) => Dialog(
        backgroundColor: Colors.transparent,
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
                '新建',
                style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 14),
              GlassButton(
                label: '新建文件',
                icon: Icons.note_add_outlined,
                expand: true,
                onPressed: () => Navigator.of(ctx).pop('file'),
              ),
              const SizedBox(height: 10),
              GlassButton(
                label: '新建文件夹',
                icon: Icons.create_new_folder_outlined,
                expand: true,
                onPressed: () => Navigator.of(ctx).pop('dir'),
              ),
              const SizedBox(height: 14),
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('取消'),
              ),
            ],
          ),
        ),
      ),
    );
    if (kind == null || !mounted) return;
    final name = await showGlassPrompt(
      context,
      title: kind == 'dir' ? '新建文件夹' : '新建文件',
      hintText: kind == 'dir' ? '文件夹名称' : '例如 index.php',
      confirmLabel: '创建',
    );
    if (name == null || name.isEmpty || !mounted) return;
    if (name.contains('/') ||
        name.contains('\\') ||
        name == '..' ||
        name == '.') {
      showGlassSnack(context, '名称不能包含 / 或 \\');
      return;
    }
    final target = _join(_path, name);
    await _runGuarded(
      () => kind == 'dir'
          ? ref.read(engineProvider).createDir(target)
          : ref.read(engineProvider).writeTextFile(target, ''),
      success: '已创建 $name',
    );
  }

  Future<void> _showEntryActions(FileEntry entry) async {
    final action = await showDialog<String>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.55),
      builder: (ctx) => Dialog(
        backgroundColor: Colors.transparent,
        child: GlassCard(
          radius: 28,
          padding: const EdgeInsets.all(20),
          blurSigma: 20,
          solid: true,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                entry.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 14),
              if (!entry.isDir) ...[
                GlassButton(
                  label: '编辑',
                  icon: Icons.edit_outlined,
                  expand: true,
                  onPressed: () => Navigator.of(ctx).pop('edit'),
                ),
                const SizedBox(height: 10),
              ],
              GlassButton(
                label: '重命名',
                icon: Icons.drive_file_rename_outline_rounded,
                expand: true,
                onPressed: () => Navigator.of(ctx).pop('rename'),
              ),
              const SizedBox(height: 10),
              GlassButton(
                label: '删除',
                icon: Icons.delete_outline_rounded,
                style: GlassButtonStyle.danger,
                expand: true,
                onPressed: () => Navigator.of(ctx).pop('delete'),
              ),
              const SizedBox(height: 12),
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('取消'),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || action == null) return;
    switch (action) {
      case 'edit':
        await _openFile(entry);
      case 'rename':
        final name = await showGlassPrompt(
          context,
          title: '重命名',
          initialValue: entry.name,
          confirmLabel: '保存',
        );
        if (name == null || name.isEmpty || name == entry.name || !mounted) {
          return;
        }
        await _runGuarded(
          () => ref.read(engineProvider).renamePath(entry.path, name),
          success: '已重命名为 $name',
        );
      case 'delete':
        final confirmed = await showGlassConfirm(
          context,
          title: '删除 ${entry.name}？',
          message: entry.isDir ? '该文件夹及其中的全部内容将被永久删除。' : '该文件将被永久删除。',
          confirmLabel: '删除',
          danger: true,
        );
        if (confirmed != true || !mounted) return;
        await _runGuarded(
          () => ref.read(engineProvider).deletePath(entry.path),
          success: '已删除 ${entry.name}',
        );
    }
  }

  Future<void> _openFile(FileEntry entry) async {
    await Navigator.of(context).push(
      MaterialPageRoute<bool>(builder: (_) => FileEditorPage(path: entry.path)),
    );
    if (mounted) _reload();
  }

  Future<void> _importArchive() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final result = await ref.read(engineProvider).importArchive();
      if (!mounted) return;
      if (result != null) showGlassSnack(context, '已导入 ${result.savedTo}');
      _reload();
    } catch (e) {
      if (mounted) {
        showGlassSnack(
          context,
          e is EngineException ? e.message : e.toString(),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _exportZip() async {
    final targetName = _path.isEmpty ? 'sites' : p.posix.basename(_path);
    await _runGuarded(() async {
      final result = await ref.read(engineProvider).exportZip(_path);
      if (mounted) {
        showGlassSnack(context, '已导出到 ${result.savedTo}（$targetName）');
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final info = ref.watch(engineInfoProvider).asData?.value;
    final onSurface = Theme.of(context).colorScheme.onSurface;
    // Jumping here from a website card switches the browsed folder.
    ref.listen<String>(filesPathProvider, (previous, next) {
      if (next != _path) {
        setState(() {
          _path = next;
          _future = ref.read(engineProvider).listDir(next);
        });
      }
    });
    final segments = _path.isEmpty ? const <String>[] : _path.split('/');

    return SafeArea(
      bottom: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 18, 16, 8),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        '文件管理',
                        style: TextStyle(
                          fontSize: 28,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.3,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        info?.sitesDir ?? '站点根目录',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: onSurface.withValues(alpha: 0.55),
                        ),
                      ),
                    ],
                  ),
                ),
                GlassIconButton(
                  icon: Icons.add_rounded,
                  tooltip: '新建',
                  onPressed: _busy ? null : _createEntry,
                ),
                const SizedBox(width: 8),
                GlassIconButton(
                  icon: Icons.file_open_rounded,
                  tooltip: '导入压缩包',
                  onPressed: _busy ? null : _importArchive,
                ),
                const SizedBox(width: 8),
                GlassIconButton(
                  icon: Icons.archive_outlined,
                  tooltip: '导出为 zip',
                  onPressed: _busy ? null : _exportZip,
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
                  _Breadcrumb(
                    label: '根目录',
                    onTap: _path.isEmpty ? null : () => _enter(''),
                  ),
                  for (var i = 0; i < segments.length; i++) ...[
                    Icon(
                      Icons.chevron_right_rounded,
                      size: 18,
                      color: onSurface.withValues(alpha: 0.45),
                    ),
                    _Breadcrumb(
                      label: segments[i],
                      onTap: i == segments.length - 1
                          ? null
                          : () => _enter(segments.sublist(0, i + 1).join('/')),
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),
          Expanded(
            child: FutureBuilder<List<FileEntry>>(
              future: _future,
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return const Center(
                    child: CircularProgressIndicator(strokeWidth: 2.4),
                  );
                }
                if (snapshot.hasError) {
                  final error = snapshot.error;
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: GlassCard(
                        tint: GlassColors.red,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.folder_off_outlined,
                              size: 34,
                              color: GlassColors.red,
                            ),
                            const SizedBox(height: 10),
                            Text(
                              error is EngineException
                                  ? error.message
                                  : '$error',
                              textAlign: TextAlign.center,
                            ),
                            const SizedBox(height: 14),
                            GlassButton(
                              label: '重试',
                              compact: true,
                              onPressed: _reload,
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                }
                final entries = snapshot.data ?? const <FileEntry>[];
                if (entries.isEmpty) {
                  return Center(
                    child: GlassCard(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.folder_open_rounded,
                            size: 38,
                            color: onSurface.withValues(alpha: 0.5),
                          ),
                          const SizedBox(height: 10),
                          Text(
                            '这里还是空的',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              color: onSurface.withValues(alpha: 0.8),
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '点击右上角 + 新建文件，或导入 zip / tar.gz 站点包',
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
                return RefreshIndicator(
                  onRefresh: () async => _reload(),
                  color: GlassColors.indigo,
                  backgroundColor: const Color(0xFF1B1F45),
                  child: ListView.separated(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 118),
                    itemCount: entries.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (context, index) {
                      final entry = entries[index];
                      return GlassCard(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                        radius: 20,
                        onTap: () {
                          if (entry.isDir) {
                            _enter(entry.path);
                          } else {
                            _openFile(entry);
                          }
                        },
                        onLongPress: () => _showEntryActions(entry),
                        child: Row(
                          children: [
                            Container(
                              width: 40,
                              height: 40,
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(13),
                                color:
                                    (entry.isDir
                                            ? GlassColors.amber
                                            : GlassColors.cyan)
                                        .withValues(alpha: 0.14),
                                border: Border.all(
                                  color:
                                      (entry.isDir
                                              ? GlassColors.amber
                                              : GlassColors.cyan)
                                          .withValues(alpha: 0.3),
                                ),
                              ),
                              child: Icon(
                                entry.isDir
                                    ? Icons.folder_rounded
                                    : _fileIcon(entry.name),
                                size: 21,
                                color: entry.isDir
                                    ? GlassColors.amber
                                    : GlassColors.cyan,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    entry.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 14.5,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    entry.isDir
                                        ? '文件夹'
                                        : '${formatBytes(entry.size)} · ${formatDateTime(entry.modified)}',
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      color: onSurface.withValues(alpha: 0.55),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            GlassIconButton(
                              icon: Icons.more_vert_rounded,
                              tooltip: '更多',
                              size: 32,
                              onPressed: () => _showEntryActions(entry),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  IconData _fileIcon(String name) {
    final lower = name.toLowerCase();
    if (lower.endsWith('.php')) return Icons.code_rounded;
    if (lower.endsWith('.html') || lower.endsWith('.htm')) {
      return Icons.html_rounded;
    }
    if (lower.endsWith('.css')) return Icons.css_rounded;
    if (lower.endsWith('.js') || lower.endsWith('.mjs')) {
      return Icons.javascript_rounded;
    }
    if (lower.endsWith('.json')) return Icons.data_object_rounded;
    if (lower.endsWith('.md') || lower.endsWith('.txt')) {
      return Icons.description_outlined;
    }
    if (lower.endsWith('.png') ||
        lower.endsWith('.jpg') ||
        lower.endsWith('.jpeg') ||
        lower.endsWith('.gif') ||
        lower.endsWith('.webp') ||
        lower.endsWith('.svg')) {
      return Icons.image_outlined;
    }
    if (lower.endsWith('.zip') ||
        lower.endsWith('.tar') ||
        lower.endsWith('.gz')) {
      return Icons.archive_outlined;
    }
    return Icons.insert_drive_file_outlined;
  }
}

class _Breadcrumb extends StatelessWidget {
  const _Breadcrumb({required this.label, this.onTap});

  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final onSurface = Theme.of(context).colorScheme.onSurface;
    return GlassPressable(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          color: Colors.white.withValues(alpha: onTap == null ? 0.10 : 0.05),
          border: Border.all(
            color: Colors.white.withValues(alpha: onTap == null ? 0.20 : 0.10),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: onTap == null ? FontWeight.w700 : FontWeight.w500,
            color: onSurface.withValues(alpha: onTap == null ? 0.95 : 0.65),
          ),
        ),
      ),
    );
  }
}
