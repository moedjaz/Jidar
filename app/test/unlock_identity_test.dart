import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jidar/appearance_store.dart';
import 'package:jidar/fake_backend.dart';
import 'package:jidar/main.dart';
import 'package:jidar/screens/unlock_screen.dart';
import 'package:jidar/screens/vault_shell.dart';
import 'package:jidar/state/vault_controller.dart';
import 'package:jidar/theme.dart';
import 'package:jidar/widgets/brand.dart';
import 'package:jidar/widgets/coffee_ambient.dart';
import 'package:jidar/widgets/jidar_credit.dart';
import 'package:jidar/widgets/jidar_logo_3d.dart';
import 'package:jidar/widgets/lockscreen_typography.dart';
import 'package:material_ui/material_ui.dart';

double _contrast(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  final hi = la > lb ? la : lb;
  final lo = la > lb ? lb : la;
  return (hi + 0.05) / (lo + 0.05);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await CoffeeAmbientBackdrop.preload();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('jidar/platform'), (
          call,
        ) async {
          if (call.method == 'helloAvailable' || call.method == 'helloHasKey') {
            return false;
          }
          if (call.method == 'setCaptureProtection') return false;
          return null;
        });
  });

  Future<FakeVaultBackend> pumpUnlock(
    WidgetTester tester, {
    Size? size,
    String? appearance,
  }) async {
    if (size != null) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
    }
    final backend = FakeVaultBackend();
    await backend.createVault('vault', 'correct-secret');
    FileAppearanceStore? store;
    if (appearance != null) {
      final dir = Directory.systemTemp.createTempSync('jidar-identity-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final path = '${dir.path}${Platform.pathSeparator}appearance';
      File(path).writeAsStringSync(appearance);
      store = FileAppearanceStore(path);
    }
    await tester.pumpWidget(
      JidarApp(backend: backend, vaultPath: 'vault', appearanceStore: store),
    );
    await tester.pumpAndSettle();
    return backend;
  }

  JidarLogo3DPainter logoPainter(WidgetTester tester) {
    final paint = tester.widget<CustomPaint>(
      find.byKey(const Key('lockscreen-logo-3d')),
    );
    return paint.painter! as JidarLogo3DPainter;
  }

  double separation(double progress) {
    final offsets = JidarLogo3DGeometry.offsetsFor(progress);
    final first = offsets.first;
    final last = offsets.last;
    return Offset(last.dx - first.dx, last.dy - first.dy).distance +
        (last.dz - first.dz).abs();
  }

  Future<void> installLauncherMock(
    WidgetTester tester,
    List<MethodCall> calls,
  ) async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/url_launcher'),
      (call) async {
        calls.add(call);
        if (call.method == 'launch' ||
            call.method == 'launchUrl' ||
            call.method == 'canLaunch' ||
            call.method == 'canLaunchUrl') {
          return true;
        }
        return null;
      },
    );
    addTearDown(
      () => messenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/url_launcher'),
        null,
      ),
    );
  }

  testWidgets('lockscreen identity fits a 360x600 phone and still unlocks', (
    tester,
  ) async {
    await pumpUnlock(tester, size: const Size(360, 600));
    expect(tester.takeException(), isNull);

    expect(find.byType(JidarBrandMark), findsOneWidget);
    expect(find.byType(JidarWordmark), findsOneWidget);
    expect(find.text(unlockTagline), findsOneWidget);
    expect(find.byKey(const Key('lockscreen-logo-3d')), findsOneWidget);
    expect(find.byKey(const Key('lockscreen-explode-slider')), findsOneWidget);
    expect(find.byKey(const Key('lockscreen-display-type')), findsOneWidget);
    expect(find.byKey(const Key('lockscreen-credit')), findsOneWidget);
    expect(find.text(creatorCreditLabel), findsOneWidget);

    final screen = const Rect.fromLTWH(0, 0, 360, 600);
    final field = tester.getRect(find.byKey(const Key('unlock-passphrase')));
    final button = tester.getRect(find.byKey(const Key('unlock-button')));
    final toggle = tester.getRect(find.byKey(const Key('toggle-recovery')));
    final logo = tester.getRect(find.byKey(const Key('lockscreen-logo-3d')));
    final slider = tester.getRect(
      find.byKey(const Key('lockscreen-explode-slider')),
    );
    final credit = tester.getRect(find.byKey(const Key('lockscreen-credit')));
    final tagline = tester.getRect(find.byKey(const Key('unlock-tagline')));

    for (final entry in {
      'passphrase': field,
      'unlock button': button,
      'recovery toggle': toggle,
      '3D logo': logo,
      'explode slider': slider,
      'credit': credit,
      'tagline': tagline,
    }.entries) {
      expect(
        entry.value.top,
        greaterThanOrEqualTo(screen.top),
        reason: '${entry.key} top',
      );
      expect(
        entry.value.bottom,
        lessThanOrEqualTo(screen.bottom),
        reason: '${entry.key} bottom',
      );
    }
    expect(button.top, greaterThanOrEqualTo(field.bottom));
    expect(credit.overlaps(field), isFalse);
    expect(credit.overlaps(button), isFalse);
    expect(credit.overlaps(toggle), isFalse);
    expect(credit.overlaps(slider), isFalse);
    expect(credit.overlaps(logo), isFalse);

    await tester.enterText(
      find.byKey(const Key('unlock-passphrase')),
      'correct-secret',
    );
    await tester.tap(find.byKey(const Key('unlock-button')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byType(VaultShell), findsOneWidget);
  });

  testWidgets(
    'lockscreen identity lays out on desktop with editorial hero and readable controls',
    (tester) async {
      await pumpUnlock(tester, size: const Size(1440, 900));
      expect(tester.takeException(), isNull);

      expect(find.text('JIDAR — PERSONAL VAULT'), findsOneWidget);
      expect(find.text('FIVE-LAYER MARK'), findsOneWidget);
      expect(find.byKey(const Key('lockscreen-logo-3d')), findsOneWidget);
      expect(find.byKey(const Key('lockscreen-display-type')), findsOneWidget);
      expect(find.byType(JidarBrandMark), findsOneWidget);
      expect(find.byType(JidarWordmark), findsOneWidget);
      expect(find.text(unlockTagline), findsOneWidget);

      final screen = const Rect.fromLTWH(0, 0, 1440, 900);
      final field = tester.getRect(find.byKey(const Key('unlock-passphrase')));
      final button = tester.getRect(find.byKey(const Key('unlock-button')));
      final toggle = tester.getRect(find.byKey(const Key('toggle-recovery')));
      final logo = tester.getRect(find.byKey(const Key('lockscreen-logo-3d')));
      final slider = tester.getRect(
        find.byKey(const Key('lockscreen-explode-slider')),
      );
      final credit = tester.getRect(find.byKey(const Key('lockscreen-credit')));
      final tagline = tester.getRect(find.byKey(const Key('unlock-tagline')));

      for (final rect in [
        field,
        button,
        toggle,
        logo,
        slider,
        credit,
        tagline,
      ]) {
        expect(rect.left, greaterThanOrEqualTo(screen.left));
        expect(rect.top, greaterThanOrEqualTo(screen.top));
        expect(rect.right, lessThanOrEqualTo(screen.right));
        expect(rect.bottom, lessThanOrEqualTo(screen.bottom));
      }
      expect(logo.width, greaterThan(240));
      expect(logo.left, lessThan(field.left));
      expect(credit.left, lessThan(field.left));
      expect(credit.overlaps(field), isFalse);
      expect(credit.overlaps(button), isFalse);
      expect(credit.overlaps(toggle), isFalse);
      expect(credit.bottom, greaterThan(900 - 120));

      await tester.enterText(
        find.byKey(const Key('unlock-passphrase')),
        'correct-secret',
      );
      await tester.tap(find.byKey(const Key('unlock-button')));
      await tester.pumpAndSettle();
      expect(find.byType(VaultShell), findsOneWidget);
    },
  );

  testWidgets('credit is legible in light and dark themes', (tester) async {
    for (final entry in {
      Brightness.light: 'light',
      Brightness.dark: 'dark',
    }.entries) {
      await pumpUnlock(tester, appearance: entry.value);
      final context = tester.element(
        find.byKey(const Key('lockscreen-credit')),
      );
      final theme = Theme.of(context);
      expect(theme.brightness, entry.key);
      final text = tester.widget<Text>(
        find.byKey(const Key('jidar-credit-text')),
      );
      final color = text.style!.color!;
      final palette = CoffeePalette.forTheme(
        theme.brightness,
        CoffeeAmbientRichness.full,
      );
      for (final background in [
        palette.base,
        palette.deep,
        Color.lerp(palette.espresso, palette.warm, 0.5)!,
        Color.lerp(palette.deep, palette.warm, 0.5)!,
      ]) {
        expect(
          _contrast(color, background),
          greaterThanOrEqualTo(4.5),
          reason: 'credit contrast against $background in ${entry.key.name}',
        );
      }
      expect(text.style!.fontSize, lessThanOrEqualTo(11.5));
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    }
  });

  testWidgets(
    'lockscreen credit opens the X profile externally without disturbing the vault',
    (tester) async {
      final calls = <MethodCall>[];
      await installLauncherMock(tester, calls);
      await pumpUnlock(tester, size: const Size(1440, 900));

      await tester.tap(find.byKey(const Key('lockscreen-credit')));
      await tester.pumpAndSettle();

      final launchCalls = calls
          .where((c) => c.method == 'launch' || c.method == 'launchUrl')
          .toList();
      expect(launchCalls, hasLength(1));
      expect(
        launchCalls.single.arguments.toString(),
        contains(creatorProfileUrl),
      );
      expect(find.byKey(const Key('unlock-passphrase')), findsOneWidget);
      expect(find.byType(VaultShell), findsNothing);
      expect(find.byKey(const Key('unlock-error')), findsNothing);
    },
  );

  testWidgets(
    'main app credit sits at the bottom of the sidebar and opens the X profile',
    (tester) async {
      final calls = <MethodCall>[];
      await installLauncherMock(tester, calls);
      tester.view.physicalSize = const Size(900, 560);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final backend = FakeVaultBackend();
      await backend.createVault('vault', 'correct-secret');
      await tester.pumpWidget(JidarApp(backend: backend, vaultPath: 'vault'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('unlock-passphrase')),
        'correct-secret',
      );
      await tester.tap(find.byKey(const Key('unlock-button')));
      await tester.pumpAndSettle();
      expect(find.byType(VaultShell), findsOneWidget);

      final sidebar = find
          .ancestor(
            of: find.byKey(const Key('default-storage-heading')),
            matching: find.byType(Material),
          )
          .first;
      final sidebarRect = tester.getRect(sidebar);
      final scrollable = find
          .descendant(of: sidebar, matching: find.byType(Scrollable))
          .first;
      final creditFinder = find.byKey(const Key('sidebar-credit'));
      expect(creditFinder, findsOneWidget);
      final scrollRect = tester.getRect(scrollable);
      final before = tester.getRect(creditFinder);
      expect(
        before.top,
        greaterThanOrEqualTo(scrollRect.bottom),
        reason: 'credit starts below the fold and appears when scrolled to the bottom',
      );

      await tester.scrollUntilVisible(
        creditFinder,
        220,
        scrollable: scrollable,
      );
      await tester.pumpAndSettle();
      final after = tester.getRect(creditFinder);
      expect(after.top, greaterThanOrEqualTo(sidebarRect.top));
      expect(after.bottom, lessThanOrEqualTo(sidebarRect.bottom));
      expect(find.text(creatorCreditLabel), findsOneWidget);

      await tester.tap(creditFinder);
      await tester.pumpAndSettle();

      final launchCalls = calls
          .where((c) => c.method == 'launch' || c.method == 'launchUrl')
          .toList();
      expect(launchCalls, hasLength(1));
      expect(
        launchCalls.single.arguments.toString(),
        contains(creatorProfileUrl),
      );
      expect(find.byType(VaultShell), findsOneWidget);
      expect(find.text('CUSTOM COLLECTIONS'), findsOneWidget);
      expect(find.byKey(const Key('lockscreen-credit')), findsNothing);
    },
  );

  testWidgets('mobile navigation sheet carries the same credit at the bottom', (
    tester,
  ) async {
    final calls = <MethodCall>[];
    await installLauncherMock(tester, calls);
    tester.view.physicalSize = const Size(390, 760);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final backend = FakeVaultBackend();
    await backend.createVault('vault', 'correct-secret');
    await tester.pumpWidget(JidarApp(backend: backend, vaultPath: 'vault'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('unlock-passphrase')),
      'correct-secret',
    );
    await tester.tap(find.byKey(const Key('unlock-button')));
    await tester.pumpAndSettle();
    expect(find.byType(VaultShell), findsOneWidget);

    await tester.tap(find.byKey(const Key('mobile-more')));
    await tester.pumpAndSettle();
    final sheetScroll = find
        .descendant(
          of: find.byType(BottomSheet),
          matching: find.byType(Scrollable),
        )
        .first;
    await tester.scrollUntilVisible(
      find.byKey(const Key('mobile-credit')),
      150,
      scrollable: sheetScroll,
    );
    await tester.pumpAndSettle();
    final credit = find.byKey(const Key('mobile-credit'));
    expect(credit, findsOneWidget);
    expect(find.text(creatorCreditLabel), findsOneWidget);
    await tester.tap(credit);
    await tester.pumpAndSettle();

    final launchCalls = calls
        .where((c) => c.method == 'launch' || c.method == 'launchUrl')
        .toList();
    expect(launchCalls, hasLength(1));
    expect(
      launchCalls.single.arguments.toString(),
      contains(creatorProfileUrl),
    );
    expect(find.byType(VaultShell), findsOneWidget);
  });

  testWidgets('exploded view scrubs forward, backwards and back to assembled', (
    tester,
  ) async {
    await pumpUnlock(tester, size: const Size(1440, 900));
    final slider = find.byKey(const Key('lockscreen-explode-slider'));

    expect(tester.widget<Slider>(slider).value, 0);
    expect(logoPainter(tester).progress, 0);
    expect(find.text('0%'), findsOneWidget);
    expect(separation(0), 0);

    // Drag the slider forward: progress follows the gesture and layers separate.
    await tester.drag(slider, const Offset(140, 0));
    await tester.pumpAndSettle();
    final forward = tester.widget<Slider>(slider).value;
    expect(forward, greaterThan(0.15));
    expect(logoPainter(tester).progress, closeTo(forward, 1e-6));
    expect(find.text('${(forward * 100).round()}%'), findsOneWidget);
    expect(separation(forward), greaterThan(0.25));
    expect(separation(forward), greaterThan(separation(0)));

    // Dragging the logo itself scrubs smoothly backwards.
    final logo = find.byKey(const Key('lockscreen-logo-drag'));
    await tester.drag(logo, const Offset(-60, 0));
    await tester.pumpAndSettle();
    final backwards = tester.widget<Slider>(slider).value;
    expect(backwards, lessThan(forward));
    expect(logoPainter(tester).progress, closeTo(backwards, 1e-6));
    expect(separation(backwards), lessThan(separation(forward)));
    expect(separation(backwards), greaterThan(0));

    // Slider callback can drive arbitrary positions and return to assembled.
    final widget = tester.widget<Slider>(slider);
    widget.onChanged!(0.85);
    await tester.pump();
    expect(logoPainter(tester).progress, closeTo(0.85, 1e-6));
    expect(find.text('85%'), findsOneWidget);
    expect(separation(0.85), greaterThan(separation(0.25)));

    widget.onChanged!(0);
    await tester.pump();
    expect(logoPainter(tester).progress, 0);
    expect(find.text('0%'), findsOneWidget);
    expect(separation(0), 0);

    // No autonomous animation: progress stays put while time passes.
    await tester.pump(const Duration(seconds: 2));
    expect(logoPainter(tester).progress, 0);
    expect(find.text('0%'), findsOneWidget);
  });

  testWidgets('scrubbing does not disturb passphrase, recovery or unlocking', (
    tester,
  ) async {
    await pumpUnlock(tester, size: const Size(360, 600));
    final slider = find.byKey(const Key('lockscreen-explode-slider'));
    tester.widget<Slider>(slider).onChanged!(0.75);
    await tester.pump();

    await tester.enterText(
      find.byKey(const Key('unlock-passphrase')),
      'wrong-secret',
    );
    await tester.tap(find.byKey(const Key('unlock-button')));
    await tester.pumpAndSettle();
    expect(find.byType(VaultShell), findsNothing);
    expect(find.byKey(const Key('unlock-error')), findsOneWidget);
    expect(find.text('Incorrect passphrase.'), findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key('toggle-recovery')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('toggle-recovery')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('unlock-recovery')), findsOneWidget);
    expect(find.text('Enter your 24-word recovery phrase'), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('toggle-recovery')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('toggle-recovery')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('unlock-passphrase')), findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key('unlock-passphrase')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('unlock-passphrase')),
      'correct-secret',
    );
    await tester.ensureVisible(find.byKey(const Key('unlock-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('unlock-button')));
    await tester.pumpAndSettle();
    expect(find.byType(VaultShell), findsOneWidget);
  });

  testWidgets('reduced motion keeps the exploded view static and user-driven', (
    tester,
  ) async {
    final backend = FakeVaultBackend();
    await backend.createVault('vault', 'correct-secret');
    final controller = VaultController(backend: backend, vaultPath: 'vault');
    addTearDown(controller.dispose);
    await controller.init();
    await tester.pumpWidget(
      MaterialApp(
        theme: buildJidarTheme(Brightness.light),
        home: MediaQuery(
          data: const MediaQueryData(
            disableAnimations: true,
            size: Size(1440, 900),
          ),
          child: UnlockScreen(controller: controller),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(logoPainter(tester).progress, 0);

    final slider = find.byKey(const Key('lockscreen-explode-slider'));
    tester.widget<Slider>(slider).onChanged!(0.6);
    await tester.pump();
    expect(logoPainter(tester).progress, closeTo(0.6, 1e-6));
    expect(find.text('60%'), findsOneWidget);

    await tester.pump(const Duration(seconds: 1));
    expect(logoPainter(tester).progress, closeTo(0.6, 1e-6));
  });

  testWidgets('an effect layer renders behind typography, logo and form', (
    tester,
  ) async {
    final backend = FakeVaultBackend();
    await backend.createVault('vault', 'correct-secret');
    final controller = VaultController(backend: backend, vaultPath: 'vault');
    addTearDown(controller.dispose);
    await controller.init();
    await tester.pumpWidget(
      MaterialApp(
        theme: buildJidarTheme(Brightness.light),
        home: MediaQuery(
          data: const MediaQueryData(size: Size(1440, 900)),
          child: UnlockScreen(
            controller: controller,
            backgroundEffect: const ColoredBox(
              key: Key('test-effect'),
              color: Color(0xFF123456),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final stack = find
        .ancestor(
          of: find.byKey(const Key('test-effect')),
          matching: find.byType(Stack),
        )
        .first;
    final children = tester.widget<Stack>(stack).children;
    final effectLayer = children[0] as Positioned;
    final effectSubtree =
        (effectLayer.child as IgnorePointer).child! as KeyedSubtree;
    expect(effectSubtree.key, const Key('lockscreen-effect-layer'));
    expect(
      find.descendant(
        of: find.byWidget(effectSubtree),
        matching: find.byKey(const Key('test-effect')),
      ),
      findsOneWidget,
    );
    final typeLayer = children[1] as Positioned;
    expect(typeLayer.child, isA<JidarLockscreenDisplayType>());
    final foreground = children[2] as SafeArea;
    expect(
      find.descendant(
        of: find.byWidget(foreground),
        matching: find.byKey(const Key('lockscreen-logo-3d')),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byWidget(foreground),
        matching: find.byKey(const Key('unlock-passphrase')),
      ),
      findsOneWidget,
    );
    // The coffee ambient backdrop is the bottom layer, beneath the effect
    // slot, typography and form, and it is not stacked twice.
    expect(
      find.ancestor(
        of: find.byKey(const Key('test-effect')),
        matching: find.byType(JidarBackdrop),
      ),
      findsOneWidget,
    );
    expect(
      find.ancestor(
        of: find.byKey(const Key('test-effect')),
        matching: find.byType(CoffeeAmbientBackdrop),
      ),
      findsOneWidget,
    );
    expect(find.byType(CoffeeAmbientBackdrop), findsOneWidget);
    expect(find.byKey(const Key('coffee-ambient-canvas')), findsOneWidget);
  });
}
