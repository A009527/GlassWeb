import 'package:material_ui/material_ui.dart';

import 'glass_button.dart';
import 'glass_card.dart';
import 'glass_text_field.dart';

/// Glass-styled confirmation dialog. Resolves to true when confirmed.
Future<bool?> showGlassConfirm(
  BuildContext context, {
  required String title,
  required String message,
  String confirmLabel = '确定',
  String cancelLabel = '取消',
  bool danger = false,
}) {
  return showDialog<bool>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: 0.55),
    builder: (ctx) => Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24),
      child: GlassCard(
        radius: 28,
        padding: const EdgeInsets.all(22),
        blurSigma: 20,
        solid: true,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 10),
            Text(
              message,
              style: TextStyle(
                fontSize: 14.5,
                height: 1.5,
                color: Theme.of(ctx).colorScheme.onSurface
                    .withValues(alpha: 0.82),
              ),
            ),
            const SizedBox(height: 22),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                GlassButton(
                  label: cancelLabel,
                  style: GlassButtonStyle.ghost,
                  compact: true,
                  onPressed: () => Navigator.of(ctx).pop(false),
                ),
                const SizedBox(width: 10),
                GlassButton(
                  label: confirmLabel,
                  style: danger
                      ? GlassButtonStyle.danger
                      : GlassButtonStyle.primary,
                  compact: true,
                  onPressed: () => Navigator.of(ctx).pop(true),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}

/// Glass-styled single-line text prompt. Returns the trimmed text or null.
Future<String?> showGlassPrompt(
  BuildContext context, {
  required String title,
  String? message,
  String? hintText,
  String initialValue = '',
  String confirmLabel = '确定',
  TextInputType? keyboardType,
}) {
  return showDialog<String>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: 0.55),
    builder: (ctx) => _GlassPromptDialog(
      title: title,
      message: message,
      hintText: hintText,
      initialValue: initialValue,
      confirmLabel: confirmLabel,
      keyboardType: keyboardType,
    ),
  );
}

class _GlassPromptDialog extends StatefulWidget {
  const _GlassPromptDialog({
    required this.title,
    this.message,
    this.hintText,
    this.initialValue = '',
    this.confirmLabel = '确定',
    this.keyboardType,
  });

  final String title;
  final String? message;
  final String? hintText;
  final String initialValue;
  final String confirmLabel;
  final TextInputType? keyboardType;

  @override
  State<_GlassPromptDialog> createState() => _GlassPromptDialogState();
}

class _GlassPromptDialogState extends State<_GlassPromptDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initialValue,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24),
      child: GlassCard(
        radius: 28,
        padding: const EdgeInsets.all(22),
        blurSigma: 20,
        solid: true,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.title,
              style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700),
            ),
            if (widget.message != null) ...[
              const SizedBox(height: 8),
              Text(
                widget.message!,
                style: TextStyle(
                  fontSize: 14,
                  height: 1.45,
                  color: Theme.of(context).colorScheme.onSurface
                      .withValues(alpha: 0.78),
                ),
              ),
            ],
            const SizedBox(height: 16),
            GlassTextField(
              controller: _controller,
              hintText: widget.hintText,
              keyboardType: widget.keyboardType,
              autofocus: true,
              onSubmitted: (value) => Navigator.of(context).pop(value.trim()),
            ),
            const SizedBox(height: 20),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                GlassButton(
                  label: '取消',
                  style: GlassButtonStyle.ghost,
                  compact: true,
                  onPressed: () => Navigator.of(context).pop(),
                ),
                const SizedBox(width: 10),
                GlassButton(
                  label: widget.confirmLabel,
                  style: GlassButtonStyle.primary,
                  compact: true,
                  onPressed: () =>
                      Navigator.of(context).pop(_controller.text.trim()),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
