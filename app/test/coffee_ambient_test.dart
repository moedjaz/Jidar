import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jidar/fake_backend.dart';
import 'package:jidar/main.dart';
import 'package:jidar/screens/vault_shell.dart';
import 'package:jidar/theme.dart';
import 'package:jidar/widgets/brand.dart';
import 'package:jidar/widgets/coffee_ambient.dart';
import 'package:material_ui/material_ui.dart';

double _contrast(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  final hi = la > lb ? la : lb;
  final lo = la > lb ? lb : la;
  return (hi + 0.05) / (lo + 0.05);
}

Color _scaled(Color color, double factor) =>
    Color.from(alpha: color.a, red: color.r * factor, green: color.g * factor, blue: color.b * factor);

bool _isWarm(Color color) => color.r >= color.g && color.g >= color.b;

double _luminanceOfPixel(Uint8List rgba, int width, int x, int y) {
  final i = (y * width + x) * 4;
  final r = rgba[i] / 255;
  final g = rgba[i + 1] / 255;
  final b = rgba[i + 2] / 255;
  return 0.2126 * r + 0.7152 * g + 0.0722 * b;
}

Color _pixelAt(Uint8List rgba, int width, int x, int y) {
  final i = (y * width + x) * 4;
  return Color.fromARGB(rgba[i + 3], rgba[i], rgba[i + 1], rgba[i + 2]);
}

Future<void> _setSurface(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

Future<void> _pumpBackdrop(
  WidgetTester tester, {
  Brightness brightness = Brightness.dark,
  CoffeeAmbientRichness richness = CoffeeAmbientRichness.full,
  bool enabled = true,
  bool reduceMotion = false,
  Widget child = const SizedBox.expand(),
  GlobalKey? captureKey,
}) async {
  await tester.pumpWidget(
    RepaintBoundary(
      key: captureKey,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: buildJidarTheme(brightness),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: reduceMotion),
          child: child ?? const SizedBox.shrink(),
        ),
        home: Scaffold(
          body: CoffeeAmbientBackdrop(
            enabled: enabled,
            richness: richness,
            child: child,
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

CustomPainter _canvasPainter(WidgetTester tester) {
  final paint = tester.widget<CustomPaint>(find.byKey(const Key('coffee-ambient-canvas')));
  return paint.painter!;
}

Future<Uint8List> _capture(WidgetTester tester, GlobalKey key) async {
  final bytes = await tester.runAsync(() async {
    final boundary = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 1.0);
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    return data!.buffer.asUint8List();
  });
  return bytes!;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await CoffeeAmbientBackdrop.preload();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('jidar/platform'), (call) async {
      if (call.method == 'helloAvailable' || call.method == 'helloHasKey') return false;
      if (call.method == 'setCaptureProtection') return false;
      return null;
    });
  });

  Future<void> unlockApp(WidgetTester tester) async {
    final backend = FakeVaultBackend();
    await backend.createVault('vault', 'correct-secret');
    await tester.pumpWidget(JidarApp(backend: backend, vaultPath: 'vault'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('unlock-passphrase')), 'correct-secret');
    await tester.tap(find.byKey(const Key('unlock-button')));
    await tester.pumpAndSettle();
    expect(find.byType(VaultShell), findsOneWidget);
  }

  group('CoffeePalette', () {
    test('every palette is warm and coffee-toned', () {
      for (final palette in const [
        CoffeePalette.richDark,
        CoffeePalette.richLight,
        CoffeePalette.subtleDark,
        CoffeePalette.subtleLight,
      ]) {
        for (final color in palette.colors) {
          expect(_isWarm(color), isTrue, reason: '$color must be a warm coffee tone');
        }
        expect(palette.base, isNot(palette.deep));
        expect(palette.deep, isNot(palette.warm));
        expect(palette.warm, isNot(palette.highlight));
      }
      expect(CoffeePalette.forTheme(Brightness.dark, CoffeeAmbientRichness.full),
          CoffeePalette.richDark);
      expect(CoffeePalette.forTheme(Brightness.light, CoffeeAmbientRichness.full),
          CoffeePalette.richLight);
      expect(CoffeePalette.forTheme(Brightness.dark, CoffeeAmbientRichness.subtle),
          CoffeePalette.subtleDark);
      expect(CoffeePalette.forTheme(Brightness.light, CoffeeAmbientRichness.subtle),
          CoffeePalette.subtleLight);
    });

    test('dark palettes are deep near-black coffee, light palettes stay warm and bright', () {
      for (final palette in const [CoffeePalette.richDark, CoffeePalette.subtleDark]) {
        for (final color in [palette.base, palette.deep, palette.espresso, palette.chocolate, palette.warm]) {
          expect(color.computeLuminance(), lessThan(0.12),
              reason: 'dark palette colour $color should stay deep');
        }
        expect(palette.base.computeLuminance(), lessThan(0.02));
        expect(palette.highlight.computeLuminance(), greaterThan(palette.warm.computeLuminance()));
      }
      for (final color in CoffeePalette.richLight.colors) {
        expect(color.computeLuminance(), greaterThan(0.25),
            reason: 'rich light colour $color should stay a light coffee tone');
      }
      for (final color in CoffeePalette.subtleLight.colors) {
        expect(color.computeLuminance(), greaterThan(0.7),
            reason: 'subtle light colour $color should stay readable cream/latte');
      }
      final richDarkHighlight = CoffeePalette.richDark.highlight.computeLuminance();
      final subtleDarkHighlight = CoffeePalette.subtleDark.highlight.computeLuminance();
      expect(subtleDarkHighlight, lessThan(richDarkHighlight));
      expect(CoffeePalette.richDark.warm.computeLuminance(),
          lessThan(CoffeePalette.richLight.warm.computeLuminance()));
    });

    test('subtle in-app palettes keep AA contrast with the theme text roles', () {
      for (final brightness in Brightness.values) {
        final theme = buildJidarTheme(brightness);
        final palette = CoffeePalette.forTheme(brightness, CoffeeAmbientRichness.subtle);
        final scheme = theme.colorScheme;
        for (final color in palette.colors) {
          // The light theme vignette deepens edges by up to 5%; the dark theme
          // only darkens edges, so the brightest palette colour is the worst case.
          final worst = brightness == Brightness.light ? _scaled(color, 0.95) : color;
          expect(
            _contrast(scheme.onSurfaceVariant, worst),
            greaterThanOrEqualTo(4.5),
            reason: 'muted text on $worst ($brightness)',
          );
          expect(
            _contrast(scheme.onSurface, worst),
            greaterThanOrEqualTo(7.0),
            reason: 'primary text on $worst ($brightness)',
          );
        }
      }
    });
  });

  group('CoffeeAmbientMotion', () {
    test('follows the target with lagging points and settles to rest', () {
      final motion = CoffeeAmbientMotion();
      expect(motion.isSettled, isTrue);
      motion.target = const Offset(0.2, 0.8);
      var moving = true;
      var frames = 0;
      while (moving && frames < 600) {
        moving = motion.step(1 / 60);
        frames++;
      }
      expect(moving, isFalse);
      expect(frames, greaterThan(10));
      expect(frames, lessThan(150), reason: 'must stop ticking shortly after the pointer rests');
      expect(motion.primary, const Offset(0.2, 0.8));
      expect(motion.lagA, motion.primary);
      expect(motion.lagB, motion.primary);
      expect(motion.velocity, Offset.zero);
      expect(motion.phase, greaterThan(0));
    });
  });

  group('CoffeeAmbientBackdrop', () {
    testWidgets('renders the shader behind its child and reacts to hover then idles', (tester) async {
      await _setSurface(tester, const Size(800, 600));
      await _pumpBackdrop(tester);

      expect(find.byType(CoffeeAmbientBackdrop), findsOneWidget);
      final painter = _canvasPainter(tester);
      expect(painter, isA<CoffeeAmbientPainter>());
      final ignoringAncestors = tester.widgetList<IgnorePointer>(
        find.ancestor(
          of: find.byKey(const Key('coffee-ambient-canvas')),
          matching: find.byType(IgnorePointer),
        ),
      );
      expect(ignoringAncestors.where((w) => w.ignoring), isNotEmpty);
      expect(
        find.ancestor(
          of: find.byKey(const Key('coffee-ambient-canvas')),
          matching: find.byType(RepaintBoundary),
        ),
        findsWidgets,
      );

      final motion = (painter as CoffeeAmbientPainter).motion;
      expect(motion.isSettled, isTrue);
      expect(tester.binding.hasScheduledFrame, isFalse,
          reason: 'idle backdrop must not schedule animation frames');

      final gesture = await tester.createGesture(kind: ui.PointerDeviceKind.mouse);
      await gesture.addPointer(location: const Offset(4, 4));
      addTearDown(gesture.removePointer);
      await gesture.moveTo(const Offset(200, 450));
      await tester.pump();

      expect(motion.target, const Offset(0.25, 0.75));
      expect(motion.isSettled, isFalse);
      final initialDistance = (motion.primary - motion.target).distance;

      await tester.pump(const Duration(milliseconds: 80));
      expect((motion.primary - motion.target).distance, lessThan(initialDistance));
      expect(motion.velocity.distance, greaterThan(0));
      expect(motion.phase, greaterThan(0));

      await tester.pumpAndSettle();
      expect(motion.isSettled, isTrue);
      expect(motion.primary, const Offset(0.25, 0.75));
      expect(motion.velocity, Offset.zero);
      expect(tester.binding.hasScheduledFrame, isFalse,
          reason: 'ticker must stop once the pointer settles');

      final frozenPhase = motion.phase;
      final frozenPrimary = motion.primary;
      await tester.pump(const Duration(seconds: 1));
      expect(motion.phase, frozenPhase);
      expect(motion.primary, frozenPrimary);
      expect(tester.binding.hasScheduledFrame, isFalse);
    });

    testWidgets('rendered frame responds to pointer movement with warm lighting', (tester) async {
      await _setSurface(tester, const Size(800, 600));
      final captureKey = GlobalKey();
      await _pumpBackdrop(tester, captureKey: captureKey, brightness: Brightness.dark);

      final restPoint = const Offset(0.68 * 800, 0.30 * 600);
      final targetPoint = const Offset(200, 450);
      final before = await _capture(tester, captureKey);
      final restLumBefore = _luminanceOfPixel(before, 800, restPoint.dx.round(), restPoint.dy.round());
      final targetLumBefore = _luminanceOfPixel(before, 800, targetPoint.dx.round(), targetPoint.dy.round());

      final gesture = await tester.createGesture(kind: ui.PointerDeviceKind.mouse);
      await gesture.addPointer(location: const Offset(4, 4));
      addTearDown(gesture.removePointer);
      await gesture.moveTo(targetPoint);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();

      final after = await _capture(tester, captureKey);
      final targetLumAfter = _luminanceOfPixel(after, 800, targetPoint.dx.round(), targetPoint.dy.round());
      final restLumAfter = _luminanceOfPixel(after, 800, restPoint.dx.round(), restPoint.dy.round());
      expect(targetLumAfter, greaterThan(targetLumBefore + 0.02),
          reason: 'pointer location should catch the warm highlight');
      expect(restLumAfter, lessThan(restLumBefore - 0.01),
          reason: 'rest highlight should lift off when the pointer moves away');

      final litPixel = _pixelAt(after, 800, targetPoint.dx.round(), targetPoint.dy.round());
      expect(litPixel.r, greaterThan(litPixel.g));
      expect(litPixel.g, greaterThan(litPixel.b));
    });

    testWidgets('paints a static fallback when disabled and never animates', (tester) async {
      await _setSurface(tester, const Size(800, 600));
      final captureKey = GlobalKey();
      await _pumpBackdrop(tester, captureKey: captureKey, enabled: false);

      expect(_canvasPainter(tester), isA<CoffeeFallbackPainter>());
      expect(tester.binding.hasScheduledFrame, isFalse);

      final before = await _capture(tester, captureKey);
      final pixel = _pixelAt(before, 800, 400, 300);
      expect(pixel.a, 1.0);
      expect(pixel.r, greaterThanOrEqualTo(pixel.g));
      expect(pixel.g, greaterThanOrEqualTo(pixel.b));

      final gesture = await tester.createGesture(kind: ui.PointerDeviceKind.mouse);
      await gesture.addPointer(location: const Offset(4, 4));
      addTearDown(gesture.removePointer);
      await gesture.moveTo(const Offset(200, 450));
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.binding.hasScheduledFrame, isFalse);
      expect(find.byType(Listener), findsWidgets);

      final after = await _capture(tester, captureKey);
      expect(after, orderedEquals(before), reason: 'fallback stays a static gradient');
    });

    testWidgets('falls back to a static gradient when reduced motion is requested', (tester) async {
      await _setSurface(tester, const Size(800, 600));
      final captureKey = GlobalKey();
      await _pumpBackdrop(tester, captureKey: captureKey, reduceMotion: true);

      expect(_canvasPainter(tester), isA<CoffeeFallbackPainter>());
      final before = await _capture(tester, captureKey);

      final gesture = await tester.createGesture(kind: ui.PointerDeviceKind.mouse);
      await gesture.addPointer(location: const Offset(4, 4));
      addTearDown(gesture.removePointer);
      await gesture.moveTo(const Offset(200, 450));
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.binding.hasScheduledFrame, isFalse);

      final after = await _capture(tester, captureKey);
      expect(after, orderedEquals(before));
    });

    testWidgets('does not block taps, typing or hover on controls above it', (tester) async {
      await _setSurface(tester, const Size(800, 600));
      var insideTaps = 0;
      var aboveTaps = 0;
      final field = TextEditingController();
      addTearDown(field.dispose);

      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: buildJidarTheme(Brightness.dark),
          home: Scaffold(
            body: Stack(
              children: [
                Positioned.fill(
                  child: CoffeeAmbientBackdrop(
                    richness: CoffeeAmbientRichness.full,
                    child: Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          ElevatedButton(
                            key: const Key('inside-button'),
                            onPressed: () => insideTaps++,
                            child: const Text('Inside'),
                          ),
                          TextField(key: const Key('inside-field'), controller: field),
                        ],
                      ),
                    ),
                  ),
                ),
                Positioned(
                  top: 20,
                  left: 20,
                  child: ElevatedButton(
                    key: const Key('above-button'),
                    onPressed: () => aboveTaps++,
                    child: const Text('Above'),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final gesture = await tester.createGesture(kind: ui.PointerDeviceKind.mouse);
      await gesture.addPointer(location: const Offset(4, 4));
      addTearDown(gesture.removePointer);
      await gesture.moveTo(const Offset(400, 300));
      await tester.pump(const Duration(milliseconds: 60));

      await tester.tap(find.byKey(const Key('above-button')));
      await tester.pump(const Duration(milliseconds: 80));
      expect(aboveTaps, 1, reason: 'control layered above the backdrop must stay tappable');

      await tester.tap(find.byKey(const Key('inside-button')));
      await tester.pump(const Duration(milliseconds: 80));
      expect(insideTaps, 1, reason: 'control inside the backdrop child must stay tappable');

      await tester.tap(find.byKey(const Key('inside-field')));
      await tester.pump(const Duration(milliseconds: 80));
      await tester.enterText(find.byKey(const Key('inside-field')), 'typed over coffee');
      expect(field.text, 'typed over coffee');

      await gesture.moveTo(const Offset(300, 180));
      await tester.pump(const Duration(milliseconds: 60));
      final painter = _canvasPainter(tester) as CoffeeAmbientPainter;
      expect(painter.motion.target, isNot(CoffeeAmbientMotion.restPosition),
          reason: 'the effect keeps tracking the pointer after controls were used');
      await tester.pumpAndSettle();
    });

    testWidgets('lock screen paints the coffee backdrop behind controls without blocking unlock',
        (tester) async {
      await _setSurface(tester, const Size(800, 600));
      final backend = FakeVaultBackend();
      await backend.createVault('vault', 'correct-secret');
      await tester.pumpWidget(JidarApp(backend: backend, vaultPath: 'vault'));
      await tester.pumpAndSettle();

      expect(find.byType(JidarBackdrop), findsOneWidget);
      expect(find.byType(CoffeeAmbientBackdrop), findsOneWidget);
      expect(_canvasPainter(tester), isA<CoffeeAmbientPainter>());

      final gesture = await tester.createGesture(kind: ui.PointerDeviceKind.mouse);
      await gesture.addPointer(location: const Offset(4, 4));
      addTearDown(gesture.removePointer);
      await gesture.moveTo(const Offset(700, 520));
      await tester.pump(const Duration(milliseconds: 100));
      final painter = _canvasPainter(tester) as CoffeeAmbientPainter;
      expect(painter.motion.target, isNot(CoffeeAmbientMotion.restPosition),
          reason: 'hovering the lockscreen free space drives the effect');
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Show passphrase'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('unlock-passphrase')), 'correct-secret');
      await tester.tap(find.byKey(const Key('unlock-button')));
      await tester.pumpAndSettle();
      expect(find.byType(VaultShell), findsOneWidget);
    });

    testWidgets('main app empty state sits on the subtle coffee backdrop and navigation still works',
        (tester) async {
      await _setSurface(tester, const Size(1000, 700));
      await unlockApp(tester);

      expect(find.byType(CoffeeAmbientBackdrop), findsOneWidget);
      final painter = _canvasPainter(tester);
      expect(painter, isA<CoffeeAmbientPainter>());
      expect(find.text('Default Storage is empty'), findsOneWidget);

      final gesture = await tester.createGesture(kind: ui.PointerDeviceKind.mouse);
      await gesture.addPointer(location: const Offset(4, 4));
      addTearDown(gesture.removePointer);
      await gesture.moveTo(const Offset(620, 460));
      await tester.pump(const Duration(milliseconds: 120));
      expect((painter as CoffeeAmbientPainter).motion.target,
          isNot(CoffeeAmbientMotion.restPosition));
      await tester.pumpAndSettle();

      final notesNav = find.byKey(const Key('section-notes'));
      await tester.ensureVisible(notesNav);
      await tester.pumpAndSettle();
      await tester.tap(notesNav);
      await tester.pumpAndSettle();
      expect(find.text('No notes yet.'), findsOneWidget);
    });

    testWidgets('narrow empty states wrap themselves in one subtle backdrop', (tester) async {
      await _setSurface(tester, const Size(420, 760));
      await unlockApp(tester);

      await tester.tap(find.text('Notes').last);
      await tester.pumpAndSettle();
      expect(find.text('No notes yet.'), findsOneWidget);
      expect(find.byType(CoffeeAmbientBackdrop), findsOneWidget);
      expect(_canvasPainter(tester), isA<CoffeeAmbientPainter>());
    });
  });
}
