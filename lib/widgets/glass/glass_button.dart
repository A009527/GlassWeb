import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import 'glass_card.dart';

enum GlassButtonStyle { glass, primary, danger, ghost }

class GlassButton extends StatelessWidget {
  const GlassButton({
    super.key,
    required this.label,
    this.icon,
    this.onPressed,
    this.style = GlassButtonStyle.glass,
    this.expand = false,
    this.compact = false,
  });

  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;
  final GlassButtonStyle style;
  final bool expand;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final textColor = style == GlassButtonStyle.ghost
        ? Theme.of(context).colorScheme.onSurface
        : Colors.white;

    List<Color> gradient;
    Color borderColor;
    List<BoxShadow> shadow = const [];

    switch (style) {
      case GlassButtonStyle.primary:
        gradient = [
          GlassColors.indigo.withValues(alpha: 0.95),
          GlassColors.cyan.withValues(alpha: 0.85),
        ];
        borderColor = Colors.white.withValues(alpha: 0.35);
        shadow = [
          BoxShadow(
            color: GlassColors.indigo.withValues(alpha: 0.45),
            blurRadius: 20,
            offset: const Offset(0, 8),
          ),
        ];
      case GlassButtonStyle.danger:
        gradient = [
          GlassColors.red.withValues(alpha: 0.85),
          const Color(0xFFE11D48).withValues(alpha: 0.8),
        ];
        borderColor = Colors.white.withValues(alpha: 0.3);
        shadow = [
          BoxShadow(
            color: GlassColors.red.withValues(alpha: 0.35),
            blurRadius: 18,
            offset: const Offset(0, 8),
          ),
        ];
      case GlassButtonStyle.ghost:
        gradient = [
          Colors.white.withValues(alpha: dark ? 0.06 : 0.25),
          Colors.white.withValues(alpha: dark ? 0.02 : 0.10),
        ];
        borderColor = dark
            ? Colors.white.withValues(alpha: 0.10)
            : Colors.white.withValues(alpha: 0.5);
      case GlassButtonStyle.glass:
        gradient = [
          Colors.white.withValues(alpha: dark ? 0.16 : 0.62),
          Colors.white.withValues(alpha: dark ? 0.06 : 0.30),
        ];
        borderColor = Colors.white.withValues(alpha: dark ? 0.22 : 0.85);
        shadow = [
          BoxShadow(
            color: Colors.black.withValues(alpha: dark ? 0.25 : 0.06),
            blurRadius: 16,
            offset: const Offset(0, 8),
          ),
        ];
    }

    final height = compact ? 38.0 : 48.0;
    final horizontal = compact ? 14.0 : 20.0;

    Widget button = AnimatedOpacity(
      duration: const Duration(milliseconds: 150),
      opacity: onPressed == null ? 0.42 : 1,
      // No BackdropFilter here: buttons are small, the blur is barely visible and
      // very costly when there are dozens of them on screen.
      child: Container(
        height: height,
        padding: EdgeInsets.symmetric(horizontal: horizontal),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(compact ? 16 : 18),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: gradient,
          ),
          border: Border.all(color: borderColor, width: 1),
          boxShadow: shadow,
        ),
        child: Row(
          mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (icon != null) ...[
              Icon(icon, size: compact ? 16 : 18, color: textColor),
              if (label.isNotEmpty) const SizedBox(width: 7),
            ],
            if (label.isNotEmpty)
              Text(
                label,
                style: TextStyle(
                  color: textColor,
                  fontSize: compact ? 13 : 15,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.2,
                ),
              ),
          ],
        ),
      ),
    );

    button = GlassPressable(onTap: onPressed, child: button);
    return expand ? SizedBox(width: double.infinity, child: button) : button;
  }
}

class GlassIconButton extends StatelessWidget {
  const GlassIconButton({
    super.key,
    required this.icon,
    this.onPressed,
    this.tooltip,
    this.color,
    this.size = 40,
    this.danger = false,
  });

  final IconData icon;
  final VoidCallback? onPressed;
  final String? tooltip;
  final Color? color;
  final double size;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final iconColor =
        color ??
        (danger
            ? GlassColors.red
            : Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.9));
    Widget button = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(size * 0.36),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Colors.white.withValues(alpha: dark ? 0.16 : 0.65),
            Colors.white.withValues(alpha: dark ? 0.06 : 0.30),
          ],
        ),
        border: Border.all(
          color: Colors.white.withValues(alpha: dark ? 0.2 : 0.8),
        ),
      ),
      child: Icon(icon, size: size * 0.5, color: iconColor),
    );
    button = GlassPressable(onTap: onPressed, child: button);
    if (tooltip != null) {
      return Tooltip(message: tooltip!, child: button);
    }
    return button;
  }
}
