import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/theme.dart';
import '../../../core/engine_client.dart';
import '../../../core/format.dart';
import '../../../core/providers.dart';
import '../../../core/snack.dart';
import '../../../widgets/glass/glass.dart';
import '../../settings/application/settings_controller.dart';
import 'syntax_highlighter.dart';

/// Full-screen text editor with syntax highlighting and save support.
class FileEditorPage extends ConsumerStatefulWidget {
  const FileEditorPage({super.key, required this.path});

  /// Path relative to the site document root.
  final String path;

  @override
  ConsumerState<FileEditorPage> createState() => _FileEditorPageState();
}

class _FileEditorPageState extends ConsumerState<FileEditorPage> {
  late final HighlightingTextEditingController _controller =
      HighlightingTextEditingController(
        language: SyntaxHighlighter.languageFor(widget.path),
      );
  bool _loading = true;
  bool _saving = false;
  bool _truncated = false;
  String? _error;

  String get _fileName {
    final slash = widget.path.lastIndexOf('/');
    return slash < 0 ? widget.path : widget.path.substring(slash + 1);
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final content = await ref.read(engineProvider).readTextFile(widget.path);
      if (!mounted) return;
      _controller.text = content.content;
      setState(() {
        _loading = false;
        _truncated = content.truncated;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e is EngineException ? e.message : e.toString();
      });
    }
  }

  Future<void> _save() async {
    if (_saving || _truncated) return;
    setState(() => _saving = true);
    try {
      await ref
          .read(engineProvider)
          .writeTextFile(widget.path, _controller.text);
      if (!mounted) return;
      showGlassSnack(context, '已保存 $_fileName');
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      showGlassSnack(context, e is EngineException ? e.message : e.toString());
      setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final reducedMotion = ref.watch(reducedMotionProvider);
    final onSurface = Theme.of(context).colorScheme.onSurface;
    return GlassBackground(
      animate: !reducedMotion,
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          leadingWidth: 64,
          leading: Center(
            child: GlassIconButton(
              icon: Icons.arrow_back_rounded,
              tooltip: '返回',
              onPressed: () => Navigator.of(context).maybePop(),
            ),
          ),
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _fileName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
              Text(
                widget.path,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.5,
                  color: onSurface.withValues(alpha: 0.55),
                ),
              ),
            ],
          ),
          actions: [
            Padding(
              padding: const EdgeInsets.only(right: 16),
              child: GlassButton(
                label: _saving ? '保存中' : '保存',
                icon: Icons.save_rounded,
                style: GlassButtonStyle.primary,
                compact: true,
                onPressed: _loading || _saving || _truncated || _error != null
                    ? null
                    : _save,
              ),
            ),
          ],
        ),
        body: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            child: _buildBody(),
          ),
        ),
      ),
    );
  }

  Widget _buildBody() {
    if (_loading) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2.4));
    }
    if (_error != null) {
      return Center(
        child: GlassCard(
          tint: GlassColors.red,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.error_outline_rounded,
                size: 32,
                color: GlassColors.red,
              ),
              const SizedBox(height: 10),
              Text(_error!, textAlign: TextAlign.center),
              const SizedBox(height: 14),
              GlassButton(label: '重试', compact: true, onPressed: _load),
            ],
          ),
        ),
      );
    }
    final onSurface = Theme.of(context).colorScheme.onSurface;
    return Column(
      children: [
        if (_truncated)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: GlassCard(
              tint: GlassColors.amber,
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  const Icon(
                    Icons.warning_amber_rounded,
                    size: 18,
                    color: GlassColors.amber,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '文件超过 ${formatBytes(512 * 1024)}，仅显示开头部分，已禁用保存以避免损坏原文件。',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: onSurface.withValues(alpha: 0.85),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        Expanded(
          child: GlassCard(
            padding: const EdgeInsets.all(14),
            radius: 22,
            child: TextField(
              controller: _controller,
              readOnly: _truncated,
              maxLines: null,
              expands: true,
              textAlignVertical: TextAlignVertical.top,
              style: TextStyle(
                fontFamily: 'monospace',
                fontSize: 13,
                height: 1.5,
                color: onSurface,
              ),
              cursorColor: GlassColors.cyan,
              decoration: const InputDecoration(
                border: InputBorder.none,
                isCollapsed: true,
              ),
            ),
          ),
        ),
      ],
    );
  }
}
