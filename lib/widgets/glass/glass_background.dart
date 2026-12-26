import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';

/// Animated fluid gradient background that every glass surface sits on.
///
/// Performance notes: each blob is rasterised once inside a [RepaintBoundary]
/// (soft radial gradient, no ImageFilter blur) and only moved with
/// [Transform.translate], so the animation is a cheap layer transform instead
/// of a per-frame blur of megapixel-sized circles.
class GlassBackground extends StatefulWidget {
  const GlassBackground({super.key, required this.child, this.animate = true});

  final Widget child;
  final bool animate;

  @override
  State<GlassBackground> createState() => _GlassBackgroundState();
}

class _GlassBackgroundState extends State<GlassBackground>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 26),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncAnimation();
  }

  @override
  void didUpdateWidget(covariant GlassBackground oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncAnimation();
  }

  /// Plays only when allowed by the app setting and the system animation scale
  /// (accessibility "remove animations" / developer animator duration scale = 0).
  void _syncAnimation() {
    final systemDisabled = MediaQuery.disableAnimationsOf(context);
    final enabled = widget.animate && !systemDisabled;
    if (enabled && !_controller.isAnimating) {
      _controller.repeat();
    } else if (!enabled && _controller.isAnimating) {
      _controller.stop();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final size = MediaQuery.sizeOf(context);
    final baseColors = dark
        ? const [Color(0xFF060919), Color(0xFF10143A), Color(0xFF1C1042)]
        : const [Color(0xFFEDEBFF), Color(0xFFDFF3FF), Color(0xFFFCE7F3)];
    final maxSide = math.max(size.width, size.height);

    return Stack(
      fit: StackFit.expand,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: baseColors,
            ),
          ),
        ),
        _animatedBlob(
          size: size,
          base: Offset(-0.12 * size.width, -0.16 * size.height),
          amplitude: Offset(0.08 * size.width, 0.06 * size.height),
          diameter: maxSide * 0.95,
          color: GlassColors.indigo.withValues(alpha: dark ? 0.58 : 0.36),
          phase: 0,
        ),
        _animatedBlob(
          size: size,
          base: Offset(0.46 * size.width, 0.22 * size.height),
          amplitude: Offset(0.10 * size.width, 0.08 * size.height),
          diameter: maxSide * 0.80,
          color: GlassColors.cyan.withValues(alpha: dark ? 0.34 : 0.32),
          phase: 1.2,
        ),
        _animatedBlob(
          size: size,
          base: Offset(-0.05 * size.width, 0.58 * size.height),
          amplitude: Offset(0.08 * size.width, 0.07 * size.height),
          diameter: maxSide * 0.78,
          color: GlassColors.pink.withValues(alpha: dark ? 0.28 : 0.28),
          phase: 2.4,
        ),
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: RadialGradient(
              radius: 0.95,
              colors: [
                Colors.transparent,
                Colors.black.withValues(alpha: dark ? 0.40 : 0.06),
              ],
            ),
          ),
        ),
        widget.child,
      ],
    );
  }

  Widget _animatedBlob({
    required Size size,
    required Offset base,
    required Offset amplitude,
    required double diameter,
    required Color color,
    required double phase,
  }) {
    final blob = RepaintBoundary(
      child: Container(
        width: diameter,
        height: diameter,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: RadialGradient(
            colors: [
              color,
              color.withValues(alpha: color.a * 0.45),
              color.withValues(alpha: 0),
            ],
            stops: const [0.0, 0.55, 1.0],
          ),
        ),
      ),
    );
    return Positioned(
      left: base.dx,
      top: base.dy,
      child: IgnorePointer(
        child: AnimatedBuilder(
          animation: _controller,
          child: blob,
          builder: (context, child) {
            final t = _controller.value * 2 * math.pi + phase;
            return Transform.translate(
              offset: Offset(
                math.sin(t) * amplitude.dx,
                math.cos(t * 0.9) * amplitude.dy,
              ),
              child: child,
            );
          },
        ),
      ),
    );
  }
}
