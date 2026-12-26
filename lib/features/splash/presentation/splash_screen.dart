import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/theme.dart';
import '../../../widgets/glass/glass.dart';
import '../../settings/application/settings_controller.dart';

/// GlassWeb brand mark drawn as a vector (no bitmap), so it stays sharp at any
/// size and density. The orbiting arc and the mint "live" dot are animated by
/// the splash screen.
class GlassWebLogo extends StatelessWidget {
  const GlassWebLogo({
    super.key,
    this.size = 148,
    this.orbitAngle = 0.6,
    this.dotPulse = 0.5,
    this.glow = 1,
  });

  final double size;

  /// Rotation of the orbit arc in radians.
  final double orbitAngle;

  /// 0..1, scales the mint dot slightly.
  final double dotPulse;

  /// 0..1, intensity of the outer halo.
  final double glow;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _LogoPainter(
          orbitAngle: orbitAngle,
          dotPulse: dotPulse,
          glow: glow,
        ),
      ),
    );
  }
}

class _LogoPainter extends CustomPainter {
  const _LogoPainter({
    required this.orbitAngle,
    required this.dotPulse,
    required this.glow,
  });

  final double orbitAngle;
  final double dotPulse;
  final double glow;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.shortestSide;
    final c = Offset(size.width / 2, size.height / 2);
    final badgeRadius = 0.30 * s;

    // Outer halo.
    final halo = Paint()
      ..shader = RadialGradient(
        colors: [
          GlassColors.indigo.withValues(alpha: 0.42 * glow),
          GlassColors.cyan.withValues(alpha: 0.14 * glow),
          Colors.transparent,
        ],
        stops: const [0.35, 0.68, 1.0],
      ).createShader(Rect.fromCircle(center: c, radius: 0.48 * s));
    canvas.drawCircle(c, 0.48 * s, halo);

    // Orbit ring + orbiting live dot. Kept well inside the widget bounds so the
    // rotating arc and the dot glow are never clipped at the edges.
    final orbitRadius = badgeRadius * 1.22;
    final orbitPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.030 * s
      ..strokeCap = StrokeCap.round
      ..color = Colors.white.withValues(alpha: 0.85);
    canvas.drawArc(
      Rect.fromCircle(center: c, radius: orbitRadius),
      orbitAngle,
      4.9, // ~280 degrees
      false,
      orbitPaint,
    );
    final dotAngle = orbitAngle + 4.9;
    final dotCenter =
        c + Offset(math.cos(dotAngle), math.sin(dotAngle)) * orbitRadius;
    final dotRadius = 0.036 * s * (0.9 + 0.2 * dotPulse);
    canvas.drawCircle(
      dotCenter,
      dotRadius * 1.45,
      Paint()
        ..color = GlassColors.mint.withValues(alpha: 0.28 + 0.22 * dotPulse)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
    );
    canvas.drawCircle(dotCenter, dotRadius, Paint()..color = GlassColors.mint);
    canvas.drawCircle(
      dotCenter,
      dotRadius,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.018 * s
        ..color = Colors.white,
    );

    // Gradient badge.
    final badgeRect = Rect.fromCircle(center: c, radius: badgeRadius);
    final badgePaint = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0xFF6C5CE7), Color(0xFF2563EB), Color(0xFF06B6D4)],
        stops: [0.0, 0.55, 1.0],
      ).createShader(badgeRect);
    canvas.drawCircle(c, badgeRadius, badgePaint);

    // Soft top-left sheen.
    canvas.save();
    canvas.clipPath(Path()..addOval(badgeRect));
    canvas.drawCircle(
      c - Offset(badgeRadius * 0.45, badgeRadius * 0.45),
      badgeRadius * 0.95,
      Paint()
        ..shader =
            RadialGradient(
              colors: [
                Colors.white.withValues(alpha: 0.28),
                Colors.transparent,
              ],
            ).createShader(
              Rect.fromCircle(
                center: c - Offset(badgeRadius * 0.45, badgeRadius * 0.45),
                radius: badgeRadius * 0.95,
              ),
            ),
    );
    canvas.restore();
    canvas.drawCircle(
      c,
      badgeRadius,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.016 * s
        ..color = Colors.white.withValues(alpha: 0.38),
    );

    // Globe wireframe.
    final gr = badgeRadius * 0.58;
    final white = Colors.white.withValues(alpha: 0.95);
    final globeStroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.036 * s
      ..color = white;
    canvas.drawCircle(c, gr, globeStroke);

    canvas.save();
    canvas.clipPath(Path()..addOval(Rect.fromCircle(center: c, radius: gr)));
    canvas.drawOval(
      Rect.fromCenter(center: c, width: gr * 0.92, height: gr * 2),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.030 * s
        ..color = white.withValues(alpha: 0.82),
    );
    final linePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.028 * s
      ..color = white.withValues(alpha: 0.82);
    for (final dy in [-0.5 * gr, 0.0, 0.5 * gr]) {
      final half = math.sqrt(math.max(0.0, gr * gr - dy * dy));
      canvas.drawLine(c + Offset(-half, dy), c + Offset(half, dy), linePaint);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _LogoPainter oldDelegate) {
    return oldDelegate.orbitAngle != orbitAngle ||
        oldDelegate.dotPulse != dotPulse ||
        oldDelegate.glow != glow;
  }
}

/// Animated launch screen: the vector mark blooms in with a halo while its
/// orbit arc keeps rotating, then the wordmark settles into place.
class SplashScreen extends ConsumerStatefulWidget {
  const SplashScreen({super.key});

  static const Duration introDuration = Duration(milliseconds: 1350);

  @override
  ConsumerState<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends ConsumerState<SplashScreen>
    with TickerProviderStateMixin {
  late final AnimationController _enter = AnimationController(
    vsync: this,
    duration: SplashScreen.introDuration,
  );
  late final AnimationController _orbit = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2600),
  );

  @override
  void initState() {
    super.initState();
    _enter.forward();
    _orbit.repeat();
  }

  @override
  void dispose() {
    _enter.dispose();
    _orbit.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // ref.watch must stay in build: watching providers from didChangeDependencies
    // threw on device as soon as settings arrived while the splash was visible.
    final reduced =
        ref.watch(reducedMotionProvider) ||
        MediaQuery.disableAnimationsOf(context);
    return Theme(
      data: buildGlassTheme(Brightness.dark),
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: GlassBackground(
          animate: !reduced,
          child: AnimatedBuilder(
            animation: Listenable.merge([_enter, _orbit]),
            builder: (context, _) {
              final t = reduced ? 1.0 : _enter.value;
              final appear = Curves.easeOutCubic.transform(
                const Interval(
                  0.0,
                  0.55,
                  curve: Curves.easeOutCubic,
                ).transform(t),
              );
              final scale =
                  0.74 +
                  0.26 *
                      Curves.easeOutBack.transform(
                        const Interval(
                          0.0,
                          0.7,
                          curve: Curves.easeOutBack,
                        ).transform(t),
                      );
              final textT = Curves.easeOutCubic.transform(
                const Interval(
                  0.30,
                  0.80,
                  curve: Curves.easeOutCubic,
                ).transform(t),
              );
              final subT = Curves.easeOutCubic.transform(
                const Interval(
                  0.45,
                  0.95,
                  curve: Curves.easeOutCubic,
                ).transform(t),
              );
              final orbitAngle =
                  0.6 + (reduced ? 0.0 : _orbit.value * 2 * math.pi);
              final pulse = reduced
                  ? 0.5
                  : 0.5 + 0.5 * math.sin(_orbit.value * 2 * math.pi * 2);

              return Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 28),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Opacity(
                        opacity: appear,
                        child: Transform.scale(
                          scale: reduced ? 1 : scale,
                          child: GlassWebLogo(
                            size: 188,
                            orbitAngle: orbitAngle,
                            dotPulse: pulse,
                            glow: appear,
                          ),
                        ),
                      ),
                      const SizedBox(height: 6),
                      Opacity(
                        opacity: textT,
                        child: Transform.translate(
                          offset: Offset(0, 14 * (1 - textT)),
                          child: const Text(
                            'GlassWeb',
                            style: TextStyle(
                              fontSize: 34,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 0.9,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Opacity(
                        opacity: subT,
                        child: Transform.translate(
                          offset: Offset(0, 8 * (1 - subT)),
                          child: Text(
                            '本地 Web 服务器套件',
                            style: TextStyle(
                              fontSize: 14,
                              letterSpacing: 1.6,
                              color: Colors.white.withValues(alpha: 0.74),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 22),
                      Opacity(
                        opacity: subT,
                        child: Text(
                          'nginx  ·  PHP  ·  MariaDB',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontFamily: 'monospace',
                            letterSpacing: 1.1,
                            color: Colors.white.withValues(alpha: 0.55),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}
