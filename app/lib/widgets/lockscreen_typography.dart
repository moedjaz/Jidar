import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// Full-bleed editorial display lettering painted behind the lock screen's
/// content. Purely decorative: not hit-testable and excluded from semantics.
class JidarLockscreenDisplayType extends StatelessWidget {
  const JidarLockscreenDisplayType({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final display = theme.textTheme.displayLarge;
    return ExcludeSemantics(
      child: IgnorePointer(
        child: RepaintBoundary(
          child: CustomPaint(
            key: const Key('lockscreen-display-type'),
            painter: JidarDisplayTypePainter(
              fontFamily: display?.fontFamily,
              ink: scheme.onSurface,
              accent: scheme.primary,
              bright: theme.brightness == Brightness.light,
            ),
          ),
        ),
      ),
    );
  }
}

class JidarDisplayTypePainter extends CustomPainter {
  JidarDisplayTypePainter({
    required this.fontFamily,
    required this.ink,
    required this.accent,
    required this.bright,
  });

  final String? fontFamily;
  final Color ink;
  final Color accent;
  final bool bright;

  TextPainter _layout(
    String text, {
    required double fontSize,
    required FontWeight weight,
    required double letterSpacing,
    Color? color,
    Paint? foreground,
  }) {
    final style = TextStyle(
      fontFamily: fontFamily,
      fontSize: fontSize,
      fontWeight: weight,
      letterSpacing: letterSpacing,
      height: 0.84,
      color: foreground == null ? color : null,
      foreground: foreground,
    );
    return TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.ltr,
    )..layout();
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final w = size.width;
    final h = size.height;
    final narrow = w < 760;
    final strong = bright ? 1.0 : 1.15;
    canvas.save();
    canvas.clipRect(Offset.zero & size);

    if (narrow) {
      final filled = _layout(
        'JIDAR',
        fontSize: w * 0.345,
        weight: FontWeight.w900,
        letterSpacing: -w * 0.017,
        color: accent.withValues(alpha: 0.16 * strong),
      );
      canvas.save();
      canvas.translate(-w * 0.035, -filled.height * 0.24);
      canvas.rotate(-0.055);
      filled.paint(canvas, Offset.zero);
      canvas.restore();

      final outlined = _layout(
        'VAULT',
        fontSize: w * 0.36,
        weight: FontWeight.w800,
        letterSpacing: w * 0.004,
        foreground: Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.4
          ..color = accent.withValues(alpha: 0.3 * strong),
      );
      canvas.save();
      canvas.translate(w * 0.04, h * 0.87);
      canvas.rotate(-0.06);
      outlined.paint(canvas, Offset.zero);
      canvas.restore();
    } else {
      final vertical = _layout(
        'JIDAR',
        fontSize: h * 0.46,
        weight: FontWeight.w900,
        letterSpacing: -h * 0.022,
        color: accent.withValues(alpha: 0.16 * strong),
      );
      canvas.save();
      canvas.translate(-vertical.height * 0.06, h * 1.015);
      canvas.rotate(-math.pi / 2);
      vertical.paint(canvas, Offset.zero);
      canvas.restore();

      final outlined = _layout(
        'VAULT',
        fontSize: w * 0.24,
        weight: FontWeight.w800,
        letterSpacing: -w * 0.004,
        foreground: Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.0
          ..color = accent.withValues(alpha: 0.27 * strong),
      );
      canvas.save();
      canvas.translate(w * 0.015, h * 0.855);
      canvas.rotate(-0.055);
      outlined.paint(canvas, Offset.zero);
      canvas.restore();

      final index = _layout(
        '01',
        fontSize: h * 0.16,
        weight: FontWeight.w300,
        letterSpacing: h * 0.004,
        foreground: Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2
          ..color = ink.withValues(alpha: 0.2),
      );
      canvas.save();
      canvas.translate(w - index.width - w * 0.035, h * 0.045);
      index.paint(canvas, Offset.zero);
      canvas.restore();
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant JidarDisplayTypePainter oldDelegate) {
    return oldDelegate.fontFamily != fontFamily ||
        oldDelegate.ink != ink ||
        oldDelegate.accent != accent ||
        oldDelegate.bright != bright;
  }
}
