import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

/// Wraps a child with a press-scale animation. Used by glass buttons, nav items
/// and tappable cards instead of Material ink ripples.
class GlassPressable extends StatefulWidget {
  const GlassPressable({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.scale = 0.96,
  });

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final double scale;

  @override
  State<GlassPressable> createState() => _GlassPressableState();
}

class _GlassPressableState extends State<GlassPressable> {
  bool _pressed = false;

  void _setPressed(bool value) {
    if (_pressed == value) return;
    setState(() => _pressed = value);
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null || widget.onLongPress != null;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onTap == null
          ? null
          : () {
              _setPressed(false);
              widget.onTap!();
            },
      onLongPress: widget.onLongPress == null
          ? null
          : () {
              _setPressed(false);
              widget.onLongPress!();
            },
      onTapDown: enabled ? (_) => _setPressed(true) : null,
      onTapUp: enabled ? (_) => _setPressed(false) : null,
      onTapCancel: enabled ? () => _setPressed(false) : null,
      child: AnimatedScale(
        scale: _pressed ? widget.scale : 1.0,
        duration: const Duration(milliseconds: 120),
        curve: Curves.easeOut,
        child: widget.child,
      ),
    );
  }
}

/// Translucent glass container with a subtle highlight border.
///
/// [blurSigma] is opt-in (default 0 = no BackdropFilter): per-pixel backdrop
/// blur is expensive on mobile GPUs, so list items use only the translucent
/// gradient/border and dialogs opt into a real blur.
class GlassCard extends StatelessWidget {
  const GlassCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(18),
    this.margin,
    this.radius = 26,
    this.onTap,
    this.onLongPress,
    this.tint,
    this.blurSigma = 0,
    this.solid = false,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final EdgeInsetsGeometry? margin;
  final double radius;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final Color? tint;
  final double blurSigma;

  /// Dialogs / sheets use a nearly opaque surface so text stays readable over
  /// whatever list is behind them.
  final bool solid;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final top = solid
        ? (dark ? const Color(0xF21B2047) : const Color(0xF7FFFFFF))
        : tint != null
        ? tint!.withValues(alpha: dark ? 0.24 : 0.40)
        : Colors.white.withValues(alpha: dark ? 0.14 : 0.60);
    final bottom = solid
        ? (dark ? const Color(0xF2101433) : const Color(0xF2EEF1FF))
        : tint != null
        ? tint!.withValues(alpha: dark ? 0.07 : 0.14)
        : Colors.white.withValues(alpha: dark ? 0.04 : 0.24);
    final border = solid
        ? Colors.white.withValues(alpha: dark ? 0.22 : 0.9)
        : dark
        ? Colors.white.withValues(alpha: 0.17)
        : Colors.white.withValues(alpha: 0.85);

    final panel = Container(
      padding: padding,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [top, bottom],
        ),
        border: Border.all(color: border, width: 1),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: dark ? 0.30 : 0.08),
            blurRadius: 22,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: child,
    );

    Widget content = ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: blurSigma > 0
          ? BackdropFilter(
              filter: ui.ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma),
              child: panel,
            )
          : panel,
    );

    if (margin != null) content = Padding(padding: margin!, child: content);
    if (onTap != null || onLongPress != null) {
      content = GlassPressable(
        onTap: onTap,
        onLongPress: onLongPress,
        scale: 0.985,
        child: content,
      );
    }
    return content;
  }
}
