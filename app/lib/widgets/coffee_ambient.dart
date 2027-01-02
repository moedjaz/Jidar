import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

/// Asset path of the fragment shader that paints the coffee fluid.
const String kCoffeeFlowShaderAsset = 'shaders/coffee_flow.frag';

/// How rich the coffee ambient backdrop should be.
enum CoffeeAmbientRichness {
  /// Lockscreen and onboarding: the backdrop sits behind an opaque panel and
  /// can carry the full coffee palette.
  full,

  /// In-app free spaces: the palette stays inside contrast-safe bounds so text
  /// and list rows remain readable over it.
  subtle,
}

/// Warm coffee palette used by the ambient backdrop.
///
/// Every colour is warm (`r >= g >= b`) and the [subtle] variants are tuned so
/// the full shader output keeps WCAG AA contrast with the theme's text roles.
@immutable
class CoffeePalette {
  const CoffeePalette({
    required this.base,
    required this.deep,
    required this.espresso,
    required this.chocolate,
    required this.warm,
    required this.highlight,
  });

  /// Near-black brown (dark) or warm cream (light) resting surface.
  final Color base;

  /// Deep coffee brown.
  final Color deep;

  /// Espresso.
  final Color espresso;

  /// Dark chocolate.
  final Color chocolate;

  /// Warm brown.
  final Color warm;

  /// Warm highlight that catches the pointer and fluid crests.
  final Color highlight;

  static const CoffeePalette richDark = CoffeePalette(
    base: Color(0xFF120D09),
    deep: Color(0xFF1E140E),
    espresso: Color(0xFF2C1C13),
    chocolate: Color(0xFF3E2618),
    warm: Color(0xFF633E25),
    highlight: Color(0xFFE2C17A),
  );

  static const CoffeePalette richLight = CoffeePalette(
    base: Color(0xFFFBF6EE),
    deep: Color(0xFFF1E4D1),
    espresso: Color(0xFFE5D1B5),
    chocolate: Color(0xFFD5B891),
    warm: Color(0xFFBC956A),
    highlight: Color(0xFFFFF0D2),
  );

  static const CoffeePalette subtleDark = CoffeePalette(
    base: Color(0xFF15110D),
    deep: Color(0xFF1A130E),
    espresso: Color(0xFF1F160F),
    chocolate: Color(0xFF251A11),
    warm: Color(0xFF2C1E13),
    highlight: Color(0xFF5C3B1E),
  );

  static const CoffeePalette subtleLight = CoffeePalette(
    base: Color(0xFFF8F3EC),
    deep: Color(0xFFF5EFE5),
    espresso: Color(0xFFF3EADD),
    chocolate: Color(0xFFF1E7D6),
    warm: Color(0xFFF0E4D0),
    highlight: Color(0xFFF8EBD6),
  );

  static CoffeePalette forTheme(Brightness brightness, CoffeeAmbientRichness richness) {
    final dark = brightness == Brightness.dark;
    switch (richness) {
      case CoffeeAmbientRichness.full:
        return dark ? richDark : richLight;
      case CoffeeAmbientRichness.subtle:
        return dark ? subtleDark : subtleLight;
    }
  }

  List<Color> get colors => [base, deep, espresso, chocolate, warm, highlight];

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CoffeePalette &&
          base == other.base &&
          deep == other.deep &&
          espresso == other.espresso &&
          chocolate == other.chocolate &&
          warm == other.warm &&
          highlight == other.highlight;

  @override
  int get hashCode => Object.hash(base, deep, espresso, chocolate, warm, highlight);
}

/// Smoothed pointer state for the coffee fluid.
///
/// Three points trail the pointer at different damping rates so the highlight
/// pours after the cursor, and the motion phase only advances while the points
/// are actually moving. When everything settles ([step] returns false) the
/// shader keeps a static frame and no ticker runs.
class CoffeeAmbientMotion {
  static const Offset restPosition = Offset(0.68, 0.30);

  Offset target = restPosition;
  Offset primary = restPosition;
  Offset lagA = restPosition;
  Offset lagB = restPosition;
  Offset velocity = Offset.zero;
  double phase = 0;

  bool get isSettled =>
      primary == target && lagA == target && lagB == target && velocity == Offset.zero;

  void reset() {
    target = restPosition;
    primary = restPosition;
    lagA = restPosition;
    lagB = restPosition;
    velocity = Offset.zero;
  }

  /// Advances the smoothed motion by [dt] seconds. Returns `false` once the
  /// pointer has come to rest and the ticker can stop.
  bool step(double dt) {
    final d = dt.clamp(1 / 240, 0.05);
    double follow(double tau) => 1 - math.exp(-d / tau);

    final previous = primary;
    primary = Offset.lerp(primary, target, follow(0.085))!;
    lagA = Offset.lerp(lagA, target, follow(0.19))!;
    lagB = Offset.lerp(lagB, target, follow(0.38))!;

    final instantVelocity = (primary - previous) / d;
    velocity = Offset.lerp(velocity, instantVelocity, follow(0.11))!;
    phase += (primary - previous).distance * 6.5;

    final settled = (target - primary).distance < 0.001 &&
        (target - lagA).distance < 0.004 &&
        (target - lagB).distance < 0.012 &&
        velocity.distance < 0.02;
    if (settled) {
      primary = target;
      lagA = target;
      lagB = target;
      velocity = Offset.zero;
      return false;
    }
    return true;
  }
}

class _CoffeeAmbientScope extends InheritedWidget {
  const _CoffeeAmbientScope({required super.child});

  @override
  bool updateShouldNotify(_CoffeeAmbientScope oldWidget) => false;
}

/// Paints a cursor-reactive, coffee-toned fluid backdrop behind [child].
///
/// The backdrop uses a single small [FragmentProgram] shader and never takes
/// part in hit testing: the pointer is only observed through a translucent
/// [Listener], the painted layer is wrapped in [IgnorePointer], and taps,
/// typing and scrolling reach the controls above it untouched.
///
/// It paints a static warm gradient fallback when [enabled] is false, when the
/// platform cannot load the shader, or when reduced motion is requested
/// (`MediaQuery.disableAnimations`).
class CoffeeAmbientBackdrop extends StatefulWidget {
  const CoffeeAmbientBackdrop({
    super.key,
    required this.child,
    this.enabled = true,
    this.richness = CoffeeAmbientRichness.full,
  });

  final Widget child;
  final bool enabled;
  final CoffeeAmbientRichness richness;

  /// Whether an ancestor already provides a coffee ambient backdrop, so nested
  /// free spaces (such as an empty state inside the workspace) do not stack a
  /// second effect on top of the first.
  static bool isProvided(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_CoffeeAmbientScope>() != null;

  static Future<ui.FragmentProgram?>? _programFuture;
  static ui.FragmentProgram? _cachedProgram;

  /// Warms the coffee shader once, before the first frame, so the lockscreen
  /// and workspace paint the fluid immediately instead of starting on the
  /// static fallback. Never throws: failures keep the fallback.
  static Future<void> preload() async {
    await _loadProgram();
  }

  static Future<ui.FragmentProgram?> _loadProgram() {
    final cached = _cachedProgram;
    if (cached != null) return Future.value(cached);
    return _programFuture ??= () async {
      try {
        final program = await ui.FragmentProgram.fromAsset(kCoffeeFlowShaderAsset);
        _cachedProgram = program;
        return program;
      } catch (_) {
        return null;
      }
    }();
  }

  @override
  State<CoffeeAmbientBackdrop> createState() => _CoffeeAmbientBackdropState();
}

class _CoffeeAmbientBackdropState extends State<CoffeeAmbientBackdrop>
    with SingleTickerProviderStateMixin {
  ui.FragmentProgram? _program;
  bool _reduceMotion = false;
  bool _ticking = false;
  Duration? _lastTick;

  late final Ticker _ticker;
  final CoffeeAmbientMotion _motion = CoffeeAmbientMotion();
  final _CoffeeRepaint _repaint = _CoffeeRepaint();

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_onTick);
    _program = CoffeeAmbientBackdrop._cachedProgram;
    if (widget.enabled && _program == null) _prepareProgram();
  }

  void _prepareProgram() {
    if (!widget.enabled) return;
    CoffeeAmbientBackdrop._loadProgram().then((program) {
      if (!mounted || program == null) return;
      setState(() => _program = program);
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (reduce != _reduceMotion) {
      _reduceMotion = reduce;
      if (reduce) {
        _stopTicker();
        _motion.reset();
        _repaint.bump();
      }
    }
  }

  @override
  void didUpdateWidget(covariant CoffeeAmbientBackdrop oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.enabled && !oldWidget.enabled) {
      _prepareProgram();
    } else if (!widget.enabled && oldWidget.enabled) {
      _stopTicker();
      _motion.reset();
      _repaint.bump();
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    _repaint.dispose();
    super.dispose();
  }

  bool get _canReact => widget.enabled && !_reduceMotion && _program != null;

  void _startTicker() {
    if (_ticking) return;
    _ticking = true;
    _lastTick = null;
    _ticker.start();
  }

  void _stopTicker() {
    if (_ticking) {
      _ticker.stop();
      _ticking = false;
    }
    _lastTick = null;
  }

  void _onTick(Duration elapsed) {
    final last = _lastTick;
    _lastTick = elapsed;
    final dt = last == null ? 1 / 60 : (elapsed - last).inMicroseconds / 1000000;
    final stillMoving = _motion.step(dt);
    _repaint.bump();
    if (!stillMoving) _stopTicker();
  }

  void _aim(Offset localPosition) {
    if (!_canReact) return;
    final size = context.size;
    if (size == null || size.isEmpty) return;
    _motion.target = Offset(
      (localPosition.dx / size.width).clamp(0.0, 1.0),
      (localPosition.dy / size.height).clamp(0.0, 1.0),
    );
    _startTicker();
  }

  void _release() {
    if (!_canReact) return;
    _motion.target = CoffeeAmbientMotion.restPosition;
    _startTicker();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = CoffeePalette.forTheme(theme.brightness, widget.richness);
    final program = _canReact ? _program : null;

    final Widget layer = RepaintBoundary(
      child: CustomPaint(
        key: const Key('coffee-ambient-canvas'),
        painter: program != null
            ? CoffeeAmbientPainter(
                program: program,
                palette: palette,
                motion: _motion,
                repaint: _repaint,
              )
            : CoffeeFallbackPainter(palette: palette),
        child: const SizedBox.expand(),
      ),
    );

    final stack = Stack(
      fit: StackFit.expand,
      children: [
        Positioned.fill(
          child: IgnorePointer(
            child: ExcludeSemantics(child: layer),
          ),
        ),
        widget.child,
      ],
    );

    final Widget content = program == null
        ? stack
        : Listener(
            behavior: HitTestBehavior.translucent,
            onPointerHover: (event) => _aim(event.localPosition),
            onPointerDown: (event) => _aim(event.localPosition),
            onPointerMove: (event) => _aim(event.localPosition),
            onPointerUp: (_) => _release(),
            onPointerCancel: (_) => _release(),
            child: MouseRegion(
              onExit: (_) => _release(),
              child: stack,
            ),
          );

    return _CoffeeAmbientScope(child: content);
  }
}

class _CoffeeRepaint extends ChangeNotifier {
  void bump() => notifyListeners();
}

/// Paints the coffee fluid with the fragment shader.
class CoffeeAmbientPainter extends CustomPainter {
  CoffeeAmbientPainter({
    required this.program,
    required this.palette,
    required this.motion,
    required Listenable repaint,
  })  : _shader = program.fragmentShader(),
        super(repaint: repaint);

  final ui.FragmentProgram program;
  final CoffeePalette palette;
  final CoffeeAmbientMotion motion;
  final ui.FragmentShader _shader;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final s = _shader;
    s.setFloat(0, size.width);
    s.setFloat(1, size.height);
    s.setFloat(2, motion.primary.dx);
    s.setFloat(3, motion.primary.dy);
    s.setFloat(4, motion.lagA.dx);
    s.setFloat(5, motion.lagA.dy);
    s.setFloat(6, motion.lagB.dx);
    s.setFloat(7, motion.lagB.dy);
    s.setFloat(8, motion.velocity.dx);
    s.setFloat(9, motion.velocity.dy);
    s.setFloat(10, motion.phase);
    var index = 11;
    for (final color in palette.colors) {
      s.setFloat(index++, color.r);
      s.setFloat(index++, color.g);
      s.setFloat(index++, color.b);
      s.setFloat(index++, color.a);
    }
    canvas.drawRect(Offset.zero & size, Paint()..shader = s);
  }

  @override
  bool shouldRepaint(covariant CoffeeAmbientPainter oldDelegate) =>
      oldDelegate.program != program ||
      oldDelegate.palette != palette ||
      oldDelegate.motion != motion;
}

/// Static warm gradient used when the shader is unavailable, disabled, or
/// reduced motion is requested. It mirrors the shader's resting composition.
class CoffeeFallbackPainter extends CustomPainter {
  const CoffeeFallbackPainter({required this.palette});

  final CoffeePalette palette;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [palette.base, palette.deep, palette.espresso, palette.chocolate],
          stops: const [0.0, 0.38, 0.72, 1.0],
        ).createShader(rect),
    );

    void glow(Alignment center, double radius, Color color, double opacity) {
      final centerOffset = center.alongSize(size);
      final radiusPx = size.shortestSide * radius;
      final bounds = Rect.fromCircle(center: centerOffset, radius: radiusPx);
      canvas.drawCircle(
        centerOffset,
        radiusPx,
        Paint()
          ..shader = RadialGradient(
            colors: [color.withValues(alpha: opacity), color.withValues(alpha: 0)],
          ).createShader(bounds),
      );
    }

    glow(const Alignment(0.55, -0.55), 0.82, palette.warm, 0.42);
    glow(const Alignment(-0.65, 0.65), 0.78, palette.warm, 0.28);
    glow(const Alignment(0.68, -0.40), 0.30, palette.highlight, 0.34);
  }

  @override
  bool shouldRepaint(covariant CoffeeFallbackPainter oldDelegate) =>
      oldDelegate.palette != palette;
}
