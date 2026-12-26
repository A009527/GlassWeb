import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';

/// Rounded gradient progress bar. When [value] is null it shows an
/// indeterminate animation.
class GlassProgressBar extends StatelessWidget {
  const GlassProgressBar({super.key, this.value, this.height = 10});

  /// 0.0 – 1.0, or null for indeterminate.
  final double? value;
  final double height;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(height);
    if (value == null) {
      return ClipRRect(
        borderRadius: radius,
        child: LinearProgressIndicator(
          minHeight: height,
          backgroundColor: Colors.white.withValues(alpha: 0.12),
          valueColor: const AlwaysStoppedAnimation(GlassColors.cyan),
        ),
      );
    }
    final clamped = value!.clamp(0.0, 1.0).toDouble();
    return Container(
      height: height,
      decoration: BoxDecoration(
        borderRadius: radius,
        color: Colors.white.withValues(alpha: 0.12),
        border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: Stack(
          fit: StackFit.expand,
          children: [
            TweenAnimationBuilder<double>(
              tween: Tween(end: clamped),
              duration: const Duration(milliseconds: 250),
              curve: Curves.easeOut,
              builder: (context, animated, _) {
                return FractionallySizedBox(
                  alignment: Alignment.centerLeft,
                  widthFactor: animated.clamp(0.0, 1.0),
                  child: Container(
                    decoration: BoxDecoration(
                      borderRadius: radius,
                      gradient: const LinearGradient(
                        colors: [
                          GlassColors.indigo,
                          GlassColors.cyan,
                          GlassColors.violet,
                        ],
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: GlassColors.cyan.withValues(alpha: 0.6),
                          blurRadius: 12,
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}
